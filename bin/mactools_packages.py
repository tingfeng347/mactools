"""Homebrew formula/cask selectors. Queries are bounded; actions keep native prompts."""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from contextlib import contextmanager
from dataclasses import dataclass, field, replace
import json
import math
import os
from pathlib import Path
import re
import shlex
import shutil
import signal
import subprocess
import sys
import threading
import time
import tempfile
import unicodedata

from mactools_runtime import atomic_write, brew_env, brew_path, cache_dir, command, confirm, save_json, text

CACHE_SECONDS = 3600
SELECTOR_CACHE_SECONDS = 24 * 3600
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9@+_.-]*(?:/[A-Za-z0-9][A-Za-z0-9@+_.-]*){0,2}$")


class BrewError(Exception):
    def __init__(self, message, code=1):
        super().__init__(message)
        self.code = code if code > 0 else 1


def clean(value):
    return re.sub(r"[\x00-\x1f\x7f]", " ", str(value))


def without_color(value):
    return re.sub(r"\x1b\[[0-9;]*m", "", value)


def display_width(value):
    return sum(2 if unicodedata.east_asian_width(char) in ("W", "F") else 1 for char in value)


def cell(value, width, right=False, center=False):
    padding = " " * max(0, width - display_width(value))
    if center:
        left = len(padding) // 2
        return padding[:left] + value + padding[left:]
    return padding + value if right else value + padding


def clip_cell(value, width):
    if display_width(value) <= width:
        return value
    result, used = '', 0
    for char in value:
        size = 2 if unicodedata.east_asian_width(char) in ('W', 'F') else 1
        if used + size > width - 1:
            break
        result += char
        used += size
    return result + '…'


def selector_widths(action, terminal_width=None, preview_percent=42, preview_threshold=50):
    columns = terminal_width or shutil.get_terminal_size((120, 24)).columns
    inner = max(40, columns - 4)
    preview = int(inner * preview_percent / 100)
    # Match fzf's right preview and its narrow-window fallback below.
    available = inner - preview - 4 if preview >= preview_threshold else inner - 4
    version_columns = 2 if action == "update" else 1
    version_width = 18
    # Keep versions beside the names instead of stretching to the list's edge.
    name_width = max(20, min(40, available - 8 - 2 - version_columns * version_width - (version_columns + 1)))
    return name_width, version_width


def package_name(value):
    if not isinstance(value, str) or not NAME.fullmatch(value):
        raise ValueError(text("Homebrew 返回了无效的软件名", "Homebrew returned an invalid package name"))
    return value


def app_path_key(value):
    """Normalize a local app bundle path for exact cask ownership matching.

    Relative artifact names are deliberately rejected: without an absolute
    target Homebrew's appdir may differ from the app we are looking at.
    """
    if not isinstance(value, str) or not value:
        return ''
    try:
        expanded = os.path.expanduser(value)
        if not os.path.isabs(expanded):
            return ''
        return os.path.normcase(os.path.realpath(expanded))
    except (OSError, ValueError):
        return ''


def cask_app_targets(item):
    """One effective destination per app, including renamed artifacts."""
    artifacts = item.get('artifacts')
    if not isinstance(artifacts, list):
        return
    for artifact in artifacts:
        if not isinstance(artifact, dict) or not isinstance(artifact.get('app'), list):
            continue
        entries = artifact['app']
        target = artifact.get('target') or next((v.get('target') for v in entries
                                                if isinstance(v, dict) and v.get('target')), None)
        if isinstance(target, str) and target:
            yield target
        else:
            yield from (v for v in entries if isinstance(v, str) and v)


def cask_app_paths(item):
    """Only absolute destinations prove ownership in the list."""
    return {key for key in map(app_path_key, cask_app_targets(item)) if key}


def cask_icon_path(item):
    """Local display hint only. A relative artifact never establishes ownership."""
    roots = (Path('/Applications'), Path.home() / 'Applications')
    artifacts = item.get('artifacts')
    if not isinstance(artifacts, list):
        return ''
    for artifact in artifacts:
        if not isinstance(artifact, dict) or not isinstance(artifact.get('app'), list):
            continue
        for value in [artifact.get('target'), *reversed(artifact['app'])]:
            if isinstance(value, dict):
                value = value.get('target')
            if not isinstance(value, str) or not value.endswith('.app') or '\x00' in value:
                continue
            path = Path(value)
            candidates = [root / value for root in roots] if path.name == value else [path]
            for candidate in candidates:
                if (candidate.parent in roots and not candidate.parent.is_symlink()
                        and not candidate.is_symlink() and candidate.is_dir()):
                    return str(candidate)
    return ''


def app_alias_path():
    return cache_dir() / 'app-casks.json'


def app_name_key(value):
    """Normalize a bundle name so a cask build matches its store counterpart."""
    key = ''.join(char for char in str(value).casefold() if char.isalnum())
    for suffix in ('macos', 'mac', 'osx', 'desktop'):
        if key.endswith(suffix) and len(key) - len(suffix) >= 4:
            return key[:-len(suffix)]
    return key


def store_duplicate_casks(queries, casks, timeout, *, local_only=False, metadata=None):
    """Map selected cask names to the App Store app that already provides them.

    A store build and a Homebrew cask can carry different bundle identifiers
    and different bundle names, so the artifact name is normalized instead of
    trusting a single identifier. Anything unproven stays installable.
    """
    from mactools_apps import installed_apps
    if not casks:
        return {}
    try:
        store = {}
        apps = installed_apps(timeout, local_only=True) if local_only else installed_apps(timeout)
        for app in apps:
            if app.store:
                store.setdefault(app_name_key(app.name), app.name)
    except (OSError, ValueError):
        print(text('警告：无法读取 App Store 清单，请检查是否已安装同名应用。',
                   'Warning: App Store inventory unavailable. Check for existing copies.'), file=sys.stderr)
        return {}
    if not store:
        return {}
    duplicates = {}
    for row in casks:
        try:
            if metadata is not None and row.name in metadata:
                items = [metadata[row.name]]
            else:
                data = json.loads(queries.capture('info', '--json=v2', '--cask', package_name(row.name)))
                items = inventory_items(data, 'casks')
        except (BrewError, ValueError, TypeError):
            print(text(f'警告：无法核对 {row.name} 的 App Store 副本。',
                       f'Warning: could not check for an App Store copy of {row.name}.'), file=sys.stderr)
            continue
        for item in items:
            for path in cask_app_paths(item):
                match = store.get(app_name_key(Path(path).stem))
                if match:
                    duplicates[row.name] = match
                    break
    return duplicates


def app_alias_map():
    """Read cached cask tokens keyed by the exact installed app bundle path.

    The token is a search hint only. A selected app row is still resolved and
    revalidated against the live inventory before anything is removed.
    """
    try:
        payload = json.loads(app_alias_path().read_text())
    except (OSError, ValueError):
        return {}
    if not isinstance(payload, dict):
        return {}
    aliases = {}
    for path, token in payload.items():
        key = app_path_key(path)
        if key and isinstance(token, str) and NAME.fullmatch(token):
            aliases[key] = token
    return aliases


def save_app_alias_map(aliases):
    """Replace the alias hint file atomically; failures never block a listing."""
    try:
        if aliases == app_alias_map():
            return
        save_selector_payload(app_alias_path(), dict(sorted(aliases.items())))
    except OSError:
        pass


