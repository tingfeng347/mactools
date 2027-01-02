"""Interactive plans kept alive by a single desktop bridge session."""

import os
import stat
import subprocess
import time
from contextlib import ExitStack, closing
from pathlib import Path
from types import SimpleNamespace

from mactools_apps import AppUninstallPlan, installed_apps, resolve_apps
from mactools_cleanup import cache_info, cache_size, development_plan
from mactools_mole import MOLE_DEV_ACTIONS, MolePlan, mole_info
from mactools_packages import Row, invalidate_selector_cache, patch_selector_cache
from mactools_runtime import brew_path, text
from mactools_system import (apply_cleanup, cleanup_actions, cleanup_choices,
                             cleanup_info, execute_cleanup)


def _own_app(app):
    bundle = os.environ.get('MACTOOLS_DESKTOP_APP')
    return (app.bundle_id == 'io.github.tingfeng347.MacTools' or
            bool(bundle and os.path.realpath(app.path) == os.path.realpath(bundle)))


def _application(app, size):
    return dict(id=app.id, name=app.name, version=app.version, path=app.path,
                bundleID=app.bundle_id, store=app.store, size=size)


def applications(*, extended=False):
    apps = [app for app in installed_apps(local_only=not extended) if not _own_app(app)]
    # One Spotlight query avoids traversing every application's bundle. A miss
    # simply leaves size blank. The review always uses the exact scan instead.
    sizes = {}
    if apps:
        try:
            raw = subprocess.check_output(
                ['/usr/bin/mdls', '-raw', '-name', 'kMDItemFSSize', *(app.path for app in apps)],
                timeout=4, stderr=subprocess.DEVNULL)
            values = raw.rstrip(b'\0').split(b'\0')
            if len(values) == len(apps):
                sizes = {app.id: int(value) for app, value in zip(apps, values) if value.isdigit()}
        except (OSError, subprocess.SubprocessError):
            pass
    return [_application(app, sizes.get(app.id)) for app in apps]


def _kind(item):
    if item.personal:
        return 'data'
    if '/Caches/' in item.path:
        return 'cache'
    if '/Logs/' in item.path:
        return 'log'
    if '/Preferences/' in item.path or item.path.endswith('.plist'):
        return 'preferences'
    return 'other'


def uninstall(channel, app_id, *, extended=False):
    app, = resolve_apps([app_id], local_only=not extended)
    if _own_app(app):
        raise ValueError(text('无法卸载正在运行的 MacTools。', 'Cannot uninstall the running MacTools app.'))
    with closing(AppUninstallPlan([app], interactive=False, bundle_only=not extended)) as plan:
        plan.preview(prepare_menu=True)
        size = plan.reviewed_size(app.path)
        source = 'Homebrew' if plan.cask_identities else 'App Store' if app.store else 'Local'
        # Suggested checkmarks are UI state only. The initial scan authorizes
        # no leftovers, and personal files always require explicit opt-in.
        leftovers = [dict(path=item.path, size=item.size, kind=_kind(item), personal=item.personal,
                          selected=not item.personal)
                     for item in plan.leftovers.values()]
        skipped = sorted(plan.skipped)
        channel.send(dict(app=_application(app, size), source=source, leftovers=leftovers,
                          skipped=skipped, requiresAdmin=plan.requires_admin, output=channel.output(review=True)))
        paths = channel.read('choose')['paths']
        if (not isinstance(paths, list) or any(not isinstance(p, str) for p in paths)
                or len(set(paths)) != len(paths) or not set(paths).issubset(plan.leftovers)):
            raise ValueError(text('残留选择已失效，请重新预览。', 'Invalid leftover selection. Preview again.'))
        plan.choose_leftovers(paths)
        total = size + sum(plan.leftovers[path].size for path in paths)
        admin = plan.requires_admin
        output = channel.output(review=True)
        if skipped:
            output += '\n\n' + text('以下项目无法核验，已排除在卸载计划外',
                                    'Excluded from removal because verification failed')
            output += ''.join('\n  ' + path for path in skipped)
        channel.send(dict(output=output, size=total,
                          canApply=not admin, requiresTerminal=admin))
        if admin:
            return
        channel.read('apply')
        try:
            status = plan.apply(clean_leftovers=bool(paths))
        except BaseException:
            # A failed owner command may still have changed the inventory.
            invalidate_selector_cache()
            raise
        if status:
            invalidate_selector_cache()
        else:
            patch_selector_cache(SimpleNamespace(brew=''), 'remove', [Row('app', app.id)],
                                 plan.cask_identities)
        channel.result(status)


