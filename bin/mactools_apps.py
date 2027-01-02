"""Native macOS apps, inspected and removed by the vendored Mole engine.

The list is cheap: no leftovers, Spotlight sizing or Homebrew commands. Each
uninstall builds an identity-bound plan with Mole's personal-data review.
"""
import hashlib
import json
import math
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
from dataclasses import dataclass
from pathlib import Path

from mactools_mole import run_engine, unpack_bundle
from mactools_packages import cask_app_targets
from mactools_runtime import text

APP_ID = re.compile(r'app-[0-9a-f]{64}\Z')


def _environment(*, local_only=False):
    env = dict(os.environ)
    # Do not inherit test bypasses, shell initialization hooks, or Mole state.
    for key in list(env):
        if (key in ('BASH_ENV', 'ENV', 'SHELLOPTS', 'BASHOPTS') or
                key.startswith(('BASH_FUNC_', 'MOLE_'))):
            env.pop(key, None)
    env.update(HOME=str(Path.home().resolve()), HOMEBREW_NO_AUTO_UPDATE='1',
               HOMEBREW_NO_ENV_HINTS='1', HOMEBREW_NO_COLOR='1',
               MACTOOLS_APPS_PYTHON=sys.executable)
    if local_only:
        env["MOLE_LOCAL_APPS_ONLY"] = "1"
    return env


def _safe_text(value):
    return ''.join(char for char in str(value) if char.isprintable())


@dataclass(frozen=True)
class App:
    id: str
    name: str
    version: str
    path: str
    bundle_id: str
    cask_name: str = ''
    store: bool = False


def _store_installed(location):
    """App Store builds ship Contents/_MASReceipt/receipt; that is the proof."""
    receipt = location / 'Contents/_MASReceipt'
    try:
        if (receipt / 'receipt').is_file():
            return True
        return receipt.is_dir() and any(True for _ in receipt.iterdir())
    except OSError:
        return False


def needs_admin(app):
    """Match Mole's Trash-mode preflight. The reviewed plan is authoritative."""
    return not os.access(os.path.dirname(app.path), os.W_OK)


def _app(path, bundle_id='', name=''):
    absolute = os.path.abspath(path)
    if '|' in absolute or any(ord(char) < 32 or ord(char) == 127 for char in absolute):
        raise ValueError('Application path contains unsupported control characters or |.')
    location = Path(absolute)
    if location.is_symlink() or not location.is_dir() or location.suffix.lower() != '.app':
        raise ValueError('Application is missing, changed, or is a symbolic link.')
    metadata = {}
    for plist in (location / 'Contents/Info.plist', location / 'Info.plist'):
        try:
            with plist.open('rb') as stream:
                metadata = plistlib.load(stream)
            if isinstance(metadata, dict):
                break
            metadata = {}
        except (OSError, plistlib.InvalidFileException, ValueError, TypeError):
            metadata = {}
    version = metadata.get('CFBundleShortVersionString') or metadata.get('CFBundleVersion') or ''
    bundle_id = metadata.get('CFBundleIdentifier') or bundle_id or 'unknown'
    return App('app-' + hashlib.sha256(os.fsencode(absolute)).hexdigest(),
               _safe_text(name or location.stem), _safe_text(version), absolute,
               _safe_text(bundle_id), store=_store_installed(location))


def installed_apps(timeout=15, *, local_only=False):
    """List eligible apps using Mole's discovery policy, without scanning data."""
    with tempfile.TemporaryDirectory(prefix='mactools-app-list-') as temporary:
        folder = Path(temporary)
        unpack_bundle(folder / 'engine')
        output = folder / 'apps.bin'
        output.touch(mode=0o600)
        status = run_engine(['/bin/bash', str(folder / 'engine/mactools-apps.sh'),
                             'list', str(output)], _environment(local_only=local_only), timeout)
        if status:
            raise ValueError(text('无法读取本机应用列表。', 'Could not read installed applications.'))
        records = output.read_bytes().split(b'\0')
        if records[-1:] == [b'']:
            records.pop()
        if len(records) % 3:
            raise ValueError('Incomplete application inventory.')
        found = {}
        for index in range(0, len(records), 3):
            path, bundle, name = (os.fsdecode(item) for item in records[index:index + 3])
            try:
                app = _app(path, bundle, name)
            except ValueError:
                continue  # Apps may disappear while an inventory is being read.
            found[app.id] = app
        return sorted(found.values(), key=lambda app: (app.name.casefold(), app.path))


