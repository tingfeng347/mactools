"""Homebrew inventory and confirmed, session-bound desktop operations."""
import json
import os
import subprocess
import time
from contextlib import closing
from urllib.parse import urlsplit

from mactools_packages import (BrewError, Queries, Row, catalog, clean, inventory_items,
                               json_inventory, package_name, plan, store_duplicate_casks,
                               cask_app_targets, installed_selection_versions, patch_selector_cache)
from mactools_runtime import brew_path, run, text

SOURCES = ('formula', 'cask')


def _published(item, source):
    versions = item.get('versions')
    stable = versions.get('stable') if isinstance(versions, dict) else None
    value = item.get('version') if source == 'cask' else stable
    if not isinstance(value, str) or not value.strip():
        return ''
    revision = item.get('revision')
    suffix = f'_{revision}' if source == 'formula' and type(revision) is int and revision > 0 else ''
    return clean(value).strip() + suffix


def _protected(row):
    if row.source != 'cask':
        return False
    bundle = os.environ.get('MACTOOLS_DESKTOP_APP')
    if not bundle:
        return False
    current = os.path.realpath(bundle)
    targets = [os.path.realpath(os.path.expanduser(v)) for v in row.app_targets
               if v.startswith(('/', '~/'))]
    if current in targets or (row.app_path and not targets and os.path.realpath(row.app_path) == current):
        return True
    # Some inventories contain only the artifact basename. Never use that
    # uncertainty to enable a self-update through the canonical GUI cask.
    return not targets and row.name in ('mactools-gui', 'tingfeng347/tap/mactools-gui')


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
    version = _published(item, source)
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
    if row.app_targets:
        data['appTargets'] = list(row.app_targets)
    if _protected(row):
        data['protectedApp'] = True
    return data


def listing(action):
    with closing(Queries(brew_path(), 45)) as queries:
        return [display(row) for row in inventory(queries, action)]


def identity(path):
    info = os.stat(path)
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def _install_rows(queries, items, metadata):
    """Look up only selected names, in one batch per source."""
    rows = []
    for source in SOURCES:
        names = [item['name'] for item in items if item['source'] == source]
        if not names:
            continue
        cask = source == 'cask'
        payload = json.loads(queries.capture('info', '--json=v2', '--' + source, *names))
        records = inventory_items(payload, 'casks' if cask else 'formulae')
        for record in records:
            short = package_name(record.get('token' if cask else 'name'))
            full = package_name(record.get('full_token' if cask else 'full_name') or short)
            official = ('homebrew/cask/' if cask else 'homebrew/core/') + short
            name = short if full == official and short in names else full
            target = _published(record, source)
            if name not in names or record.get('installed') or not target or target == '-':
                raise ValueError(text('来源、版本或安装状态已变，请刷新后重选。',
                                      'Source, version or installation changed. Refresh and select again.'))
            targets = tuple(sorted(set(cask_app_targets(record)))) if cask else ()
            if cask:
                metadata[name] = record
            rows.append(Row(source, name, target=target, app_targets=targets))
    return rows


def resolve(queries, action, items, *, pin=False):
    if not isinstance(items, list) or not items:
        raise ValueError(text('请先选择软件。', 'Select packages first.'))
    for item in items:
        if (not isinstance(item, dict) or item.get('source') not in SOURCES
                or not all(isinstance(item.get(k), str) for k in ('name', 'current', 'target'))):
            raise ValueError('Invalid package selection.')
        package_name(item['name'])
    metadata = {}
    rows = _install_rows(queries, items, metadata) if action == 'install' else inventory(queries, action)
    indexed = {(r.source, r.name): r for r in rows}
    if len(indexed) != len(rows):
        raise ValueError(text('软件来源不明确。', 'Ambiguous package identity.'))
    selected = []
    for item in items:
        row = indexed.pop((item['source'], item['name']), None)
        if row and _protected(row):
            raise ValueError(text('请先退出 MacTools，再从外部更新或卸载。',
                                  'Quit MacTools first, then update or uninstall it externally.'))
        if (not row or row.current != item['current'] or
                (not pin and list(row.app_targets) != item.get('appTargets', []))):
            raise ValueError(text('软件列表已变化，请刷新后重新选择。',
                                  'The package list changed. Refresh and select again.'))
        if row.target != item['target'] and not (pin and item['target'] == '-'):
            raise ValueError(f"{row.name}   {item['target']} → {row.target}\n" +
                             text('版本已变化，请刷新后重新选择。', 'Version changed. Refresh and select again.'))
        selected.append(row)
    if action == 'install' and not pin:
        duplicates = store_duplicate_casks(queries, [r for r in selected if r.source == 'cask'],
                                           20, local_only=True, metadata=metadata)
        if duplicates:
            raise ValueError(text('已安装 App Store 版本，无需重复安装 ', 'App Store copy already installed: ')
                             + ', '.join(duplicates))
    return selected