@dataclass(frozen=True)
class Row:
    source: str
    name: str
    current: str = "-"
    target: str = "-"
    display_name: str = ""
    # Local-only hint used to hide a cask row when its exact app bundle is
    # already shown. It is deliberately absent from selector/cache records.
    app_path: str = field(default="", compare=False, repr=False)
    # Local-only search hint: the owning cask token of a managed app. It keeps
    # the merged app row searchable without bringing the duplicate cask back.
    search_alias: str = field(default="", compare=False, repr=False)
    # A catalog cache hit can help display a name, never authorize installing it.
    cached_name: bool = field(default=False, compare=False, repr=False)
    app_targets: tuple = field(default=(), compare=False, repr=False)

    def line(self):
        return "\t".join((self.source, self.name, clean(self.current), clean(self.target)))

    def selector_line(self, action, widths=None):
        # Keep canonical fields hidden for preview commands and selection validation.
        source = self.source
        current = clean(self.current) if self.current != "-" else text("未安装", "Not installed")
        name_width, version_width = widths or selector_widths(action, preview_percent=30, preview_threshold=30)
        official = '/' not in self.name or self.name.startswith('homebrew/')
        kind = cell(source, 8)
        label = clean(self.display_name or self.name)
        alias = clean(self.search_alias)
        suffix = ''
        # On narrow terminals use a trailing searchable field so the token
        # stays intact without displacing the installed-version column.
        overflow = ''
        if alias and alias.casefold() != label.casefold():
            if display_width(alias) <= name_width - display_width(label) - 3:
                suffix = ' · ' + alias
            else:
                overflow = alias
        colored = not os.environ.get('NO_COLOR') and os.environ.get('TERM') != 'dumb'
        installed = self.current != '-'
        check = '✓' if installed else ' '
        if suffix:
            padding = ' ' * max(0, name_width - display_width(label + suffix))
            if colored:
                name = f'\033[37m{label}\033[38;5;243m{suffix}\033[0m{padding}'
            else:
                name = label + suffix + padding
        else:
            name = cell(label, name_width)
            if colored:
                name = f'\033[37m{name}\033[0m'
        if colored:
            color = '38;5;220' if source == 'app' else ('38;5;75' if official else '38;5;141')
            kind = f'\033[{color}m{kind}\033[0m'
            if installed:
                check = f'\033[38;5;78m{check}\033[0m'
        version = clip_cell(current, version_width)
        installed_version = version + ' ' + check if installed else version
        if action == 'update':
            installed_version += ' ' * (version_width + 2 - display_width(without_color(installed_version)))
        columns = [kind, name, installed_version]
        if action == "update":
            columns.append(clip_cell(clean(self.target), version_width))
        elif overflow:
            columns.append(f'\033[38;5;243m{overflow}\033[0m' if colored else overflow)
        return self.line() + "\t" + "\t".join(columns)

    @classmethod
    def parse(cls, line):
        parts = line.split("\t")
        if len(parts) < 4 or parts[0] not in ("formula", "cask", "app"):
            raise ValueError("Invalid package selection")
        if parts[0] == 'app':
            if not re.fullmatch(r'app-[a-f0-9]{64}', parts[1]):
                raise ValueError('Invalid application selection')
            return cls(*parts[:4])
        return cls(parts[0], package_name(parts[1]), parts[2], parts[3])


@contextmanager
def _register_preview_child():
    """Replay pending signals only once a child can be stopped and reaped."""
    pending = {}
    saved = {}

    def defer(signum, frame):
        pending[signum] = frame

    def replay():
        for sig, frame in pending.items():
            saved[sig](sig, frame)

    try:
        if threading.current_thread() is threading.main_thread():
            for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGALRM):
                if callable(signal.getsignal(sig)):
                    saved[sig] = signal.signal(sig, defer)
        yield replay
    finally:
        for sig, handler in saved.items():
            signal.signal(sig, handler)