def resolve_apps(ids, timeout=15, *, local_only=False):
    """Resolve only emitted IDs; no arbitrary path from a search query is used."""
    ids = list(dict.fromkeys(ids))
    if not ids or any(not APP_ID.fullmatch(value) for value in ids):
        raise ValueError('Invalid application selection.')
    inventory = installed_apps(timeout, local_only=True) if local_only else installed_apps(timeout)
    found = {app.id: app for app in inventory}
    if any(value not in found for value in ids):
        raise ValueError(text('所选应用已变化，请刷新后重新选择。',
                              'Selected application changed; refresh and select it again.'))
    return [found[value] for value in ids]


def _brew_capture(brew, arguments, timeout):
    process = subprocess.Popen([brew] + list(arguments), env=_environment(),
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, text=True, start_new_session=True)
    previous_term = None
    if threading.current_thread() is threading.main_thread():
        previous_term = signal.getsignal(signal.SIGTERM)

        def terminate(signum, frame):
            raise SystemExit(128 + signum)

        signal.signal(signal.SIGTERM, terminate)
    try:
        try:
            output, error = process.communicate(timeout=timeout)
        except BaseException:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.communicate()
            raise
        if process.returncode:
            raise ValueError(text('无法验证 Homebrew 应用来源：', 'Cannot verify Homebrew app ownership: ') + brew)
        return output
    finally:
        if previous_term is not None:
            signal.signal(signal.SIGTERM, previous_term)


def _brew_candidates():
    candidates = [shutil.which('brew'), '/opt/homebrew/bin/brew', '/usr/local/bin/brew']
    return sorted({str(Path(path).resolve()) for path in candidates if path and os.access(path, os.X_OK)})


def _cask_owners(selected, timeout):
    """Bind each installed artifact to its owning brew prefix and full token.

    Mole's upstream detector scans both Caskrooms but invokes PATH brew. That
    is insufficient on dual-prefix Macs. Ask every installed prefix and refuse
    ambiguous ownership rather than uninstalling a same-name cask elsewhere.
    """
    brews = _brew_candidates()
    owners = {}
    by_name = {Path(app.path).name.casefold() for app in selected}
    for brew in brews:
        payload = json.loads(_brew_capture(brew, ['info', '--json=v2', '--installed', '--cask'], timeout))
        records = payload.get('casks') if isinstance(payload, dict) else None
        if not isinstance(records, list) or any(not isinstance(item, dict) for item in records):
            raise ValueError('Invalid installed Homebrew cask inventory.')
        for record in records:
            token = record.get('full_token') or record.get('token')
            if not isinstance(token, str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9@+_.-]*(?:/[A-Za-z0-9][A-Za-z0-9@+_.-]*){0,2}', token):
                raise ValueError('Invalid installed cask identity.')
            if not isinstance(record.get('artifacts', []), list):
                raise ValueError('Invalid Homebrew cask artifacts.')
            targets = list(cask_app_targets(record))
            artifact_names = {Path(name).name.casefold() for name in targets}
            if not artifact_names.intersection(by_name):
                continue
            # `list <cask>` renders installed artifact targets, including the
            # saved appdir and target rename. JSON app basenames alone cannot
            # prove ownership and are only a cheap prefilter.
            installed = re.sub(r'\x1b\[[0-9;]*m', '',
                               _brew_capture(brew, ['list', '--cask', token], timeout)).splitlines()
            # Non-TTY Homebrew lists raw Caskroom paths. App artifacts there
            # are symlinks to the installed bundle; resolve them before matching.
            installed_paths = set()
            for line in installed:
                path = re.sub(r'(?i)([.]app) \(.*\)$', r'\1', line)
                if path.startswith(('/', '~/')) and path.lower().endswith('.app'):
                    installed_paths.add(os.path.realpath(os.path.expanduser(path)))
            for app in selected:
                if os.path.realpath(app.path) not in installed_paths:
                    continue
                # A cask can own multiple apps. Per-app removal cannot express
                # consent to remove all members, even with --keep-leftovers.
                if len(installed_paths) != 1 or len(targets) != 1:
                    members = sorted(installed_paths) if len(installed_paths) >= len(targets) else targets
                    raise ValueError(text('此套件包含多个应用，无法单独卸载。请在软件管理中核对整个套件：',
                                          'Cannot remove an individual app from this suite. Review the whole cask in Software: ')
                                     + token + '\n' + '\n'.join(_safe_text(p) for p in members))
                identity = (brew, token)
                if app.path in owners and owners[app.path] != identity:
                    raise ValueError(text('应用被多个 Homebrew 来源声明，请先解决来源冲突：',
                                          'Multiple Homebrew sources claim this app; resolve ownership first: ') + app.path)
                owners[app.path] = identity
    return owners