def _options():
    return SimpleNamespace(timeout=30, list=False, dry_run=True, formula=False, cask=False,
                           dev=False, query=[], exact=False)


def _group(name, kind):
    if kind == 'brew' or name not in mole_info() or name in MOLE_DEV_ACTIONS:
        return 'dev'
    if name in ('user-cache', 'app-cache', 'browser-cache', 'cloud-cache', 'office-cache',
                'app-tools', 'vm-cache', 'app-logs', 'saved-state', 'old-app-versions',
                'orphan-app-data', 'group-cache'):
        return 'app'
    if name in ('orphan-services', 'system-cache', 'finder-metadata', 'silicon-cache',
                'device-firmware', 'local-snapshots', 'system-updates', 'periodic-maintenance',
                'disk-verify'):
        return 'system'
    return 'other'


# Opt in to broad discovery before starting even a dry run. A read of
# another app's container or of external storage can itself prompt macOS.
BASIC_CLEAN = frozenset(('formula-cache', 'cask-cache', 'autoremove', 'brew-cache',
                         'user-cache', 'rust-cache', 'jvm-cache', 'ruby-cache'))


def categories():
    result = []
    basic = BASIC_CLEAN.union(cache_info())
    for name in cleanup_choices(_options()):
        if name in MolePlan.interactive_actions:
            continue  # The desktop never escalates or launches an interactive shell.
        group, title, scope, detail = cleanup_info(name)
        result.append(dict(id=name, extended=name not in basic, group=_group(name, group), name=title,
                           detail=f'{scope} · {detail}', size=None))
    return result


def _paths(plan):
    if not isinstance(plan, MolePlan):
        return [plan.contents] if plan.reviewed_directory is not None else []
    # Only P records are direct filesystem targets. A command, database,
    # process or snapshot operation has no reliable byte estimate.
    fields = plan.ledger.read_bytes().split(b'\0')
    if fields.pop() or len(fields) % 5:
        raise ValueError('Incomplete cleanup ledger')
    paths = []
    for i in range(0, len(fields), 5):
        if fields[i] == b'M':
            continue  # matching container metadata
        if fields[i] != b'P':
            return None
        path = Path(os.fsdecode(fields[i + 1]))
        if not path.is_absolute():
            return None
        paths.append(path)
    return paths


def _size(paths, deadline, measured=None):
    if paths is None:
        return None
    total, roots = 0, set()
    for path in sorted(set(paths), key=lambda item: len(item.parts)):
        if any(parent in roots for parent in path.parents):
            continue
        roots.add(path)
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return None
        try:
            info = path.lstat()
        except OSError:
            return None
        if stat.S_ISREG(info.st_mode):
            total += info.st_size
        elif stat.S_ISDIR(info.st_mode):
            prior = (measured or {}).get(path)
            if prior is not None:
                reviewed, measurement = prior
                if not os.path.samestat(reviewed, info):
                    return None
                size, complete = measurement
            else:
                size, complete = cache_size(path, seconds=min(remaining, 0.5))
            if not complete:
                return None
            total += size
        else:
            return None
    return total


def _brew_preview(channel, args, matches):
    if not matches:
        return ''
    if execute_cleanup(args, matches, []):
        raise ValueError(text('Homebrew 预览失败。', 'Homebrew preview failed.'))
    return channel.output(review=True)


def _measurements(plans):
    return {plan.contents: (plan.reviewed_directory, plan.measurement)
            for plan in plans if getattr(plan, 'measurement', None) is not None}