class Queries:
    """Own query processes so leaving fzf also stops outstanding brew requests."""
    def __init__(self, brew, timeout, detached=True):
        self.brew, self.timeout = brew, timeout
        self.detached = detached
        self.env = brew_env()
        self.env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        self.lock = threading.Lock()
        self.processes = set()
        self.cancelled = False

    def capture(self, *args):
        with _register_preview_child() as interrupted, self.lock:
            if self.cancelled:
                raise BrewError("Query cancelled")
            process = subprocess.Popen([self.brew, *args], stdout=subprocess.PIPE,
                                       stderr=subprocess.PIPE, text=True, env=self.env,
                                       start_new_session=self.detached)
            process._mactools_detached = self.detached
            self.processes.add(process)
        try:
            try:
                interrupted()
                output, errors = process.communicate(timeout=self.timeout)
            except subprocess.TimeoutExpired:
                self._cancel(process)
                process.communicate()
                raise BrewError(text("Homebrew 查询超时", "Homebrew query timed out"), 124)
            except BaseException:
                # Preview cancellation must reap its detached brew process too.
                self._cancel(process)
                process.communicate()
                raise
            if process.returncode:
                raise BrewError(clean(errors.strip()) or "Homebrew query failed", process.returncode)
            return output
        finally:
            with self.lock:
                self.processes.discard(process)

    def _cancel(self, process):
        # Either the worker timing out or fzf closing owns the stop, never both.
        with self.lock:
            if process not in self.processes:
                return
            self.processes.remove(process)
        self.stop(process)

    @staticmethod
    def stop(process):
        if not getattr(process, '_mactools_detached', True):
            # A preview query shares fzf's group so forced preview cancellation
            # kills it too. Never signal the caller's entire process group here.
            try:
                process.terminate()
                process.wait(timeout=0.3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
            except ProcessLookupError:
                pass
            return
        def signal_group(sig):
            # Darwin reports EPERM for groups containing only unreaped exited
            # processes. Reap our child first, but still signal the group: a
            # finished brew wrapper can leave live children holding its pipes.
            process.poll()
            try:
                os.killpg(process.pid, sig)
            except ProcessLookupError:
                pass
            except PermissionError as error:
                # poll() is nonblocking while communicate() owns waitpid.
                # Give that worker a bounded chance to reap a finished child.
                if process.poll() is None:
                    try:
                        process.wait(timeout=0.1)
                    except subprocess.TimeoutExpired:
                        raise error from None

        try:
            signal_group(signal.SIGTERM)
            process.wait(timeout=0.3)
        except (subprocess.TimeoutExpired, ProcessLookupError):
            pass
        # A wrapper may exit before children that still hold stdout/stderr.
        # Kill the remaining group before communicate() drains those pipes.
        signal_group(signal.SIGKILL)

    def close(self):
        with self.lock:
            self.cancelled = True
            processes = list(self.processes)
        error = None
        for process in processes:
            try:
                self._cancel(process)
            except OSError as exc:
                # Still release every other process before reporting failure.
                if error is None:
                    error = exc
        if error is not None:
            raise error


def versions(value):
    if isinstance(value, list):
        return ", ".join(clean(v.get("version", "-")) if isinstance(v, dict) else clean(v) for v in value) or "-"
    return clean(value) if value else "-"


def cask_installed_version(item):
    recorded = versions(item.get('installed'))
    if recorded == '-':
        return recorded
    # The build counter is not necessarily a user-facing application version.
    return versions(item.get('bundle_short_version') or item.get('installed'))


def numeric_version_compare(left, right):
    """Compare only unambiguous numeric versions; avoid guessing vendor formats."""
    if not all(isinstance(value, str) and re.fullmatch(r'\d+(?:\.\d+)*', value) for value in (left, right)):
        return None
    a, b = [int(part) for part in left.split('.')], [int(part) for part in right.split('.')]
    width = max(len(a), len(b))
    a += [0] * (width - len(a))
    b += [0] * (width - len(b))
    return (a > b) - (a < b)


def cask_already_current(item, target):
    # CFBundleVersion alone is often an internal build counter, not a release.
    actual = item.get('bundle_short_version')
    if versions(item.get('installed')) == '-' or not actual:
        return False
    parts = target.split(',')
    comparison = numeric_version_compare(actual, parts[0])
    if comparison is None or comparison < 0:
        return False
    if comparison > 0:
        return True
    if len(parts) == 1:
        return True
    if len(parts) == 2:
        build = numeric_version_compare(item.get('bundle_version'), parts[1])
        return build is not None and build >= 0
    return False


def inventory_items(data, key):
    if not isinstance(data, dict):
        raise ValueError("Invalid Homebrew JSON inventory")
    items = data.get(key, [])
    if not isinstance(items, list) or any(not isinstance(item, dict) for item in items):
        raise ValueError("Invalid Homebrew JSON inventory: " + key)
    return items


def valid_cache_time(stamp):
    # Compare before subtracting. A large JSON integer may not fit in a float.
    return type(stamp) in (int, float) and 0 <= stamp <= time.time()


def cached_catalog(path, brew):
    try:
        payload = json.loads(path.read_text())
        if not isinstance(payload, dict) or payload.get("brew") != brew:
            return None
        names, timestamp = payload["names"], payload["time"]
        if not isinstance(names, list) or not valid_cache_time(timestamp):
            return None
        return [package_name(name) for name in names], timestamp
    except (OSError, ValueError, TypeError, KeyError):
        return None


def json_inventory(queries, action, sources, app_owners=None, *, icons=False):
    arguments = ['outdated', '--json=v2'] if action == 'update' else ['info', '--json=v2', '--installed']
    if len(sources) == 1:
        arguments.append('--' + sources[0])
    raw = queries.capture(*arguments)
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("Invalid Homebrew JSON inventory")
    cask_details = {}
    if action == "update" and "cask" in sources and data.get("casks"):
        # Outdated JSON emits cask short tokens. Keep the installed tap identity
        # so an identically named cask in another tap cannot be upgraded instead.
        inventory = json.loads(queries.capture("info", "--json=v2", "--installed", "--cask"))
        for item in inventory_items(inventory, "casks"):
            token = item.get("token")
            if token:
                token = package_name(token)
                full = package_name(item.get("full_token") or token)
                if token in cask_details and cask_details[token].get("full_token") != item.get("full_token"):
                    raise ValueError(text("同名应用来自多个 Homebrew 源，无法确认更新对象：",
                                          "Ambiguous installed cask source: ") + token)
                cask_details[token] = item
                cask_details[full] = item
    result = []
    for source, key in (("formula", "formulae"), ("cask", "casks")):
        if source not in sources:
            continue
        for item in inventory_items(data, key):
            if source == "formula":
                name = item.get("full_name") or item.get("name")
            else:
                name = item.get("full_token") or item.get("token") or item.get("name")
                details = cask_details.get(package_name(name), item)
                name = details.get("full_token") or name
            current = versions(item.get("installed_versions") if action == "update" else item.get("installed"))
            target = clean(item.get("current_version") or "-") if action == "update" else "-"
            if source == 'cask':
                if action == 'update':
                    if cask_already_current(details, target):
                        continue
                    if versions(details.get('installed')) != '-':
                        current = cask_installed_version(details)
                else:
                    current = cask_installed_version(item)
            name = package_name(name)
            if source == 'cask' and app_owners is not None:
                identity = cask_identity(queries.brew, name)
                for path in cask_app_paths(item):
                    app_owners.setdefault(path, set()).add(identity)
            icon = cask_icon_path(details) if icons and source == 'cask' else ''
            targets = tuple(sorted(set(cask_app_targets(details)))) if source == 'cask' else ()
            result.append(Row(source, name, current, target, app_path=icon, app_targets=targets))
    return result


def load_catalog(queries, source, refresh=False, writable=True):
    """Return the names and whether they still need a live check."""
    path = cache_dir() / ("packages-" + source + ".json")
    payload = None if refresh else cached_catalog(path, queries.brew)
    cached = payload[0] if payload is not None else None
    if payload is not None and 0 <= time.time() - payload[1] < CACHE_SECONDS:
        return cached, True
    try:
        names = sorted(set(package_name(n) for n in queries.capture("formulae" if source == "formula" else "casks").splitlines() if n.strip()))
    except (BrewError, ValueError):
        if cached is not None:
            print(text("警告：目录刷新失败，使用已有缓存。", "Warning: catalog refresh failed; using cached names."), file=sys.stderr)
            return cached, True
        raise
    if writable:
        save_json(path, {"brew": queries.brew, "time": time.time(), "names": names})
    return names, False


def catalog(queries, source, refresh=False, writable=True):
    return load_catalog(queries, source, refresh, writable)[0]


def verify_install_names(queries, selected, writable):
    """Refresh only sources whose selected names came from the name cache."""
    sources = {row.source for row in selected if row.cached_name}
    live = {source: set(catalog(queries, source, refresh=True, writable=writable))
            for source in sorted(sources)}
    result = []
    for row in selected:
        if row.cached_name and row.name not in live[row.source]:
            print(text('跳过已下架的软件：', 'Skipping unavailable package: ') + row.name, file=sys.stderr)
        else:
            result.append(row)
    return result


def native_rows(opts):
    if not getattr(opts, 'include_apps', False):
        return []
    from mactools_apps import installed_apps
    aliases = app_alias_map()
    rows = []
    for app in installed_apps(opts.timeout):
        path = app_path_key(app.path)
        rows.append(Row('app', app.id, app.version or text('未知', 'Unknown'),
                        display_name=app.name, app_path=app.path,
                        search_alias=aliases.get(path, '')))
    return rows


def rows(queries, opts, native=None):
    if native is None:
        native = list(native_rows(opts))
    if not opts.sources:
        yield from native
        return
    app_owners = {}
    installed = json_inventory(queries, opts.action, opts.sources, app_owners)
    if opts.action == 'remove' and 'cask' in opts.sources:
        # Only a unique absolute artifact target is evidence of ownership.
        # Replace even stale aliases with the new mapping, including misses.
        aliases = {path: next(iter(owners))[1] for path, owners in app_owners.items()
                   if len(owners) == 1}
        native = [replace(row, search_alias=aliases.get(app_path_key(row.app_path), ''))
                  for row in native]
        owned = {row.search_alias for row in native if row.search_alias}
        installed = [row for row in installed if row.source != 'cask' or
                     cask_identity(queries.brew, row.name)[1] not in owned]
        if not (opts.list or opts.dry_run or queries.cancelled):
            save_app_alias_map(aliases)
    yield from native
    if opts.action != "install":
        yield from sorted(installed, key=lambda row: (row.source, row.name))
        return
    known = {(row.source, row.name): row for row in installed}
    # Installed rows arrive before potentially slow catalog enumeration.
    yield from sorted(installed, key=lambda row: (row.source, row.name))
    with ThreadPoolExecutor(max_workers=len(opts.sources)) as pool:
        readonly = opts.list or opts.dry_run
        futures = {pool.submit(load_catalog, queries, source, opts.refresh or readonly, not readonly): source
                   for source in opts.sources}
        for future in as_completed(futures):
            source = futures[future]
            names, cached = future.result()
            for name in names:
                if (source, name) not in known:
                    known[(source, name)] = Row(source, name, cached_name=cached)
                    yield known[(source, name)]


def matches(name, query, exact=False):
    name = name.casefold()
    for word in query.casefold().split():
        if exact:
            if word not in name:
                return False
        else:
            chars = iter(name)
            if not all(any(char == candidate for candidate in chars) for char in word):
                return False
    return True


def selector_cache_path(action, sources=None):
    suffix = '' if sources is None or sources == ['formula', 'cask'] else '-' + ('-'.join(sources) or 'apps')
    return cache_dir() / ('selector-' + action + suffix + '.json')


def cached_selector(queries, opts):
    paths = dict.fromkeys([selector_cache_path(opts.action, opts.sources), selector_cache_path(opts.action)])
    for path in paths:
        try:
            payload = json.loads(path.read_text())
            stamp, sources = payload['time'], payload['sources']
            if (payload.get('brew') != queries.brew
                    or sources not in ([], ['formula'], ['cask'], ['formula', 'cask'])
                    or not set(opts.sources).issubset(sources)
                    or not valid_cache_time(stamp)
                    or not 0 <= time.time() - stamp < SELECTOR_CACHE_SECONDS):
                continue
            result = []
            if getattr(opts, 'include_apps', False):
                for entry in payload.get('apps', []):
                    if not isinstance(entry, dict) or not isinstance(entry.get('display_name'), str):
                        raise ValueError('Invalid cached application')
                    row = Row.parse(entry['row'])
                    if row.source != 'app' or row.line() != entry['row']:
                        raise ValueError('Invalid cached application')
                    alias = entry.get('alias', '')
                    if not isinstance(alias, str) or (alias and not NAME.fullmatch(alias)):
                        raise ValueError('Invalid cached application alias')
                    result.append(Row(row.source, row.name, row.current, row.target,
                                      display_name=clean(entry['display_name']),
                                      search_alias=alias))
            for line in payload['rows']:
                row = Row.parse(line)
                if row.source not in sources or row.line() != line:
                    raise ValueError('Invalid cached row')
                if opts.action != 'install' and row.current == '-':
                    raise ValueError('Invalid cached installation state')
                if row.source in opts.sources:
                    result.append(row)
            # Legacy snapshots contain no artifact paths. Keep every row
            # until the live inventory proves a unique cask owner.
            return result
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            continue
    return None


def save_selector_payload(path, payload):
    """Write selector snapshots compactly; these files are read on every start."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    atomic_write(path, json.dumps(payload, ensure_ascii=False,
                                  separators=(',', ':')).encode())


def app_selector_entry(row):
    entry = {'row': row.line(), 'display_name': row.display_name}
    if row.search_alias:
        entry['alias'] = row.search_alias
    return entry


def save_selector(queries, opts, result):
    if opts.list or opts.dry_run or queries.cancelled:
        return
    try:
        apps = [app_selector_entry(row) for row in result if row.source == 'app']
        save_selector_payload(selector_cache_path(opts.action, opts.sources), {
            'brew': queries.brew, 'sources': opts.sources, 'time': time.time(),
            'rows': [row.line() for row in result if row.source != 'app'],
            'apps': apps,
        })
    except OSError:
        # A cache is optional; read-only Homebrew operations still work without it.
        pass


def invalidate_selector_cache():
    """Drop cached selector rows that cannot be patched safely."""
    for path in cache_dir().glob('selector-*.json'):
        try:
            path.unlink()
        except OSError:
            pass


SELECTOR_NAME = re.compile(r'^selector-(install|remove|update)(?:-[a-z-]+)?\.json$')


def selector_cache_action(path):
    match = SELECTOR_NAME.fullmatch(path.name)
    return match.group(1) if match else None


def installed_selection_versions(queries, selected):
    """Return only unambiguous versions, in one local lookup per source."""
    wanted = {}
    for row in selected:
        if row.source in ('formula', 'cask'):
            wanted.setdefault(row.source, []).append(row.name)
    result = {}
    for source, flag in (('formula', '--formula'), ('cask', '--cask')):
        names = wanted.get(source)
        if not names:
            continue
        try:
            output = queries.capture('list', '--versions', flag, *names)
        except (BrewError, OSError, ValueError):
            continue
        parsed = {}
        aliases = Counter(name.rsplit('/', 1)[-1] for name in names)
        returned = Counter()
        for line in output.splitlines():
            parts = line.split()
            if len(parts) < 2:
                continue
            token = parts[0]
            returned[token.rsplit('/', 1)[-1]] += 1
            parsed[token] = clean(parts[-1]) if token not in parsed else None
        for name in names:
            short = name.rsplit('/', 1)[-1]
            version = parsed.get(name)
            # Some brew versions omit the tap. Never share a bare token
            # between two different tap-qualified requests or responses.
            if aliases[short] == returned[short] == 1:
                version = version or parsed.get(short)
            elif name == short:
                version = None
            if version and version != '-':
                result[(source, name)] = version
    return result


def patch_selector_cache(queries, action, selected, removed_casks=(), *, verified_versions=None):
    """Patch selector snapshots in place after a confirmed mutation.

    Rebuilding a selector is dominated by Homebrew inventory and catalog
    queries, so the next maci/macr run should keep reading its snapshot. Only
    rows touched by this mutation change; unrelated rows and the original
    snapshot time stay intact. A cache that cannot be patched is dropped so the
    next run falls back to a live read instead of showing stale state.
    """
    paths = [path for path in cache_dir().glob('selector-*.json')
             if selector_cache_action(path)]
    if not paths:
        return

    now = time.time()
    brew_keys = {}
    cask_keys = {}
    app_keys = set()
    for row in selected:
        if row.source == 'app':
            app_keys.add(row.name)
        elif row.source == 'cask':
            cask_keys[cask_identity(queries.brew, row.name)] = row
        else:
            brew_keys[(row.source, row.name)] = row
    removed_cask_ids = {cask_identity(brew, token) for brew, token in removed_casks}
    versions = verified_versions

    def actual_versions():
        nonlocal versions
        if versions is None:
            # One batched local lookup per source, shared by all snapshots.
            versions = installed_selection_versions(queries, selected)
        return versions

    for path in paths:
        cache_action = selector_cache_action(path)
        try:
            payload = json.loads(path.read_text())
            if not isinstance(payload, dict):
                raise ValueError('Invalid selector cache')
            snapshot_brew = payload.get('brew')
            same_brew = snapshot_brew == queries.brew
            # Native removal may use --apps (no current brew) or an app owned
            # by a different prefix. Match its cask against each snapshot owner.
            if not same_brew and not (action == 'remove' and app_keys):
                continue
            if not isinstance(snapshot_brew, str):
                raise ValueError('Invalid selector cache Homebrew')
            stamp = payload.get('time')
            if (not valid_cache_time(stamp)
                    or not 0 <= now - stamp < SELECTOR_CACHE_SECONDS):
                # An expired snapshot is rebuilt live on the next start anyway.
                continue
            rows, apps, sources = payload.get('rows'), payload.get('apps', []), payload.get('sources')
            if (not isinstance(rows, list) or not isinstance(apps, list)
                    or not isinstance(sources, list)):
                raise ValueError('Invalid selector cache')
            changed = False
            updated_rows = []
            present = set()
            for line in rows:
                row = Row.parse(line)
                if row.line() != line:
                    raise ValueError('Invalid selector cache row')
                if row.source == 'cask':
                    found = cask_keys.get(cask_identity(snapshot_brew, row.name))
                else:
                    found = brew_keys.get((row.source, row.name)) if same_brew else None
                removed = action == 'remove' and found is not None
                if (row.source == 'cask'
                        and cask_identity(snapshot_brew, row.name) in removed_cask_ids):
                    removed = True
                if removed:
                    changed = True
                    if cache_action == 'install':
                        # Installed again after removal: keep the row, clear state.
                        row = Row(row.source, row.name, '-', row.target)
                        updated_rows.append(row.line())
                        present.add((row.source, row.name))
                    # Remove/update selectors must not keep the package at all.
                    continue
                if found is not None:
                    version = actual_versions()[(found.source, found.name)]
                    target = row.target
                    if cache_action == 'update':
                        if action == 'update':
                            target = found.target
                        comparison = 0 if version == target else numeric_version_compare(version, target)
                        if comparison is None:
                            raise ValueError('Cannot verify outdated status for this version format')
                        if comparison >= 0:
                            changed = True
                            continue
                    row = Row(row.source, row.name, version, target)
                    changed = changed or row.line() != line
                updated_rows.append(row.line())
                present.add((row.source, row.name))
            if action == 'install' and cache_action == 'remove':
                # The remove selector must also know about packages installed now.
                for item in selected:
                    key = (item.source, item.name)
                    if key in present or key[0] not in sources:
                        continue
                    version = actual_versions()[key]
                    updated_rows.append(Row(key[0], key[1], version, '-').line())
                    present.add(key)
                    changed = True
            updated_apps = []
            for entry in apps:
                if (not isinstance(entry, dict) or not isinstance(entry.get('row'), str)
                        or not isinstance(entry.get('display_name'), str)):
                    raise ValueError('Invalid selector cache application')
                row = Row.parse(entry['row'])
                if row.source != 'app' or row.line() != entry['row']:
                    raise ValueError('Invalid selector cache application')
                if action == 'remove' and row.name in app_keys:
                    changed = True
                    continue
                updated_apps.append(entry)
            if not changed:
                continue
            payload['rows'] = updated_rows
            if 'apps' in payload:
                payload['apps'] = updated_apps
            save_selector_payload(path, payload)
        except (OSError, ValueError, TypeError, KeyError, AttributeError, BrewError):
            try:
                path.unlink()
            except OSError:
                pass


def wait_snapshot(path, timeout):
    """fzf reload helper: wait for our parent's atomic snapshot, never run brew."""
    path = Path(path)
    deadline = time.monotonic() + timeout
    while path.parent.is_dir() and time.monotonic() < deadline:
        try:
            with path.open() as stream:
                shutil.copyfileobj(stream, sys.stdout)
            return 0
        except FileNotFoundError:
            time.sleep(0.02)
    return 1


def fzf_identity_options(fzf, env):
    # New fzf versions can preserve selections when refreshed version text changes.
    try:
        result = subprocess.run([fzf, '--help'], stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                text=True, timeout=1, env=env)
        return ['--id-nth=1,2'] if result.returncode == 0 and '--id-nth' in result.stdout else []
    except (OSError, subprocess.TimeoutExpired):
        return []


def selector_env():
    env = dict(os.environ)
    env.pop('FZF_DEFAULT_OPTS', None)
    env.pop('FZF_DEFAULT_OPTS_FILE', None)
    env['SHELL'] = '/bin/sh'
    return env


def select(queries, opts):
    fzf = shutil.which('fzf')
    if not fzf:
        raise ValueError(text('未找到 fzf，请先运行 brew install fzf', 'fzf not found. Run brew install fzf first'))
    query, exact = ' '.join(opts.query), opts.exact
    while True:
        widths = selector_widths(opts.action, preview_percent=30, preview_threshold=30)
        name_width, version_width = widths
        preview = shlex.join([sys.executable, str(Path(__file__).resolve()), '--preview', queries.brew, str(opts.timeout)]) + ' {1} {2}'
        headings = cell(text('类型', 'Type'), 8) + ' ' + cell(text('名称', 'Name'), name_width) + ' '
        headings += cell(text('已安装版本', 'Installed version'), version_width) + '  '
        if opts.action == 'update':
            headings += ' ' + cell(text('可更新至', 'Available version'), version_width)
        header = text('Tab 多选  Enter 确认  Ctrl+R 刷新  Ctrl+E 匹配  Ctrl+/ 详情  Esc 退出', 'Tab select  Enter confirm  Ctrl+R refresh  Ctrl+E match  Ctrl+/ details  Esc exit') + '\n\n' + headings.rstrip()
        search = '--nth=2,4' if getattr(opts, 'include_apps', False) else '--nth=2'
        argv = [fzf, '--ansi', '--multi', '--delimiter=\t', search, '--with-nth=5..', '--tabstop=1',
                '--print-query', '--expect=ctrl-e,ctrl-r', '--query=' + query,
                '--height=95%', '--layout=reverse', '--border', '--tiebreak=index', '--info=hidden',
                '--preview=' + preview, '--preview-window=right:30%:wrap:<30(down:35%:wrap)',
                '--prompt=' + text('搜索 › ', 'Search › '),
                '--bind=tab:toggle+down,shift-tab:toggle+up,ctrl-a:select-all,alt-j:last,alt-k:first,ctrl-/:toggle-preview',
                '--header=' + header]
        if exact:
            argv.append('--exact')
        if getattr(opts, 'include_apps', False):
            # Preserve the app group before casks/formulae, including searches.
            argv.append('--no-sort')
        env = selector_env()
        cached = cached_selector(queries, opts)
        # On a cold start stream native apps as a provisional snapshot, then
        # reload them with aliases after the slower Homebrew query finishes.
        cold_apps = cached is None and getattr(opts, 'include_apps', False) and 'cask' in opts.sources
        reload_rows = cached is not None or cold_apps
        temporary = tempfile.TemporaryDirectory(prefix='ma-selector-')
        ready = Path(temporary.name) / 'rows'
        if reload_rows:
            reload = shlex.join([sys.executable, str(Path(__file__).resolve()), '--wait-snapshot', str(ready), str(opts.timeout * 3 + 5)])
            argv += ['--bind=load:unbind(load)+reload-sync:' + reload, *fzf_identity_options(fzf, env)]
        process = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env)
        errors, emitted, allowed = [], {}, set()
        completed = threading.Event()

        def render(row):
            line = row.selector_line(opts.action, widths)
            allowed.add(without_color(line))
            return line

        def produce():
            initial = cached
            try:
                fresh_lines = []
                native = list(native_rows(opts)) if cold_apps else None
                if native:
                    initial = native
                if initial is not None:
                    for index, row in enumerate(initial):
                        process.stdin.write(render(row) + '\n')
                        if index % 128 == 0:
                            process.stdin.flush()
                    process.stdin.close()
                fresh = []
                for index, row in enumerate(rows(queries, opts, native)):
                    fresh.append(row)
                    line = render(row)
                    if reload_rows:
                        fresh_lines.append(line + '\n')
                    emitted[(row.source, row.name)] = row
                    if initial is None:
                        process.stdin.write(line + '\n')
                        if index % 128 == 0:
                            process.stdin.flush()
                if not queries.cancelled:
                    if reload_rows:
                        atomic_write(ready, ''.join(fresh_lines).encode())
                    save_selector(queries, opts, fresh)
                    completed.set()
            except BrokenPipeError:
                pass
            except Exception as error:
                if not queries.cancelled:
                    errors.append(error)
                    print(str(error), file=sys.stderr)
                    if reload_rows:
                        atomic_write(ready, ''.join(row.selector_line(opts.action, widths) + '\n' for row in initial or ()).encode())
            finally:
                try:
                    if not process.stdin.closed:
                        process.stdin.close()
                except BrokenPipeError:
                    pass

        worker = threading.Thread(target=produce, daemon=True)
        worker.start()
        try:
            output = process.stdout.read()
            process.stdout.close()
            status = process.wait()
            fields = output.splitlines()
            accepted = status == 0 and len(fields) > 2 and fields[1] == ''
            if reload_rows and accepted and not completed.is_set():
                print(text('正在核对所选软件的最新状态…', 'Checking the selected packages against current state…'), file=sys.stderr)
                # Reuse the refresh already in flight instead of cancelling and
                # launching the same expensive inventory queries a second time.
                worker.join(timeout=opts.timeout * 3 + 5)
        finally:
            queries.close()
            worker.join(timeout=opts.timeout + 1)
            if process.poll() is None:
                process.terminate()
                process.wait()
            temporary.cleanup()
        if status in (1, 130):
            if errors and status != 130:
                raise errors[0]
            return []
        if status:
            raise BrewError('fzf failed', status)
        fields = output.splitlines()
        query = fields[0] if fields else ''
        key = fields[1] if len(fields) > 1 else ''
        if key in ('ctrl-e', 'ctrl-r'):
            if key == 'ctrl-e':
                exact = not exact
            else:
                opts.refresh = True
            queries = Queries(queries.brew, opts.timeout)
            continue
        if errors:
            raise errors[0]
        selected = []
        for line in fields[2:]:
            row = Row.parse(line)
            if without_color(line) not in allowed:
                raise ValueError('Unknown package selection')
            actual = emitted.get((row.source, row.name), row)
            if actual not in selected:
                selected.append(actual)
        if reload_rows and selected:
            if not completed.is_set():
                # Enter may beat the refresh. Cache never authorizes a mutation.
                fresh_queries = Queries(queries.brew, opts.timeout)
                try:
                    fresh = list(rows(fresh_queries, opts))
                    emitted = {(row.source, row.name): row for row in fresh}
                    save_selector(fresh_queries, opts, fresh)
                finally:
                    fresh_queries.close()
            verified = []
            for row in selected:
                actual = emitted.get((row.source, row.name))
                if actual is not None:
                    verified.append(actual)
                else:
                    print(text('跳过状态已变化的软件：', 'Skip package whose state changed: ') + row.name)
            return verified
        return selected


