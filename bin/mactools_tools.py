"""Local, read-only tools shared by the desktop and ma. No Homebrew dependency."""
import argparse
import hashlib
import json
import os
import re
import stat
from collections import defaultdict
from contextlib import contextmanager
from pathlib import Path
from typing import NamedTuple

from mactools_runtime import text


# Bound memory and the desktop response even for a folder with millions of entries.
MAX_ENTRIES = 150_000
MAX_COPIES = 20
LARGE = 100_000_000
BLOCK = 1024 * 1024
PACKAGES = ('.app', '.bundle', '.framework', '.plugin', '.pkg', '.photoslibrary',
            '.photolibrary', '.sparsebundle', '.library', '.rtfd', '.pages',
            '.numbers', '.key', '.vmwarevm', '.pvm', '.backupbundle', '.xcodeproj')
# Darwin sys/stat.h. Python 3.9 does not expose SF_DATALESS.
DATALESS = getattr(stat, 'SF_DATALESS', 0x40000000)
HIDDEN = getattr(stat, 'UF_HIDDEN', 0x8000)


class File(NamedTuple):
    path: str
    size: int
    device: int
    inode: int
    modified: int
    changed: int


def _snapshot(path, info):
    return File(path, info.st_size, info.st_dev, info.st_ino, info.st_mtime_ns, info.st_ctime_ns)


def _ignored(info):
    return bool(getattr(info, 'st_flags', 0) & (DATALESS | HIDDEN))


@contextmanager
def _read(root, item):
    """Re-open only the same local file, even if a parent directory was replaced."""
    fd = os.dup(root)
    try:
        *parents, name = item.path.split(os.sep)
        for parent in parents:
            child = os.open(parent, os.O_RDONLY | os.O_NOFOLLOW | os.O_DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
        file_fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
    finally:
        os.close(fd)
    with os.fdopen(file_fd, 'rb') as stream:
        def verify():
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or _ignored(info) or _snapshot(item.path, info) != item:
                raise OSError('File changed')
        verify()
        yield stream
        verify()


def _digest(root, item, sample):
    with _read(root, item) as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(65536 if sample else BLOCK), b''):
            digest.update(chunk)
            if sample:
                break
        return digest.digest()


def _same(root, first, second):
    with _read(root, first) as a, _read(root, second) as b:
        while True:
            chunk = a.read(BLOCK)
            if chunk != b.read(BLOCK):
                return False
            if not chunk:
                return True


def _duplicates(root, by_size, skipped):
    # Unique lengths never require opening a file. Different prefixes spare
    # large files a full read. A digest alone is not evidence of equality.
    for items in by_size.values():
        if len(items) < 2:
            continue
        items.sort(key=lambda item: item.path)
        if len(items) == 2:
            try:
                if _same(root, *items):
                    yield items
            except OSError:
                skipped.add(items[-1].path)
            continue
        for sample in (True, False) if items[0].size > 65536 else (False,):
            groups = defaultdict(list)
            for item in items:
                try:
                    groups[_digest(root, item, sample)].append(item)
                except OSError:
                    skipped.add(item.path)
            items = [f for group in groups.values() if len(group) > 1 for f in group]
            if not items:
                break
        for group in groups.values():
            if len(group) < 2:
                continue
            verified = [group[0]]
            for item in group[1:]:
                try:
                    if _same(root, verified[0], item):
                        verified.append(item)
                except OSError:
                    skipped.add(item.path)
            if len(verified) > 1:
                yield verified


def scan(mode, folder, minimum=None, limit=100):
    if mode not in ('large', 'duplicates') or not 1 <= limit <= 500:
        raise ValueError(text('请检查查找选项。', 'Check the search options.'))
    if minimum is None:
        minimum = LARGE if mode == 'large' else 1
    if minimum < 1 or not folder:
        raise ValueError(text('请选择文件夹并指定有效大小。', 'Choose a folder and a positive file size.'))
    path = Path(folder).expanduser()
    if path.is_symlink() or path.name.lower().endswith(PACKAGES):
        raise ValueError(text('请选择普通文件夹。', 'Choose a regular folder.'))
    try:
        path = path.resolve(strict=True)
        if path == Path('/') or path.name.lower().endswith(PACKAGES):
            raise ValueError(text('请选择具体的文件夹。', 'Choose a specific folder.'))
        root = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except (OSError, RuntimeError) as exc:
        raise ValueError(text('无法打开这个文件夹，请重新选择。', 'Cannot open this folder. Choose another one.')) from exc
    try:
        return _scan(root, path, mode, minimum, limit)
    finally:
        os.close(root)