def _estimate(channel, item, args, extended):
    """Each category is independent. A failed estimate never authorizes apply."""
    name = item['id']
    try:
        with ExitStack() as stack:
            if name in cache_info():
                plan = development_plan(name, args.timeout)
                if not plan:
                    return dict(item, scanState='absent' if name == 'xcode-derived' else 'notInstalled')
            elif name in mole_info():
                plan = stack.enter_context(closing(MolePlan(name, args.timeout, basic_scan=not extended)))
            else:
                try:
                    brew_path()
                except ValueError:
                    return dict(item, scanState='notInstalled')
                return dict(item, scanState='previewOnly')
            plan.preview()
            paths = _paths(plan)
            if name in cache_info() and not paths:
                return dict(item, scanState='absent')
            if paths is None or cleanup_info(name)[0] == 'review':
                return dict(item, scanState='previewOnly')
            size = _size(paths, time.monotonic() + 3, _measurements([plan]))
            return dict(item, size=size, scanState='measured' if size is not None else 'unavailable')
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        return dict(item, scanState='failed', scanError=str(error)[:500])
    finally:
        channel.output()


def cleanup(channel, ids, *, estimate=False, extended=False):
    catalog = {item['id']: item for item in categories()}
    if not ids or len(set(ids)) != len(ids) or not set(ids).issubset(catalog):
        raise ValueError(text('请选择有效的清理项目。', 'Select valid cleanup categories.'))
    if not extended and any(catalog[name]['extended'] for name in ids):
        raise ValueError(text('请先开启扩展扫描。', 'Enable extended scanning first.'))
    args = _options()
    if estimate:
        channel.send([_estimate(channel, catalog[name], args, extended) for name in ids])
        return
    with ExitStack() as stack:
        plans, brew = [], []
        for name in ids:
            if name in cache_info():
                plan = development_plan(name, args.timeout)
                if plan:
                    plans.append(plan)
            elif name in mole_info():
                plans.append(stack.enter_context(closing(MolePlan(name, args.timeout, basic_scan=not extended))))
            else:
                brew.append(name)
        # Keep application-owned cache discovery messages with the preview.
        messages = channel.output(review=True)
        matches = cleanup_actions(brew_path(), args, brew) if brew else []
        brew_output = _brew_preview(channel, args, matches)
        if plans and execute_cleanup(args, [], plans):
            raise ValueError(text('清理预览失败。', 'Cleanup preview failed.'))
        preview = channel.output(review=True) if plans else ''
        groups = {plan.name: _paths(plan) for plan in plans}
        deadline = time.monotonic() + 3
        reviews = {}
        commands = {name for name, _ in matches}
        for name in ids:
            if name in commands:
                reviews[name] = 'command'
            elif cleanup_info(name)[0] == 'review':
                reviews[name] = 'reviewOnly'
            elif name in ('formula-cache', 'cask-cache') and 'brew-cache' in ids:
                reviews[name] = 'covered'
            elif name not in groups or groups[name] == []:
                reviews[name] = 'skipped'
            else:
                reviews[name] = 'included'
        paths = None if matches or None in groups.values() else [
            path for group in groups.values() for path in group]
        admin = bool(MolePlan.interactive_actions.intersection(ids))
        actionable = [plan for plan in plans if reviews[plan.name] == 'included']
        can_apply = not admin and bool(matches or actionable)
        note = ''
        if admin:
            note = text('选中的系统项目需要管理员帮助。', 'These system items require an administrator.')
        elif not can_apply:
            note = text('没有可执行的清理项目。', 'No actionable cleanup targets.')
        output = '\n\n'.join(v for v in (messages, brew_output, preview, note) if v)
        channel.send(dict(output=output, size=_size(paths, deadline, _measurements(plans)), canApply=can_apply,
                          requiresTerminal=admin, reviews=reviews))
        if not can_apply:
            return
        channel.read('apply')
        if matches and _brew_preview(channel, args, matches) != brew_output:
            raise ValueError(text('Homebrew 清理目标已改变，请重新预览。',
                                  'Homebrew cleanup targets changed. Preview again.'))
        try:
            status = apply_cleanup(args, matches, actionable)
        finally:
            if matches:
                invalidate_selector_cache()
        channel.result(status)