def select_explicit(queries, opts):
    """Compatibility with v0.1.18–20 clients that send exact SOURCE:NAME pairs."""
    requested = {}
    for value in opts.pick:
        source, sep, name = value.partition(':')
        if not sep or source not in ('formula', 'cask', 'app') or not name:
            raise ValueError('Invalid --pick selection; expected SOURCE:NAME')
        requested[(source, name)] = None
    opts.refresh = True
    available = rows(queries, opts)
    if opts.select_all:
        return list(available)
    for row in available:
        key = row.source, row.name
        if key not in requested:
            continue
        if requested[key] is not None:
            raise ValueError(text('软件来源不明确，请重新选择。', 'Ambiguous package identity.'))
        requested[key] = row
    if not requested or None in requested.values():
        raise ValueError(text('所选软件已变化，请重新搜索。', 'Selection changed. Search again.'))
    return list(requested.values())


def plan(brew, action, selected):
    operation = {"install": "install", "remove": "uninstall", "update": "upgrade"}[action]
    return [[brew, operation, "--" + source, *sorted({row.name for row in selected if row.source == source})]
            for source in ("formula", "cask") if any(row.source == source for row in selected)]


def parser():
    result = argparse.ArgumentParser(prog="ma", description=text("软件多选安装、卸载、更新", "Select packages and applications to install, remove or update"))
    result.add_argument("action", choices=("install", "remove", "update"))
    result.add_argument("--formula", "--brew", action="store_true", help=text("选择 formula，可与 --cask 组合", "Select formulae; combine with --cask"))
    result.add_argument("--cask", action="store_true", help=text("选择 cask", "Select casks"))
    result.add_argument("--apps", action="store_true", help=text("仅 remove：只列本机应用及其残留，可与 --cask 组合", "remove only: native applications; combine with --cask if needed"))
    data = result.add_mutually_exclusive_group()
    data.add_argument("--app-data", "--with-data", action="store_true", help=text("仅 remove：额外勾选按名称匹配的个人数据，浏览器资料等仍需手选", "remove only: also select name-matched personal data, except profiles and other sensitive paths"))
    data.add_argument("--keep-data", action="store_true", help=text("仅 remove：保留个人数据，包括应用专属的设置和容器", "remove only: keep personal data including app-specific settings and containers"))
    leftovers = result.add_mutually_exclusive_group()
    leftovers.add_argument("--clean-leftovers", action="store_true", help=text("仅 remove：清理残留，交互时默认勾选应用标识匹配的数据，自动执行需另加 --with-data 才清理个人数据", "remove only: clean leftovers. Interactive review selects app-owned data. Unattended personal data cleanup requires --with-data"))
    leftovers.add_argument("--keep-leftovers", action="store_true", help=text("仅 remove：只卸载应用，保留预览中的残留", "remove only: uninstall apps and keep previewed leftovers"))
    result.add_argument("--exact", "-e", action="store_true", help=text("按名称精确匹配（子串）", "Exact name matching (substring)"))
    result.add_argument("--refresh", "-r", action="store_true", help=text("重新查询目录；不会运行 brew update", "Reload names; does not run brew update"))
    result.add_argument("--refresh-index", action="store_true", help=text("仅 update：明确执行 brew update", "update only: explicitly run brew update"))
    # Previous desktop releases use these flags across CLI upgrades.
    result.add_argument("--list-json", action="store_true", help=argparse.SUPPRESS)
    result.add_argument("--pick", action="append", default=[], metavar="SOURCE:NAME", help=argparse.SUPPRESS)
    result.add_argument("--all", dest="select_all", action="store_true", help=argparse.SUPPRESS)
    result.add_argument("--list", action="store_true", help=text("仅列出；不写入工具缓存", "List only; do not write tool cache"))
    result.add_argument("--dry-run", action="store_true", help=text("选择后只打印计划，不修改软件或工具缓存", "Select and print plan without changing packages or tool cache"))
    result.add_argument("--yes", "-y", action="store_true", help=text("只跳过 mactools 确认", "Skip only mactools confirmation"))
    result.add_argument("--timeout", type=float, default=15, metavar="SECONDS", help=text("每个只读查询的超时（默认 15 秒）", "Timeout per read-only query (default: 15 seconds)"))
    result.add_argument("--scan-timeout", type=float, default=120, metavar="SECONDS", help=text("仅 remove：每个应用残留扫描的超时（默认 120 秒）", "remove only: leftover scan timeout per app (default: 120 seconds)"))
    result.add_argument("query", nargs="*", help=text("软件名称查询", "Package name query"))
    return result


