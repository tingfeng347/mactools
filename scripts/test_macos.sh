#!/bin/bash
# Run the Mac-specific checks locally. Only --release rebuilds the app.
set -euo pipefail
cd "$(dirname "$0")/.."

usage="Usage: scripts/test_macos.sh [--release]"
[[ $# -le 1 ]] || { echo "$usage" >&2; exit 2; }
case "${1:-}" in
    ""|--release) ;;
    -h|--help) echo "$usage"; exit 0 ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
[[ "$(uname -s)" == Darwin ]] || { echo "These checks require macOS." >&2; exit 1; }
for tool in python3 fzf fish zsh xcrun; do
    command -v "$tool" >/dev/null || { echo "Missing test dependency: $tool" >&2; exit 1; }
done
python3 --version
fzf --version
fish --version
for file in install.sh uninstall.sh bin/ma bin/maci bin/macr bin/macu bin/macd bin/macc bin/maco bin/macm bin/maca bin/mato scripts/*.sh; do
    /bin/bash -n "$file"
done
python3 -m unittest discover -s tests -v
scripts/test_desktop.sh

[[ ${1:-} == --release ]] || exit 0
scripts/build_desktop.sh release
app="$PWD/desktop/.build/MacTools.app"
resources="$app/Contents/Resources"
codesign --verify --deep --strict "$app"
cd "${TMPDIR:-/tmp}"
"$resources/bin/ma" --version
"$resources/python/bin/python3" -I -B -u "$resources/Bridge/mactools_desktop.py" categories |
    python3 -c 'import json,sys; assert any(c["id"]=="xcode-derived" for c in json.load(sys.stdin)["data"])'
# Helper subprocesses must also avoid writing bytecode into the signed app.
"$resources/python/bin/python3" -I -B - "$resources/Bridge" <<'PY'
import subprocess, sys
sys.path.insert(0, sys.argv[1])
import mactools_desktop, mactools_apps
subprocess.run([sys.executable, "-c", "import hashlib"], env=mactools_apps._environment(), check=True)
PY
codesign --verify --deep --strict "$app"
