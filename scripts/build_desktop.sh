#!/bin/bash
# Build a local, ad-hoc signed .app. Release builds include a pinned, relocatable Python runtime.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
mode=${1:-release}
case "$mode" in
    debug|release|universal) ;;
    *) echo "Usage: scripts/build_desktop.sh [debug|release|universal]" >&2; exit 2 ;;
esac
version=$(sed -nE 's/^VERSION = "([0-9]+\.[0-9]+\.[0-9]+)"$/\1/p' bin/mactools.py)
[[ -n "$version" ]] || { echo "Missing mactools version." >&2; exit 1; }

build="$root/desktop/.build"
mkdir -p "$build"
stage=$(mktemp -d "$build/.bundle.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/MacTools.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources/Bridge" "$resources/bin"
if [[ "$mode" == universal ]]; then
    for arch in arm64 x86_64; do
        args=(--package-path desktop --configuration release -Xswiftc -DMACTOOLS_BUNDLED --scratch-path "$build/universal-$arch"
              --triple "$arch-apple-macosx14.0")
        swift build "${args[@]}"
        binary="$(swift build "${args[@]}" --show-bin-path)/MacTools"
        lipo "$binary" -verify_arch "$arch"
        cp "$binary" "$stage/MacTools-$arch"
    done
    lipo -create "$stage/MacTools-arm64" "$stage/MacTools-x86_64" -output "$app/Contents/MacOS/MacTools"
    for arch in arm64 x86_64; do
        lipo "$app/Contents/MacOS/MacTools" -verify_arch "$arch"
    done
else
    swift build --package-path desktop --configuration "$mode" -Xswiftc -DMACTOOLS_BUNDLED
    binaries=$(swift build --package-path desktop --configuration "$mode" --show-bin-path)
    cp "$binaries/MacTools" "$app/Contents/MacOS/"
fi
if [[ "$mode" != debug ]]; then
    # Drop linker debug maps with absolute local paths before signing the app.
    xcrun strip -S "$app/Contents/MacOS/MacTools"
fi
sed "s/LOCAL_VERSION/$version/g" desktop/Resources/Info.plist > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
cp desktop/Bridge/*.py "$resources/Bridge/"
cp bin/ma bin/mactools*.py bin/mactools_mole.zip "$resources/bin/"
cp NOTICE.md LICENSE "$resources/"

unpack_runtime() {
    local arch=$1 output=$2 cpu digest archive url
    mkdir -p "$output"
    case "$arch" in
        arm64) cpu=aarch64; digest=2f11b8aa3726bdbd87dd9eb76568412faddf4f47e26913fa45d6a2e424972acd ;;
        x86_64) cpu=x86_64; digest=b78a4c479f1964ec484880bee567568266f68da102269fb93a05fe8716b45f91 ;;
        *) echo "Unsupported build architecture" >&2; exit 1 ;;
    esac
    archive="$build/runtime/$digest.tar.gz"
    mkdir -p "$build/runtime"
    if [[ ! -f "$archive" ]]; then
        url="https://github.com/astral-sh/python-build-standalone/releases/download/20261110/cpython-3.12.16%2B20261110-$cpu-apple-darwin-install_only_stripped.tar.gz"
        curl -fLsS --retry 2 --max-time 180 "$url" -o "$stage/runtime.tar.gz"
        echo "$digest  $stage/runtime.tar.gz" | shasum -a 256 -c -
        mv "$stage/runtime.tar.gz" "$archive"
    fi
    echo "$digest  $archive" | shasum -a 256 -c -
    tar -xzf "$archive" -C "$output" --exclude '*/config-3.12-darwin/*' \
        --exclude '*/__pycache__' --exclude '*/site-packages/*' --exclude '*/ensurepip/*' \
        --exclude '*/lib-dynload/_tkinter*' python/bin/python3.12 python/bin/python3 \
        python/lib/libpython3.12.dylib python/lib/python3.12
}

if [[ "$mode" != debug ]]; then
    runtime="$resources/python"
    if [[ "$mode" == universal ]]; then
        unpack_runtime arm64 "$resources"
        unpack_runtime x86_64 "$stage/intel"
        python3 -I -B scripts/universal_python.py "$runtime" "$stage/intel/python"
    else
        unpack_runtime "$(uname -m)" "$resources"
    fi
    chmod -R go-w "$runtime"
    find "$runtime/lib" -type f \( -name '*.so' -o -name '*.dylib' \) -exec codesign --force -s - {} +
    codesign --force -s - "$runtime/bin/python3.12"
    "$runtime/bin/python3" -I -B -c 'import ctypes, hashlib, json, plistlib, sqlite3, ssl, zlib'
    # The bundled Terminal launcher must also work without Command Line Tools.
    cat > "$resources/bin/ma" <<'LAUNCH'
#!/bin/bash
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$root/python/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 PYTHONNOUSERSITE=1
exec "$root/python/bin/python3" -E -s -B "$root/bin/mactools.py" "$@"
LAUNCH
fi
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