def validate_leftovers(opts):
    if opts.app_data and opts.keep_leftovers:
        raise ValueError(text('--app-data 与 --keep-leftovers 不能同时使用',
                              '--app-data cannot be combined with --keep-leftovers'))
    if opts.app_data and opts.yes and not (opts.clean_leftovers or opts.dry_run or opts.list):
        raise ValueError(text('--app-data 与 --yes 一起执行时需要显式指定 --clean-leftovers。',
                              '--app-data with --yes requires explicit --clean-leftovers.'))


def main(argv):
    opts = parser().parse_intermixed_args(argv)
    if not math.isfinite(opts.timeout) or opts.timeout <= 0:
        raise ValueError("--timeout must be a positive finite number")
    if not math.isfinite(opts.scan_timeout) or opts.scan_timeout <= 0:
        raise ValueError("--scan-timeout must be a positive finite number")
    if opts.scan_timeout != 120 and opts.action != 'remove':
        raise ValueError(text('--scan-timeout 仅用于 remove', '--scan-timeout requires remove'))
    if opts.pick and opts.select_all:
        raise ValueError('--pick and --all are mutually exclusive')
    if opts.select_all and opts.action != 'update':
        raise ValueError('--all is only available for update')
    explicit = opts.pick or opts.select_all
    if explicit and (opts.refresh_index or opts.list):
        raise ValueError('--pick/--all cannot be combined with --refresh-index or --list')
    if opts.list_json:
        if opts.list or opts.dry_run or opts.refresh_index or opts.yes or explicit:
            raise ValueError('--list-json cannot be combined with other output or execution flags')
        opts.list = True  # All read-only catalog, cache and application protections apply.
    if opts.refresh_index and (opts.action != "update" or opts.list or opts.dry_run):
        raise ValueError(text("--refresh-index 仅用于 update，不能与 --list 或 --dry-run 组合", "--refresh-index requires update and cannot be combined with --list or --dry-run"))
    if (opts.apps or opts.app_data or opts.keep_data) and opts.action != 'remove':
        raise ValueError(text('--apps 和个人数据选项仅用于 remove', '--apps and personal data options require remove'))
    if (opts.clean_leftovers or opts.keep_leftovers) and opts.action != 'remove':
        raise ValueError(text('--clean-leftovers 和 --keep-leftovers 仅用于 remove',
                              '--clean-leftovers and --keep-leftovers require remove'))
    validate_leftovers(opts)
    explicit_sources = [source for source, enabled in (("formula", opts.formula), ("cask", opts.cask)) if enabled]
    opts.include_apps = opts.action == 'remove' and (opts.apps or not explicit_sources)
    if (opts.app_data or opts.keep_data) and not opts.include_apps:
        raise ValueError(text('个人数据选项需要选择应用卸载', 'Personal data options require application removal'))
    opts.sources = explicit_sources or ([] if opts.apps else ['formula', 'cask'])
    brew = ''
    if opts.sources:
        try:
            brew = brew_path()
        except ValueError:
            if not opts.include_apps or explicit_sources:
                raise
            opts.sources = []
            print(text('未找到 Homebrew，仅列出本机应用。', 'Homebrew unavailable; showing native applications only.'), file=sys.stderr)
    queries = Queries(brew, opts.timeout)
    try:
        if opts.refresh_index:
            command([brew, "update"])
            if not confirm(text("刷新 Homebrew 索引？", "Refresh Homebrew indexes?"), opts.yes):
                return 0
            code = subprocess.run([brew, "update"], env=queries.env).returncode
            if code:
                return code
            invalidate_selector_cache()
        if opts.list:
            query = " ".join(opts.query)
            found = (row for row in rows(queries, opts)
                     if matches(row.display_name or row.name, query, opts.exact) or
                     (row.search_alias and matches(row.search_alias, query, opts.exact)))
            if opts.list_json:
                print(json.dumps([dict(source=row.source, name=row.name, displayName=row.display_name or row.name,
                                       current=row.current, target=row.target, appPath=row.app_path or None)
                                  for row in found], ensure_ascii=False, separators=(',', ':')))
            else:
                for row in found:
                    print('\t'.join((row.source, row.display_name, row.current, row.name))
                          if row.source == 'app' else row.line())
            return 0
        if explicit:
            selected = select_explicit(queries, opts)
            queries.close()
        else:
            selected = select(queries, opts)  # Closes its streaming queries on exit.
        if not selected:
            return 0
        # Store checks and post-mutation reads need an independent lifetime.
        queries = Queries(brew, opts.timeout)
        return execute_selection(brew, queries, opts, selected)
    except BrewError as error:
        print(str(error), file=sys.stderr)
        return error.code
    finally:
        queries.close()