@dataclass(frozen=True)
class Leftover:
    app: str
    path: str
    personal: bool
    selected: bool
    size: int = 0


class AppUninstallPlan:
    """A private snapshot of exact app bundles and chosen Mole leftovers."""
    def __init__(self, apps, timeout=60, with_data=None, scan_timeout=120, *, interactive=True, bundle_only=False):
        self.interactive = interactive
        self.bundle_only = bundle_only
        self.apps = list({app.id: app for app in apps}.values())
        if not self.apps:
            raise ValueError('No applications selected.')
        for app in self.apps:
            if _app(app.path).id != app.id:
                raise ValueError('Invalid application identity.')
        self.timeout = timeout
        if not math.isfinite(scan_timeout) or scan_timeout <= 0:
            raise ValueError('--scan-timeout must be a positive finite number')
        # Leftover discovery traverses app bundles and user libraries. Its
        # budget is independent of the short Homebrew metadata query timeout.
        self.scan_timeout = scan_timeout * len(self.apps)
        # In the desktop picker every leftover starts as a candidate. Only
        # choose_leftovers() may admit one into the execution ledger.
        default = 'own' if interactive else 'manual'
        self.data_mode = {None: default, True: '1', False: '0'}[with_data]
        self.reviewed = False
        self.skipped = set()
        self.cask_names = set()
        self.cask_identities = set()
        self._owners = {}
        self._owner_executables = {}
        self._temporary = tempfile.TemporaryDirectory(prefix='mactools-uninstall-')
        self.path = Path(self._temporary.name)
        self._unpacked = False
        self._scanned = set()
        self._selected = set()
        for name in ('request.bin', 'details.bin', 'approved.bin', 'casks.bin', 'owners.bin'):
            (self.path / name).touch(mode=0o600)
        (self.path / 'request.bin').write_bytes(b''.join(os.fsencode(app.path) + b'\0' for app in self.apps))

    @staticmethod
    def _executable_identity(path):
        info = os.stat(path)
        return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)

    def close(self):
        self._temporary.cleanup()

    def _run(self, mode, timeout=None, clean_leftovers=True, prepare_menu=False):
        if not self._unpacked:
            unpack_bundle(self.path / 'engine')
            self._unpacked = True
        argv = ['/bin/bash', str(self.path / 'engine/mactools-apps.sh'), mode]
        if mode in ('preview', 'choose'):
            argv += [str(self.path / name) for name in ('request.bin', 'details.bin', 'approved.bin', 'casks.bin')]
            argv += [self.data_mode, str(self.path / 'owners.bin')]
            if mode == 'preview':
                argv.append('1' if prepare_menu else '0')
        else:
            argv += [str(self.path / name) for name in ('details.bin', 'approved.bin', 'owners.bin')]
            argv.append('0' if clean_leftovers else '1')
        budget = timeout if timeout is not None else self.scan_timeout
        try:
            env = _environment(local_only=self.bundle_only)
            if self.bundle_only:
                env['MOLE_BUNDLE_ONLY'] = '1'
            status = run_engine(argv, env, budget, interactive=mode == 'apply' and self.interactive)
        except subprocess.TimeoutExpired as error:
            self.reviewed = False
            if mode != 'preview':
                raise
            raise ValueError(text(
                f'应用残留扫描超时（{budget:g} 秒），未执行卸载。可使用 macr --scan-timeout 240 增加每个应用的扫描时间。',
                f'Application leftover scan timed out after {budget:g} seconds; no apps were uninstalled. '
                'Use macr --scan-timeout 240 to allow more time per app.')) from error
        if status:
            self.reviewed = False
            raise ValueError(text(f'应用卸载{ "执行" if mode == "apply" else "预览" }未完成（状态 {status}）。',
                                  f'Application uninstall {mode} incomplete (status {status}).'))
        return status

    def preview(self, prepare_menu=True):
        self.reviewed = False
        self._needs_choice = self.data_mode == 'manual'
        self.skipped.clear()
        self._scanned.clear()
        self._selected.clear()
        (self.path / 'details.bin.optional').write_bytes(b'')
        self.leftovers = {}
        self.cask_names = set()
        self.cask_identities = set()
        self._owners = _cask_owners(self.apps, self.timeout)
        self.cask_identities = set(self._owners.values())
        self._owner_executables = {brew: self._executable_identity(brew)
                                   for brew, _ in self.cask_identities}
        (self.path / 'owners.bin').write_bytes(b''.join(
            os.fsencode(value) + b'\0' for path, owner in self._owners.items()
            for value in (path,) + owner))
        self._run('preview', prepare_menu=prepare_menu or self._needs_choice)

        options = (self.path / 'details.bin.options').read_bytes().split(b'\0')
        if options.pop() or len(options) != 2 * len(self.apps):
            raise ValueError('Incomplete leftover options.')
        approved = self._approved_identities()
        if self._needs_choice and approved.keys() != {os.fsencode(app.path) for app in self.apps}:
            raise ValueError('Unexpected targets before leftover selection.')
        if self.bundle_only and any(options):
            raise ValueError('Unexpected leftovers in app-only preview.')
        self._snapshots = {**self._approved_identities('details.bin.optional'), **approved}
        for i, app in enumerate(self.apps):
            for personal in (False, True):
                for raw in options[2 * i + int(personal)].split(b'\n'):
                    if not raw:
                        continue
                    path = os.fsdecode(raw)
                    if self._needs_choice and raw not in self._snapshots:
                        self.skipped.add(path)
                        continue
                    self._scanned.add(path)
                    if raw in approved:
                        self._selected.add(path)
                    if raw not in self._snapshots or (personal and self.data_mode == '0'):
                        continue
                    size = int(self._snapshots[raw][-1].split(b':', 1)[0])
                    self.leftovers.setdefault(path, Leftover(app.name, path, personal, raw in approved, size))
        self._finish_preview()

    def choose_leftovers(self, paths):
        if not self.reviewed:
            raise ValueError('Preview required before selection.')
        self.reviewed = False
        paths = set(paths)
        if not paths.issubset(self.leftovers):
            raise ValueError('Invalid leftover selection.')
        (self.path / 'details.bin.selected').write_bytes(b''.join(os.fsencode(p) + b'\0' for p in paths))
        self._run('choose', timeout=600)
        approved = self._approved_identities()
        expected = {os.fsencode(app.path) for app in self.apps} | {os.fsencode(p) for p in paths}
        if approved.keys() != expected or any(self._snapshots.get(p) != identity for p, identity in approved.items()):
            raise ValueError(text('选择期间文件已变化，请重新预览。',
                                  'A target changed during selection. Preview again.'))
        self._selected = paths
        self._finish_preview()
        self._needs_choice = False

    def _approved_identities(self, filename='approved.bin'):
        data = (self.path / filename).read_bytes()
        if not data and filename == 'details.bin.optional':
            return {}
        fields = data.split(b'\0')
        # ma_apps_record writes five NUL-terminated fields per target.
        if fields.pop() or not fields or len(fields) % 5:
            raise ValueError('Incomplete application identity records.')
        return {fields[i]: fields[i+1:i+5] for i in range(0, len(fields), 5)}

    def _finish_preview(self):
        details = (self.path / 'details.bin').read_bytes()
        if not details or not details.endswith(b'\0') or details.count(b'\0') != len(self.apps):
            raise ValueError('Incomplete application uninstall preview.')
        self._prepare_apps_only_details()
        self.cask_names = {os.fsdecode(value) for value in (self.path / 'casks.bin').read_bytes().split(b'\0') if value}
        self.reviewed = True

    @property
    def requires_admin(self):
        """Read the same per-app authorization decision the engine will use."""
        if not self.reviewed:
            raise ValueError('Application preview required.')
        records = (self.path / 'details.bin').read_bytes().split(b'\0')
        if records.pop() or len(records) != len(self.apps):
            raise ValueError('Incomplete application uninstall preview.')
        rows = [record.split(b'|') for record in records]
        if any(len(row) < 11 or row[7] not in (b'true', b'false') for row in rows):
            raise ValueError('Invalid application authorization record.')
        return any(row[7] == b'true' for row in rows)

    def reviewed_size(self, path):
        """Number of regular file bytes captured in the reviewed tree."""
        if not self.reviewed:
            raise ValueError('Application preview required.')
        return int(self._snapshots[os.fsencode(path)][-1].split(b':', 1)[0])

    def _prepare_apps_only_details(self):
        """Build a plan that removes only app bundles and keeps every leftover.

        The preview record layout is:
        name|path|bundle|total_kb|encoded_files|encoded_system_files|
        sensitive|needs_sudo|is_brew_cask|cask|encoded_diag|encoded_review|...

        Clearing the three deletion lists keeps every discovered leftover while
        preserving the bundle identity, cask ownership, and teardown fields the
        engine needs to remove just the application itself.
        """
        source = (self.path / 'details.bin').read_bytes()
        target = Path(str(self.path / 'details.bin') + '.apps-only')
        output = []
        for record in source.split(b'\0')[:-1]:
            fields = os.fsdecode(record).split('|')
            if len(fields) < 11:
                raise ValueError('Incomplete application uninstall preview.')
            for index in (4, 5, 10):
                fields[index] = ''
            output.append(os.fsencode('|'.join(fields)) + b'\0')
        target.write_bytes(b''.join(output))
        target.chmod(0o600)
        return target

    def _check_leftovers(self, clean_leftovers):
        """Check the original paths only. Never delete a new or recreated file."""
        selected = self._selected if clean_leftovers else set()
        removed = kept = 0
        warnings = []
        for path in sorted(self._scanned):
            try:
                os.lstat(path)
            except FileNotFoundError:
                if path in selected:
                    removed += 1
                else:
                    warnings.append((text('未选但已不存在', 'Unselected but missing'), path))
            except OSError:
                warnings.append((text('无法核实', 'Could not verify'), path))
            else:
                if path in selected:
                    warnings.append((text('仍存在或已重新生成', 'Still present or recreated'), path))
                else:
                    kept += 1
        if self._scanned:
            print(text(f'残留复查 · 原路径已移除 {removed} 项 · 按选择保留 {kept} 项 · 需检查 {len(warnings)} 项',
                       f'Leftover check · Removed {removed} · Kept {kept} · Check {len(warnings)}'))
            for label, path in warnings:
                print(f'  {label}  {_safe_text(path)}')
        return not warnings

    def apply(self, timeout=600, clean_leftovers=True):
        if not self.reviewed:
            raise ValueError('Preview the application uninstall plan before applying it.')
        # A plan is one-shot even if the process fails after doing partial work.
        try:
            if self._needs_choice:
                raise ValueError(text('请先确认残留选择。', 'Review the leftover selection first.'))
            if not self.interactive and self.requires_admin:
                raise PermissionError(text('请在终端运行 ma remove 完成授权。',
                                           'Run ma remove in Terminal for authorization.'))
            if any(self._executable_identity(brew) != identity
                   for brew, identity in self._owner_executables.items()):
                raise ValueError('Homebrew executable changed after preview; select again.')
            if _cask_owners(self.apps, self.timeout) != self._owners:
                raise ValueError('Homebrew application ownership changed after preview; select again.')
            try:
                status = self._run('apply', timeout, clean_leftovers=clean_leftovers)
            finally:
                verified = self._check_leftovers(clean_leftovers)
            return status if verified else 1
        finally:
            self.reviewed = False


def preview_detail(app_id, timeout=15):
    apps = resolve_apps([app_id], timeout)
    app = apps[0]
    print(f'{app.name} · App (Mole)', flush=True)
    print(text('已安装：', 'Installed: ') + (app.version or '—'), flush=True)
    print(text('位置：', 'Path: ') + app.path, flush=True)
    print('Bundle ID: ' + app.bundle_id, flush=True)
    print(text('来源：', 'Source: ') + (text('App Store', 'App Store') if app.store
                                     else text('其他渠道', 'Other')), flush=True)
    if needs_admin(app):
        print(text('卸载需要管理员授权（sudo）。', 'Removal requires administrator authorization (sudo).'), flush=True)
    print('\n' + text('按 Enter 后扫描应用及残留，确认前显示完整计划。',
                       'Press Enter to scan the app and leftovers, then review the full plan before confirming.'), flush=True)
