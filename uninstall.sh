#!/bin/bash
# Removes only mactools payload. Does not remove applications or their data.
set -euo pipefail
uninstall_mactools() {
    local bin_dir="${BIN_DIR:-$HOME/.local/bin}" dry_run=false purge_cache=false file
    while (( $# )); do
        case "$1" in
            --bin-dir) [[ $# -ge 2 && -n "$2" ]] || { echo '--bin-dir requires a path' >&2; return 2; }; bin_dir="$2"; shift;;
            --dry-run) dry_run=true;;
            --purge-cache) purge_cache=true;;
            --help|-h) echo 'Usage: bash uninstall.sh [--bin-dir DIR] [--dry-run] [--purge-cache]'; return 0;;
            *) echo "Unknown option: $1" >&2; return 2;;
        esac
        shift
    done
    [[ "$bin_dir" == /* && "$bin_dir" != / ]] || { echo 'Install directory must be absolute and cannot be /' >&2; return 2; }
    local files=(ma maci macr macu macd macc maco macm maca mato mactools.py mactools_runtime.py mactools_packages.py mactools_apps.py mactools_system.py mactools_tools.py mactools_cleanup.py mactools_mole.py mactools_mole.zip mactools_mirror.py mactools_ai.py mactools_optimize.py mactools_top.py mactools_top_native.py mactools_top_ui.py)
    python3 - "$bin_dir" "$dry_run" "${files[@]}" <<'PY'
import fcntl
import hashlib
import json
import os
import stat
import sys
from pathlib import Path

target = Path(sys.argv[1])
dry_run = sys.argv[2] == 'true'
if target.resolve() == Path('/'):
    raise SystemExit('Refusing to uninstall from the root directory')
if not dry_run and target.exists():
    directory_fd = os.open(target, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(directory_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit(f'Installation directory is busy: {target}')
manifest = target / '.mactools-install.json'
if not os.path.lexists(manifest):
    print('No mactools manifest found. Existing files preserved.')
    raise SystemExit(0)
if not stat.S_ISREG(manifest.lstat().st_mode):
    raise SystemExit(f'Refusing non-file manifest: {manifest}')
try:
    record = json.loads(manifest.read_text())
    if (record.get('version') != 1 or record.get('directory') != str(target.resolve())
            or not isinstance(record.get('files'), dict)):
        raise ValueError('unexpected manifest format or directory')
except (OSError, AttributeError, ValueError) as exc:
    raise SystemExit(f'Cannot verify {manifest}: {exc}')

# Only fixed payload names can be removed. Never treat a manifest key as a path.
for name in sys.argv[3:]:
    path = target / name
    if not os.path.lexists(path):
        continue
    info = path.lstat()
    expected = record['files'].get(name)
    if (not stat.S_ISREG(info.st_mode) or not isinstance(expected, list)
            or expected[:2] != [info.st_dev, info.st_ino]
            or expected[2:] != [hashlib.sha256(path.read_bytes()).hexdigest()]):
        print(f'Preserved modified or unmanaged file: {path}')
        continue
    if dry_run:
        print(f'Remove: {path}')
    else:
        path.unlink()
        print(f'Removed: {path}')
if not dry_run:
    manifest.unlink()
PY
    if [[ "$purge_cache" == true ]]; then
        python3 - "$dry_run" <<'CACHE'
import os
import re
import stat
import sys
from pathlib import Path

dry = sys.argv[1] == 'true'
home = Path.home()
def folder(key, default):
    return Path(os.environ.get(key) or home / default) / 'mactools'

cache = folder('XDG_CACHE_HOME', 'Library/Caches')
protected = [folder('XDG_CONFIG_HOME', '.config'), folder('XDG_STATE_HOME', 'Library/Application Support')]
def overlaps(a, b):
    return a == b or a in b.parents or b in a.parents

if (not cache.is_absolute() or cache.is_symlink() or
        any(overlaps(cache.resolve(), item.resolve()) for item in protected)):
    print(f'SKIP unsafe or shared cache directory: {cache}')
elif cache.is_dir():
    # Only remove known cache files, never recurse into user-managed entries.
    fd = os.open(cache, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for name in sorted(os.listdir(fd)):
            if name not in ('catalog', 'app-casks.json', 'packages-cask.json', 'packages-formula.json') and not re.fullmatch(
                    r'selector-(install|update|remove)(-(apps|formula|cask|formula-cask))?[.]json', name):
                continue
            if not stat.S_ISREG(os.stat(name, dir_fd=fd, follow_symlinks=False).st_mode):
                continue
            print(f'Remove cache: {cache / name}')
            if not dry:
                os.unlink(name, dir_fd=fd)
        if not dry and not os.listdir(fd) and os.path.samestat(os.fstat(fd), cache.lstat()):
            cache.rmdir()
    finally:
        os.close(fd)
CACHE
    fi
    echo 'Applications, dependencies, AI settings, language, mirror settings and backups are preserved.'
}
uninstall_mactools "$@"
