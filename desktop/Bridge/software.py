"""Homebrew inventory and confirmed, session-bound desktop operations."""
import json
import os
import time
from contextlib import closing
from urllib.parse import urlsplit

from mactools_packages import (Queries, Row, catalog, clean, inventory_items, invalidate_selector_cache,
                               json_inventory, package_name, plan, store_duplicate_casks)
from mactools_runtime import brew_path, run, text

SOURCES = ('formula', 'cask')


def package_info(source, name):
    """Fetch one read-only inspector entry. Never use this to authorize a write."""
    if source not in SOURCES:
        raise ValueError('Invalid package source.')
    name = package_name(name)
    with closing(Queries(brew_path(), 12)) as queries:
        payload = json.loads(queries.capture('info', '--json=v2', '--' + source, name))
    cask = source == 'cask'
    rows = inventory_items(payload, 'casks' if cask else 'formulae')
    if len(rows) != 1:
        raise ValueError(text('没有唯一匹配的软件详情。', 'No unique package details found.'))
    item = rows[0]
    short = item.get('token' if cask else 'name')
    full = item.get('full_token' if cask else 'full_name') or short
    if name not in (short, full):
        raise ValueError(text('软件来源已变化，请刷新。', 'The package source changed. Refresh the list.'))

    def field(value):
        return clean(value).strip() if isinstance(value, str) else ''

    names = item.get('name')
    title = field(names[0]) if isinstance(names, list) and names else field(short)
    versions = item.get('versions')
    stable = versions.get('stable') if isinstance(versions, dict) else None
    version = item.get('version') if cask else stable
    homepage = field(item.get('homepage'))
    try:
        url = urlsplit(homepage)
        if (url.scheme != 'https' or not url.hostname or url.username is not None
                or '\\' in homepage or any(c.isspace() for c in homepage)):
            homepage = ''
    except ValueError:
        homepage = ''
    return dict(name=name, source=source, title=title or name, version=field(version),
                description=field(item.get('desc')), homepage=homepage)


def inventory(queries, action):
    if action not in ('install', 'update', 'remove'):
        raise ValueError('Invalid package action.')
    entries = json_inventory(queries, 'remove' if action == 'install' else action, SOURCES,
                             icons=action != 'install')
    if action == 'install':
        installed = {(r.source, r.name.split('/')[-1]) for r in entries}
        entries = [Row(source, name) for source in SOURCES
                   for name in catalog(queries, source, refresh=True, writable=False)
                   if (source, name.split('/')[-1]) not in installed]
    return sorted(entries, key=lambda row: (row.name.casefold(), row.source))


def display(row):
    data = dict(name=row.name, source=row.source, current=row.current, target=row.target)
    if row.app_path:
        data['appPath'] = row.app_path
    return data


def listing(action):
    with closing(Queries(brew_path(), 45)) as queries:
        return [display(row) for row in inventory(queries, action)]


def identity(path):
    info = os.stat(path)
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def resolve(queries, action, items):
    if not isinstance(items, list) or not items:
        raise ValueError(text('请先选择软件。', 'Select packages first.'))
    rows = inventory(queries, action)
    indexed = {(r.source, r.name): r for r in rows}
    if len(indexed) != len(rows):
        raise ValueError(text('软件来源不明确。', 'Ambiguous package identity.'))
    selected = []
    for item in items:
        if not isinstance(item, dict) or not all(isinstance(item.get(k), str)
                                                 for k in ('source', 'name', 'current', 'target')):
            raise ValueError('Invalid package selection.')
        row = indexed.pop((item['source'], item['name']), None)
        if not row or (row.current, row.target) != (item['current'], item['target']):
            raise ValueError(text('软件列表已变化，请刷新后重新选择。',
                                  'The package list changed. Refresh and select again.'))
        selected.append(row)
    if action == 'install':
        duplicates = store_duplicate_casks(queries, [r for r in selected if r.source == 'cask'],
                                           20, local_only=True)
        if duplicates:
            raise ValueError(text('已安装 App Store 版本，无需重复安装 ', 'App Store copy already installed: ')
                             + ', '.join(duplicates))
    return selected