def cask_identity(brew, token):
    # Official qualified/unqualified tokens denote the same cask. A third-party
    # tap or a different Homebrew executable must never be merged by basename.
    prefix = 'homebrew/cask/'
    return (os.path.realpath(brew), token[len(prefix):] if token.startswith(prefix) else token)


def leftover_label(item):
    if not item.personal:
        return text('日志', 'Logs') if '/Library/Logs/' in item.path else text('缓存', 'Cache')
    for folder, label in [('Group Containers', text('共享数据', 'Shared')),
                          ('Preferences', text('偏好设置', 'Settings')),
                          ('Containers', text('应用容器', 'Container'))]:
        if '/Library/' + folder + '/' in item.path:
            return label
    return text('个人数据', 'Personal')


def leftover_bindings(initial, automatic, total):
    # Presets apply to the whole list, even if a search hides selected rows.
    def preset(start, count):
        return 'clear-query+wait+clear-multi+pos(%d)+' % (start + 1) + 'select+down+' * count + 'first'

    # Pass only numeric metadata to awk. {+f1} uses the cursor when nothing
    # is checked, so the explicit selection count takes precedence.
    summary = text('已选 %d/%d 项 · 残留约', 'Selected %d/%d · Estimated leftovers')
    stats = ("""awk -F: -v n="$FZF_SELECT_COUNT" '"""
             '{if(n) bytes+=$2} END {split("B KiB MiB GiB TiB", u, " "); i=1; '
             'while(bytes>=1024 && i<5) {bytes/=1024; i++} '
             f'printf "{summary} %.1f %s", n, {total}, bytes, u[i]}}\' {{+f1}}')
    bindings = [
        '--border-label= ' + summary % (0, total) + ' 0.0 B ',
        '--bind=multi:transform-border-label:' + stats,
        '--bind=tab:toggle+down,shift-tab:toggle+up,ctrl-a:select-all,ctrl-d:clear-multi',
        '--bind=ctrl-r:' + preset(0, initial),
        '--bind=ctrl-l:' + preset(0, automatic),
        '--bind=ctrl-p:' + preset(automatic, total - automatic),
        # fzf implicitly accepts the cursor row if nothing is checked.
        '--bind=enter:transform:echo "print($FZF_SELECT_COUNT)+accept"',
    ]
    if initial:
        bindings.append('--bind=load:' + 'select+down+' * initial + 'first')
    return bindings


