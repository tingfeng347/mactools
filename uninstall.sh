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
        local cache="${XDG_CACHE_HOME:-$HOME/Library/Caches}/mactools"
        # This is always a dedicated child; never remove the XDG base itself.
        if [[ "$dry_run" == true ]]; then printf 'Remove cache: %s\n' "$cache"; else rm -rf -- "$cache"; fi
    fi
    echo 'Applications, dependencies, AI settings, language, mirror settings and backups are preserved.'
}
uninstall_mactools "$@"