def pin_install(channel):
    items = channel.read('packages')['items']
    with closing(Queries(brew_path(), 30)) as queries:
        channel.send([display(row) for row in resolve(queries, 'install', items, pin=True)])


def _check_outcomes(queries, action, rows, status):
    """Keep verified successes even if another package in the command failed."""
    actual = {}
    removed = set()
    if action == 'remove':
        try:
            source = rows[0].source
            key = 'casks' if source == 'cask' else 'formulae'
            payload = json.loads(queries.capture('info', '--json=v2', '--installed', '--' + source))
            if not isinstance(payload, dict) or key not in payload:
                raise ValueError('Missing installed package inventory')
            installed = set()
            for record in inventory_items(payload, key):
                name = (record.get('full_token') or record.get('token')) if source == 'cask' else (
                    record.get('full_name') or record.get('name'))
                installed.add(package_name(name).split('/')[-1])
            removed = {r.name for r in rows if r.name.split('/')[-1] not in installed}
        except (BrewError, OSError, ValueError):
            installed = None
    else:
        actual = installed_selection_versions(queries, rows)
    verified, outcomes = [], []
    for row in rows:
        version = actual.get((row.source, row.name))
        if action == 'remove':
            ok = row.name in removed
            known = installed is not None
        else:
            ok = version == row.target or (row.target == 'latest' and version is not None and version != row.current)
            known = version is not None
        if ok:
            verified.append(row)
        state = 'verified' if ok else 'failed' if status else 'unchanged' if known else 'unverified'
        outcomes.append(dict(id=f'{row.source}:{row.name}', state=state, actual=version))
    # Preserve unrelated snapshots. When the actual version is unavailable,
    # patch_selector_cache drops only snapshots that require that missing key.
    changed = verified if action == 'remove' else rows
    if changed:
        patch_selector_cache(queries, action, changed, verified_versions=actual)
    return outcomes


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
            version = '   ' + (row.target if action == 'install' else row.current)
            if action == 'update':
                version += ' → ' + row.target
            kind = text('应用', 'App') if row.source == 'cask' else text('命令行工具', 'CLI tool')
            lines.append(f'{row.name}   ·   {kind}{version}')
            if action == 'remove':
                lines.extend('   ' + clean(path) for path in row.app_targets)
        notes = channel.output(review=True)
        if notes:
            lines.append(notes)
        channel.send(dict(output='\n'.join(lines), size=None, canApply=True,
                          packages=[display(row) for row in selected], note=notes))
        channel.read('apply')
        if brew_path() != brew or identity(brew) != original:
            raise ValueError(text('Homebrew 已变化，请重新检查。', 'Homebrew changed. Check again.'))
        resolve(queries, action, [display(row) for row in selected])
        deadline = time.monotonic() + 540
        outcomes = []
        failure = None
        for argv in commands:
            source = argv[2][2:]
            rows = [row for row in selected if row.source == source]
            if failure:
                outcomes.extend(dict(id=f'{source}:{row.name}', state='notRun') for row in rows)
                continue
            try:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise TimeoutError(text('操作超时，请刷新软件列表。', 'Timed out. Refresh the list.'))
                status = run(argv, env=dict(queries.env, NONINTERACTIVE='1',
                                            HOMEBREW_NO_INSTALL_CLEANUP='1'), timeout=remaining).returncode
                detail = channel.output()
            except (OSError, subprocess.TimeoutExpired) as exc:
                status, detail = 1, str(exc) + '\n' + channel.output()
            checked = _check_outcomes(queries, action, rows, status)
            outcomes.extend(checked)
            if status:
                failure = failure_response(detail, cask=source == 'cask')
            elif any(item['state'] != 'verified' for item in checked):
                hint = text('未能确认所有项目已生效，请刷新检查实际状态。',
                            'Could not verify every change. Refresh to check the installed versions.')
                failure = dict(success=False, output=hint + '\n' + detail, guidance=hint)
        report = failure or dict(success=True, output=text('操作完成', 'Completed') + '\n\n' + '\n'.join(lines))
        report['outcomes'] = outcomes
        channel.send(report)