def _scan(root, path, mode, minimum, limit):
    device = os.fstat(root).st_dev
    by_size = defaultdict(list)
    links, skipped = set(), set()
    scanned = visited = 0
    limited = False

    # os.fwalk() still calls entry.is_dir() on links before deciding whether
    # to descend. Inspect the link itself so even metadata stays in scope.
    def visit(fd, relative, depth):
        nonlocal scanned, visited, limited
        with os.scandir(fd) as entries:
            for entry in entries:
                visited += 1
                if visited > MAX_ENTRIES:
                    limited = True
                    return
                name = entry.name
                if name.startswith('.'):
                    continue
                local = os.path.join(relative, name)
                try:
                    info = entry.stat(follow_symlinks=False)
                    if info.st_dev != device or _ignored(info):
                        continue
                    if stat.S_ISDIR(info.st_mode):
                        if name.lower().endswith(PACKAGES):
                            continue
                        if depth >= 80:
                            limited = True
                            continue
                        child = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
                        try:
                            if os.path.samestat(info, os.fstat(child)):
                                visit(child, local, depth + 1)
                            else:
                                skipped.add(local)
                        finally:
                            os.close(child)
                        if visited > MAX_ENTRIES:
                            return
                    elif stat.S_ISREG(info.st_mode):
                        if info.st_nlink > 1:
                            if info.st_ino in links:
                                continue
                            links.add(info.st_ino)
                        scanned += 1
                        if info.st_size >= minimum:
                            by_size[info.st_size].append(_snapshot(local, info))
                except OSError:
                    skipped.add(local)

    visit(root, '', 0)
    duplicates = mode == 'duplicates'
    groups = (_duplicates(root, by_size, skipped) if duplicates else
              ([item] for items in by_size.values() for item in items))

    def volume(group):
        return group[0].size * (len(group) - 1 if duplicates else 1)

    matches = sorted(groups, key=lambda group: (-volume(group), group[0].path))
    rows = [dict(size=group[0].size, count=len(group),
                 paths=[str(path / f.path) for f in group[:MAX_COPIES]]) for group in matches[:limit]]
    return dict(scanned=scanned, skipped=len(skipped), limited=limited, total=len(matches),
                bytes=sum(map(volume, matches)), groups=rows)


def _size(value):
    match = re.fullmatch(r'([0-9]{1,16})([KMGT]?B)?', value.upper())
    if not match or not int(match[1]):
        raise argparse.ArgumentTypeError(text('例如 100MB 或 1GB', 'Use a size such as 100MB or 1GB'))
    return int(match[1]) * 1000 ** ('B', 'KB', 'MB', 'GB', 'TB').index(match[2] or 'B')


def _pretty(size):
    for unit in ('B', 'KB', 'MB', 'GB', 'TB'):
        if size < 1000 or unit == 'TB':
            return f'{size} B' if unit == 'B' else f'{size:.1f} {unit}'
        size /= 1000


def _report(mode, data):
    label = text('重复文件组', 'Duplicate groups') if mode == 'duplicates' else text('大文件', 'Large files')
    measure = text('副本合计', 'Extra copies') if mode == 'duplicates' else text('合计', 'Total')
    print(f"{label}  {data['total']} · {measure} {_pretty(data['bytes'])}")
    for group in data['groups']:
        if mode == 'duplicates':
            print(f"\n{_pretty(group['size'])} × {group['count']}")
        for path in group['paths']:
            safe = ''.join(ch if ch.isprintable() else ascii(ch)[1:-1] for ch in path)
            print(f"  {_pretty(group['size']):>10}  {safe}" if mode == 'large' else f'  {safe}')
        if len(group['paths']) < group['count']:
            print(text('  仅列出前 20 个文件', '  Showing the first 20 copies'))
    if data['total'] > len(data['groups']):
        print(text('已限制显示数量，可用 --limit 调整。', 'Results truncated. Adjust --limit for more.'))
    if data['limited']:
        print(text('文件夹过大，已显示部分结果。', 'Partial scan. Choose a smaller folder.'))
    if data['skipped']:
        print(text('无法读取的项目', 'Unreadable items'), data['skipped'])


def main(argv):
    action, *args = argv
    if action == 'awake':
        parser = argparse.ArgumentParser(prog='ma awake', description=text(
            '临时阻止 Mac 因闲置而休眠，屏幕仍可关闭。按 Ctrl+C 提前结束。',
            'Prevent idle sleep temporarily. The display can turn off. Press Ctrl+C to stop.'))
        parser.add_argument('minutes', type=int, nargs='?', default=30,
                            help=text('分钟数，默认 30，最长 1440', 'Minutes, default 30, maximum 1440'))
        minutes = parser.parse_args(args).minutes
        if not 1 <= minutes <= 1440:
            parser.error(text('请填写 1 至 1440 分钟。', 'Choose between 1 and 1440 minutes.'))
        print(text(f'保持唤醒 {minutes} 分钟，按 Ctrl+C 提前结束。',
                   f'Keeping your Mac awake for {minutes} minutes. Press Ctrl+C to stop.'), flush=True)
        exe = '/usr/bin/caffeinate'
        os.execv(exe, [exe, '-i', '-t', str(minutes * 60)])
        return 0
    examples = text('示例', 'Examples') + '\n  ma files large ~/Downloads --min-size 500MB\n  ma files duplicates ~/Pictures'
    parser = argparse.ArgumentParser(prog='ma files', formatter_class=argparse.RawDescriptionHelpFormatter,
                                     epilog=examples, description=text(
        '只检查指定的文件夹，不会删除或移动文件。large 查找大文件，duplicates 比较文件内容。',
        'Search one folder without moving or deleting files. Use large for large files or duplicates to compare contents.'))
    parser.add_argument('mode', choices=('large', 'duplicates'))
    parser.add_argument('folder', help=text('要检查的文件夹', 'Folder to check'))
    parser.add_argument('--min-size', type=_size, help=text(
        '最小文件大小。大文件默认 100MB，重复文件默认 1B。', 'Minimum size. Defaults to 100MB for large, 1B for duplicates.'))
    parser.add_argument('--limit', type=int, default=100, help=text('最多显示多少条结果，默认 100，最多 500', 'Result limit, default 100, maximum 500'))
    parser.add_argument('--json', action='store_true', help=text('输出 JSON', 'Output JSON'))
    if not args:
        parser.print_help()
        return 0
    options = parser.parse_args(args)
    data = scan(options.mode, options.folder, options.min_size, options.limit)
    if options.json:
        print(json.dumps(data, ensure_ascii=False))
    else:
        _report(options.mode, data)
    return 0
