#!/bin/bash
# Build a local, ad-hoc signed .app. No install, privilege change or package fetch.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
mode=${1:-release}
case "$mode" in
    debug|release) ;;
    *) echo "Usage: scripts/build_desktop.sh [debug|release]" >&2; exit 2 ;;
esac
version=$(sed -nE 's/^VERSION = "([0-9]+\.[0-9]+\.[0-9]+)"$/\1/p' bin/mactools.py)
[[ -n "$version" ]] || { echo "Missing mactools version." >&2; exit 1; }

swift build --package-path desktop --configuration "$mode"
binaries=$(swift build --package-path desktop --configuration "$mode" --show-bin-path)
build="$root/desktop/.build"
stage=$(mktemp -d "$build/.bundle.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/MacTools.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources/Bridge" "$resources/bin"
cp "$binaries/MacTools" "$app/Contents/MacOS/"
sed "s/LOCAL_VERSION/$version/g" desktop/Resources/Info.plist > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
cp desktop/Bridge/*.py "$resources/Bridge/"
cp bin/ma bin/mactools*.py bin/mactools_mole.zip "$resources/bin/"
cp NOTICE.md LICENSE "$resources/"
for locale in en zh-Hans; do
    folder="$locale.lproj"
    plutil -lint "desktop/Resources/$folder/InfoPlist.strings"
    mkdir -p "$resources/$folder"
    cp "desktop/Resources/$folder/InfoPlist.strings" "$resources/$folder/"
done

icon="$stage/MacTools.iconset"
mkdir "$icon"
sips -s format png desktop/Resources/AppIcon.svg --out "$stage/master.png" >/dev/null
for n in 16 32 128 256 512; do
    sips -z "$n" "$n" "$stage/master.png" --out "$icon/icon_${n}x$n.png" >/dev/null
    sips -z "$((2*n))" "$((2*n))" "$stage/master.png" --out "$icon/icon_${n}x$n@2x.png" >/dev/null
done
iconutil -c icns "$icon" -o "$resources/MacTools.icns"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
# Publish only after the complete bundle passes verification.
dest="$build/MacTools.app"
if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && -f "$dest/Contents/MacOS/MacTools" ]] || {
        echo "Unexpected file at $dest" >&2; exit 1
    }
    mv "$dest" "$stage/previous.app"
fi
if ! mv "$app" "$dest"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$dest"; fi
    exit 1
fi
echo "$dest"