def select_leftovers(items):
    from mactools_cleanup import format_size
    fzf = shutil.which('fzf')
    if not fzf:
        raise ValueError(text('未找到 fzf，请先运行 brew install fzf', 'fzf not found. Run brew install fzf first'))
    rows = {}
    initial = automatic = 0
    home = str(Path.home().resolve()) + '/'
    for i, item in enumerate(sorted(items, key=lambda item: (item.personal, not item.selected))):
        initial += int(item.selected)
        automatic += int(not item.personal)
        path = '~/' + item.path[len(home):] if item.path.startswith(home) else item.path
        label = cell(leftover_label(item), 10)
        size = cell(format_size(item.size), 10, right=True)
        row = f'{i}:{item.size}\t{label}  {cell(clean(item.app), 16)}  {size}  {clean(path)}'
        rows[row] = item.path
    header = text('Tab 切换  Ctrl+A 全选匹配项  Ctrl+D 全部清空  Enter 继续  Esc 取消卸载',
                  'Tab toggle  Ctrl+A select matches  Ctrl+D clear all  Enter continue  Esc cancel')
    header += '\n' + text('Ctrl+L 仅缓存和日志  Ctrl+P 仅选个人数据（含共享）  Ctrl+R 恢复默认',
                          'Ctrl+L caches and logs only  Ctrl+P personal only (incl. shared)  Ctrl+R defaults')
    header += '\n' + text('仅清理勾选项，全部取消则只卸载应用。移到废纸篓不会立即释放空间。', 'Clear all to keep leftovers. Moving to Trash does not immediately free space.')
    argv = [fzf, '--multi', '--sync', '--wrap', '--no-sort', '--delimiter=\t', '--with-nth=2..',
            '--height=95%', '--layout=reverse', '--border', '--header=' + header,
            '--prompt=' + text('搜索残留 › ', 'Search leftovers › '),
            *leftover_bindings(initial, automatic, len(rows))]
    result = subprocess.run(argv, input='\n'.join(rows) + '\n', text=True,
                            stdout=subprocess.PIPE, env=selector_env())
    if result.returncode in (1, 130):
        return None
    count, *lines = result.stdout.rstrip('\n').split('\n')
    if result.returncode or any(line not in rows for line in lines):
        raise ValueError(text('残留选择失败，已取消卸载。', 'Leftover selection failed. Removal cancelled.'))
    if count == '0':
        return []
    if count != str(len(lines)) or not lines or len(set(lines)) != len(lines):
        raise ValueError('Invalid leftover selection.')
    return [rows[line] for line in lines]


def review_leftovers(app_plan, opts):
    """Return the cleanup choice, or None for a preview or cancelled prompt."""
    if opts.keep_leftovers:
        return False
    if opts.yes:
        return opts.clean_leftovers
    if opts.dry_run:
        return True if opts.clean_leftovers else None
    if not app_plan.leftovers:
        return False
    if not (os.isatty(0) and os.isatty(1)):
        return opts.clean_leftovers
    selected = select_leftovers(app_plan.leftovers.values())
    if selected is None:
        return None
    app_plan.choose_leftovers(selected)
    return bool(selected)


