#!/bin/bash
# Build a universal MacTools disk image locally, without publishing anything.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 ]] || { echo 'Usage: scripts/package_desktop.sh' >&2; exit 2; }
scripts/build_desktop.sh universal
build="$PWD/desktop/.build"
app="$build/MacTools.app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid app version" >&2; exit 1; }
name="mactools_${version}_universal.dmg"
if LC_ALL=C grep -aFq -- "$PWD/desktop/Sources/" "$app/Contents/MacOS/MacTools"; then
    echo 'The release binary contains a source checkout path.' >&2
    exit 1
fi
stage=$(mktemp -d "$build/.image.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/contents"
ditto --norsrc --noextattr --noacl "$app" "$stage/contents/MacTools.app"
ln -s /Applications "$stage/contents/Applications"
codesign --verify --strict --deep "$stage/contents/MacTools.app"
hdiutil create -quiet -format UDZO -fs HFS+ -volname MacTools \
    -srcfolder "$stage/contents" "$stage/$name"
hdiutil verify -quiet "$stage/$name"
mv "$stage/$name" "$build/$name"
cd "$build"
shasum -a 256 "$name" > "$name.sha256"
cat "$name.sha256"
echo "$build/$name"
