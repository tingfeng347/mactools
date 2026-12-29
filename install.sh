#!/bin/bash
# Standalone, Bash 3.2 compatible installer. Also supports curl | bash.
set -euo pipefail
install_mactools() {
    local bin_dir="${BIN_DIR:-$HOME/.local/bin}" dry_run=false install_deps=false replace_existing=false
    local script_dir stage file base ready=false
    while (( $# )); do
        case "$1" in
            --bin-dir) [[ $# -ge 2 && -n "$2" ]] || { echo '--bin-dir requires a path' >&2; return 2; }; bin_dir="$2"; shift;;
            --dry-run) dry_run=true;;
            --install-deps) install_deps=true;;
            --replace-existing) replace_existing=true;;
            --help|-h) echo 'Usage: bash install.sh [--bin-dir DIR] [--dry-run] [--install-deps] [--replace-existing]'; return 0;;
            *) echo "Unknown option: $1" >&2; return 2;;
        esac
        shift
    done
    [[ "$bin_dir" == /* && "$bin_dir" != / ]] || { echo 'Install directory must be absolute and cannot be /' >&2; return 2; }
    [[ "$(uname -s)" == Darwin ]] || { echo 'mactools supports macOS only.' >&2; return 1; }
    if [[ "$install_deps" == true && "$dry_run" == false ]]; then
        local brew_cmd=""
        brew_cmd="$(command -v brew || true)"
        if [[ -z "$brew_cmd" ]]; then
            for file in /opt/homebrew/bin/brew /usr/local/bin/brew; do
                if [[ -x "$file" ]]; then brew_cmd="$file"; break; fi
            done
        fi
        [[ -n "$brew_cmd" ]] || { echo 'Install Homebrew first: https://brew.sh' >&2; return 1; }
        "$brew_cmd" install python fzf
    fi
    command -v python3 >/dev/null 2>&1 || { echo 'Python 3.9+ required. Run brew install python fzf, then retry.' >&2; return 1; }
    python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3,9) else 1)' || { echo 'Python 3.9+ required.' >&2; return 1; }
    # With curl | bash (including macOS Bash 3.2) there is no source file.
    # Never mistake the caller's current working directory for the installer.
    script_dir=""
    if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]:-}" ]]; then
        script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
    fi
    stage="$(mktemp -d "${TMPDIR:-/tmp}/mactools-install.XXXXXX")"
    trap "rm -rf -- $(printf '%q' "$stage")" EXIT
    local files=(ma maci macr macu macd macc maco macm maca mato mactools.py mactools_runtime.py mactools_packages.py mactools_apps.py mactools_system.py mactools_tools.py mactools_cleanup.py mactools_mole.py mactools_mole.zip mactools_mirror.py mactools_ai.py mactools_optimize.py mactools_top.py mactools_top_native.py mactools_top_ui.py)
    local local_ready=true
    for file in "${files[@]}"; do
        [[ -n "$script_dir" && -s "$script_dir/bin/$file" ]] || local_ready=false
    done
    mkdir -p "$stage/bin"
    if [[ "$local_ready" == true ]]; then
        for file in "${files[@]}"; do cp -- "$script_dir/bin/$file" "$stage/bin/$file"; done
        ready=true
    else
        local bases=("https://raw.githubusercontent.com/tingfeng347/mactools/main" "https://cdn.jsdelivr.net/gh/tingfeng347/mactools@main")
        if [[ -n "${MACTOOLS_DOWNLOAD_BASES:-}" ]]; then
            IFS=' ' read -r -a bases <<< "$MACTOOLS_DOWNLOAD_BASES"
        fi
        for base in "${bases[@]}"; do
            ready=true
            for file in "${files[@]}"; do
                printf 'Download %s\n' "$file"
                if ! curl -fsSL --connect-timeout 10 --max-time 30 --retry 1 "$base/bin/$file" -o "$stage/bin/$file" || [[ ! -s "$stage/bin/$file" ]]; then
                    ready=false
                    break
                fi
            done
            [[ "$ready" == true ]] && break
        done
    fi
    [[ "$ready" == true ]] || { echo 'Download incomplete; existing installation untouched.' >&2; return 1; }
    python3 - "$stage/bin" "$bin_dir" "$dry_run" "$replace_existing" <<'PY'
import ast
import fcntl
import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

source, target = map(Path, sys.argv[1:3])
if target.resolve() == Path('/'):
    raise SystemExit('Refusing to install in the root directory')
dry_run = sys.argv[3] == 'true'
replace_existing = sys.argv[4] == 'true'
files = sorted(source.iterdir(), key=lambda p: p.name == 'ma')
# Check the complete staged payload before touching the installation.
for path in files:
    if path.suffix == '.py':
        ast.parse(path.read_text(), filename=str(path))
    elif path.name == 'mactools_mole.zip':
        tree = ast.parse((source / 'mactools_mole.py').read_text())
        digest = next(ast.literal_eval(node.value) for node in tree.body
                      if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == 'BUNDLE_SHA256' for t in node.targets))
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise SystemExit('Invalid Mole source bundle checksum')
        with zipfile.ZipFile(path) as archive:
            if archive.testzip() or not {'LICENSE', 'NOTICE.md', 'mactools-bridge.sh', 'mactools-apps.sh', 'mactools-optimize.sh', 'bin/clean.sh', 'bin/uninstall.sh'} <= set(archive.namelist()):
                raise SystemExit('Incomplete Mole source bundle')
    else:
        if not path.read_bytes().startswith(b'#!/bin/bash\n'):
            raise SystemExit(f'Invalid launcher: {path.name}')
        subprocess.run(['/bin/bash', '-n', str(path)], check=True)


def fingerprint(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return None
    # A link can only be replaced explicitly. Its tuple never matches a
    # manifest's regular-file list, even if the link points to that file.
    if stat.S_ISLNK(info.st_mode):
        return (info.st_dev, info.st_ino, os.readlink(path))
    if not stat.S_ISREG(info.st_mode):
        raise SystemExit(f'Refusing to overwrite directory or special file: {path}')
    return [info.st_dev, info.st_ino, hashlib.sha256(path.read_bytes()).hexdigest()]


if not dry_run:
    target.mkdir(parents=True, exist_ok=True)
    # Hold the shared installer/uninstaller lock until this process exits.
    directory_fd = os.open(target, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(directory_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit(f'Installation directory is busy: {target}')
manifest = target / '.mactools-install.json'
owned = {}
if manifest.is_symlink():
    raise SystemExit(f'Refusing symlink manifest: {manifest}')
initial = {manifest.name: fingerprint(manifest)}
if initial[manifest.name] is not None:
    try:
        record = json.loads(manifest.read_text())
        if (record.get('version') != 1 or record.get('directory') != str(target.resolve())
                or not isinstance(record.get('files'), dict)):
            raise ValueError('unexpected manifest format or directory')
        owned = record['files']
    except (OSError, AttributeError, ValueError) as exc:
        raise SystemExit(f'Cannot verify {manifest}: {exc}')

collisions = []
for path in files:
    destination = target / path.name
    initial[path.name] = fingerprint(destination)
    if initial[path.name] is None:
        continue
    if initial[path.name] != owned.get(path.name):
        collisions.append(str(destination))
if collisions:
    print('Unmanaged or modified files:\n' + '\n'.join(collisions), file=sys.stderr)
    if not replace_existing:
        raise SystemExit('Existing files untouched. Review and back them up before using --replace-existing.')
if dry_run:
    for path in files:
        print(f'Install: {target / path.name}')
    raise SystemExit(0)
# Same-filesystem backups retain the original inodes on rollback.
with tempfile.TemporaryDirectory(prefix='.mactools-stage-', dir=target) as temporary:
    temp = Path(temporary)
    existed = []
    written = []
    for path in files:
        staged = temp / path.name
        shutil.copyfile(path, staged)
        staged.chmod(0o644 if path.suffix in ('.py', '.zip') else 0o755)
    receipt = temp / manifest.name
    receipt.write_text(json.dumps(dict(version=1, directory=str(target.resolve()),
                                      files={p.name: fingerprint(temp / p.name) for p in files}),
                                  indent=2) + '\n')
    receipt.chmod(0o600)
    files.append(receipt)
    if not os.path.samestat(os.fstat(directory_fd), target.stat()):
        raise SystemExit(f'Installation directory was replaced: {target}')
    for path in files:
        destination = target / path.name
        if initial[path.name] is not None:
            os.link(destination, temp / (path.name + '.old'), follow_symlinks=False)
            existed.append(path.name)
    try:
        for path in files:
            destination = target / path.name
            if fingerprint(destination) != initial[path.name]:
                raise SystemExit(f'Destination changed during installation: {destination}')
            os.replace(temp / path.name, destination)
            written.append(path.name)
    except BaseException:
        for name in reversed(written):
            if name in existed:
                os.replace(temp / (name + '.old'), target / name)
            else:
                (target / name).unlink()
        raise
print(f'mactools installed in {target}')
PY
    if [[ "$dry_run" == true ]]; then
        echo 'Preview complete; no installation files changed.'
    else
        printf 'Commands: ma install / maci, macr, macu, macd, macc, maco, macm, maca, mato\n'
        printf 'Add this directory to PATH if needed: %s\n' "$bin_dir"
        echo 'Interactive package selection requires fzf: brew install fzf'
    fi
    rm -rf -- "$stage"
    trap - EXIT
}
install_mactools "$@"