def execute_selection(brew, queries, opts, selected):
    validate_leftovers(opts)
    if opts.action == 'install':
        selected = verify_install_names(queries, selected, writable=not opts.dry_run)
    native = [row for row in selected if row.source == 'app']
    app_plan = None
    skipped = {}
    mutated = False
    patched = False
    try:
        if native:
            from mactools_apps import AppUninstallPlan, resolve_apps
            apps = resolve_apps([row.name for row in native], opts.timeout)
            menu = not opts.yes and os.isatty(0) and os.isatty(1)
            if opts.app_data and not menu and not opts.dry_run and not (opts.yes and opts.clean_leftovers):
                raise ValueError(text('无人值守清理个人数据需要 --with-data --yes --clean-leftovers。',
                                      'Unattended personal data removal requires --with-data --yes --clean-leftovers.'))
            with_data = True if opts.app_data else None
            if opts.keep_data or opts.keep_leftovers or (not menu and not opts.app_data):
                with_data = False
            app_plan = AppUninstallPlan(apps, opts.timeout, with_data=with_data,
                                       scan_timeout=opts.scan_timeout)
            app_plan.preview(prepare_menu=menu and not (opts.dry_run or opts.keep_leftovers))
        # Mole's app uninstaller removes the cask registration itself. If both
        # views of one app were selected, run that uninstall just once.
        handled = {cask_identity(owner, token) for owner, token in app_plan.cask_identities} if app_plan else set()
        remaining = [row for row in selected if row.source != 'app' and not
                     (row.source == 'cask' and cask_identity(brew, row.name) in handled)]
        if opts.action == 'install':
            # A store build and its cask are separate bundles with separate
            # identifiers; installing both leaves two copies of one app.
            skipped = store_duplicate_casks(queries, [row for row in remaining
                                                      if row.source == 'cask'], opts.timeout)
            if skipped:
                remaining = [row for row in remaining if row.source != 'cask' or row.name not in skipped]
                for name, store_name in sorted(skipped.items()):
                    print(text(f'跳过 {name}：{store_name} 已通过 App Store 安装，不重复安装。',
                               f'Skipping {name}: {store_name} is already installed from '
                               f'the App Store, so it will not be installed twice.'),
                          file=sys.stderr)
        shown = [row for row in selected if row.source != 'cask' or row.name not in skipped]
        commands = plan(brew, opts.action, remaining)
        if not commands and app_plan is None:
            return 0
        clean_leftovers = review_leftovers(app_plan, opts) if app_plan else False
        if clean_leftovers is None and not opts.dry_run:
            return 0
        print(text('执行计划：', 'Plan:'))
        for row in shown:
            print('\t'.join((row.source, row.display_name or row.name, row.current, row.target)))
            if opts.action == 'remove' and len(row.app_targets) > 1:
                print(text('  整个套件将被卸载：', '  Entire suite will be removed: ') +
                      ', '.join(clean(path) for path in row.app_targets))
        if app_plan:
            if clean_leftovers is None:
                print(text('残留：执行前选择清理或保留', 'Leftovers: choose clean or keep before execution'))
            elif clean_leftovers:
                print(text('残留：清理', 'Leftovers: clean'))
            elif opts.yes and not opts.keep_leftovers:
                print(text('残留：保留（使用 --clean-leftovers 可清理）',
                           'Leftovers: keep (use --clean-leftovers to clean them)'))
            else:
                print(text('残留：保留', 'Leftovers: keep'))
        for argv in commands:
            command(argv)
        if app_plan:
            prompt = (text('卸载所选应用并清理预览中的残留（含勾选的个人数据），执行以上计划？',
                           'Uninstall selected apps and clean previewed leftovers, including selected personal data?')
                      if clean_leftovers else
                      text('卸载所选应用并保留预览中的残留，执行以上计划？',
                           'Uninstall selected apps while keeping previewed leftovers, and execute this plan?'))
        else:
            prompt = text('执行上述计划？', 'Execute this plan?')
        if opts.dry_run or not confirm(prompt, opts.yes, allow_pipe=app_plan is None):
            return 0
        mutated = True
        if app_plan:
            code = app_plan.apply(max(600, opts.timeout), clean_leftovers=bool(clean_leftovers))
            if code:
                return code
        for argv in commands:
            code = subprocess.run(argv, env=queries.env).returncode
            if code:
                return code
        try:
            removed_casks = (getattr(app_plan, 'cask_identities', ())
                             if app_plan else ())
            patch_selector_cache(queries, opts.action, shown, removed_casks)
            patched = True
        except (BrewError, OSError, ValueError, TypeError, KeyError):
            pass
        return 0
    finally:
        # A partial or unpatched mutation must never leave a stale snapshot.
        if mutated and not patched:
            invalidate_selector_cache()
        if app_plan:
            app_plan.close()


def preview(argv):
    brew, timeout, source, name = argv
    if source == 'app':
        from mactools_apps import preview_detail
        return preview_detail(name, float(timeout))
    if source not in ("formula", "cask"):
        raise ValueError("Invalid source")
    queries = Queries(brew, float(timeout), detached='FZF_PREVIEW_COLUMNS' not in os.environ)
    try:
        data = json.loads(queries.capture("info", "--json=v2", "--" + source, package_name(name)))
        items = inventory_items(data, "formulae" if source == "formula" else "casks")
        if not items:
            raise ValueError(text("未找到软件详情", "Package details unavailable"))
        item = items[0]
        kind = text("命令行工具", "Command-line tool") if source == "formula" else text("桌面应用", "Desktop app")
        print(clean(name) + " · " + kind + "\n")
        installed = cask_installed_version(item) if source == "cask" else versions(item.get("installed"))
        latest = (item.get("versions") or {}).get("stable") if source == "formula" else item.get("version")
        print(text("已安装：", "Installed: ") + (installed if installed != "-" else text("未安装", "Not installed")))
        if source == 'cask' and versions(item.get('installed')) != '-':
            print(text('Homebrew 安装记录：', 'Homebrew installation record: ') + versions(item.get('installed')))
        if latest:
            label = text('Homebrew 可用版本：', 'Homebrew available version: ') if source == 'cask' else text('最新版本：', 'Latest version: ')
            print(label + clean(latest))
        if source == 'cask' and item.get('tap'):
            print(text('来源：', 'Source: ') + clean(item['tap']))
        if item.get("desc"):
            print("\n" + text("简介（上游原文）", "Description") + "\n" + clean(item["desc"]))
        for key, label in (("homepage", text("主页", "Homepage")), ("license", text("许可证", "License"))):
            if item.get(key):
                print("\n" + label + "\n" + clean(item[key]))
        if source == "formula" and item.get("dependencies"):
            print("\n" + text("依赖", "Dependencies") + "\n" + ", ".join(clean(value) for value in item["dependencies"]))
        return 0
    finally:
        queries.close()


if __name__ == "__main__":
    try:
        if sys.argv[1:2] == ['--wait-snapshot']:
            status = wait_snapshot(sys.argv[2], float(sys.argv[3]))
        elif sys.argv[1:2] == ['--preview']:
            signal.signal(signal.SIGTERM, signal.default_int_handler)
            signal.signal(signal.SIGHUP, signal.default_int_handler)
            status = preview(sys.argv[2:])
        else:
            status = main(sys.argv[1:])
    except (OSError, ValueError, KeyboardInterrupt, BrewError) as error:
        print(str(error), file=sys.stderr)
        status = 130 if isinstance(error, KeyboardInterrupt) else 1
    sys.exit(status)