def failure_response(detail, *, cask=False):
    """Keep the original error available. Never retry with more privileges."""
    message = detail.casefold()
    app_management = False
    if any(token in message for token in ('-1743', 'not authorized to send apple events', '无权发送苹果事件')):
        hint = text('无法请求应用退出。保存工作并手动退出该应用后重试，或检查系统设置中的“隐私与安全 → 自动化”。',
                    'Could not request the app to quit. Save your work and quit it manually, or check Privacy & Security → Automation.')
    elif any(token in message for token in ('sudo:', 'administrator privileges', 'a password is required',
                                           'requires sudo', 'sudo is required', '需要管理员权限')):
        hint = text('此操作需要管理员授权。后台任务不能输入密码。请使用软件官方安装器完成操作。',
                    'This operation requires administrator authorization. Use the official installer to complete it.')
    elif cask and ('/applications/' in message or '.app' in message) and any(
            token in message for token in ('operation not permitted', 'permission denied', '不允许的操作', '操作不被允许', '没有权限')):
        app_management = True
        hint = text('无法修改应用。请先退出目标应用，并检查“系统设置 → 隐私与安全 → App 管理”中的 MacTools 权限。',
                    'Could not modify the app. Quit the target app and check MacTools in System Settings → Privacy & Security → App Management.')
    elif any(token in message for token in ('permission denied', 'operation not permitted', 'not writable',
                                           'access denied', 'read-only file system', '权限不够', '没有权限')):
        hint = text('无法写入安装位置。请检查文件夹权限，或请这台 Mac 的管理员帮忙。',
                    'Check write access to the installation folder or ask an administrator of this Mac for help.')
    elif any(token in message for token in ('please quit', 'is currently running', 'is still running', '请先退出')):
        hint = text('请保存工作并退出目标应用后重试。', 'Quit the app after saving your work, then try again.')
    elif any(token in message for token in ('download failed', 'failed to download', 'connection timed out', '下载失败')):
        hint = text('下载未完成。请检查网络连接，刷新列表后再试。',
                    'The download failed. Check the connection. Refresh the list and try again.')
    else:
        hint = text('未能完成全部操作，请刷新列表查看实际结果。',
                    'Some operations failed. Refresh the list to check the result.')
    return dict(success=False, appManagement=app_management, guidance=hint,
                output=hint + ('\n\n' + detail if detail else ''))


def review(channel, action):
    items = channel.read('packages')['items']
    brew = brew_path()
    original = identity(brew)
    with closing(Queries(brew, 45)) as queries:
        selected = resolve(queries, action, items)
        commands = plan(brew, action, selected)
        lines = []
        for row in selected:
            version = '' if action == 'install' else '   ' + row.current
            if action == 'update':
                version += ' → ' + row.target
            kind = text('应用', 'App') if row.source == 'cask' else text('命令行工具', 'CLI tool')
            lines.append(f'{row.name}   ·   {kind}{version}')
        notes = channel.output(review=True)
        if notes:
            lines.append(notes)
        channel.send(dict(output='\n'.join(lines), size=None, canApply=True,
                          packages=[display(row) for row in selected], note=notes))
        channel.read('apply')
        if brew_path() != brew or identity(brew) != original:
            raise ValueError(text('Homebrew 已变化，请重新检查。', 'Homebrew changed. Check again.'))
        resolve(queries, action, items)
        deadline = time.monotonic() + 540
        try:
            for argv in commands:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise TimeoutError(text('操作超时，请刷新软件列表。', 'Timed out. Refresh the list.'))
                try:
                    status = run(argv, env=dict(queries.env, NONINTERACTIVE='1',
                                               HOMEBREW_NO_INSTALL_CLEANUP='1'), timeout=remaining).returncode
                    detail = channel.output()
                except PermissionError as exc:
                    status, detail = 1, str(exc)
                if status:
                    channel.send(failure_response(detail, cask=argv[2] == '--cask'))
                    return
        finally:
            invalidate_selector_cache()
        channel.output()
        channel.send(dict(success=True, output=text('操作完成', 'Completed') + '\n\n' + '\n'.join(lines)))
