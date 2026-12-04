#!/bin/sh
# Make the Linux release package, TokimekiPatcher-linux-x86_64.AppImage, from
# a release build of the app.
#
#   tools/release/make_appimage.sh OUT_DIR
#
# OUT_DIR holds TokimekiPatcher (jai app/build.jai - out=OUT_DIR); the icons
# are the build's app/.build/gen/icon-N.png (bake.jai make_png_icons).
# build_posix.sh runs this after the build.
#
# appimagetool and the AppImage runtime are pinned releases, checked by
# SHA-256 and downloaded once into ${XDG_CACHE_HOME:-~/.cache}/tokimeki-release/
# (or set APPIMAGETOOL and APPIMAGE_RUNTIME to copies with those hashes).
# The runtime is static: players need no libfuse, only FUSE itself
# (fusermount3 or fusermount), as with any type-2 AppImage; without it,
# --appimage-extract-and-run works.
#
# The AppDir: AppRun -> usr/bin/TokimekiPatcher (one self-contained binary,
# only libc linked), the desktop entry, the icon (and .DirIcon), and the
# hicolor icons. Inside an AppImage the app finds its own folder through
# $APPIMAGE (files_posix.jai os_executable_folder), and "Install on this PC"
# copies the program itself out of the AppImage (install_linux.jai), so the
# installed copy runs without FUSE.

set -eu
cd "$(dirname "$0")/../.."
root=$(pwd)
[ $# -eq 1 ] || { echo "usage: $0 OUT_DIR" >&2; exit 2; }
out=$1
case $out in /*) ;; *) out="$root/$out" ;; esac

fail() { echo "error: $*" >&2; exit 1; }

APPIMAGETOOL_URL=https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage
APPIMAGETOOL_SHA256=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
RUNTIME_URL=https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
RUNTIME_SHA256=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d

[ "$(uname -s)" = Linux ] || fail "AppImages are made on Linux"
arch=$(uname -m)
[ "$arch" = x86_64 ] || fail "only x86_64 is released for Linux (this is $arch)"

version=$(sed -n 's/^APP_VERSION :: "\(.*\)";.*/\1/p' app/src/version.jai)
[ -n "$version" ] || fail "APP_VERSION not found in app/src/version.jai"
program="$out/TokimekiPatcher"
gen="$root/app/.build/gen"
[ -x "$program" ] || fail "no $program: build first (jai app/build.jai - out=$out)"
[ -f "$gen/icon-256.png" ] || fail "no icons in $gen: build first"

# --- The pinned tools
cache="${XDG_CACHE_HOME:-$HOME/.cache}/tokimeki-release"
fetch() {   # fetch URL SHA256 FILE: download once, always check
    if [ ! -f "$3" ]; then
        mkdir -p "$(dirname "$3")"
        echo "Downloading $1"
        curl -fsSL --retry 3 -o "$3.part" "$1" || fail "couldn't download $1"
        mv "$3.part" "$3"
    fi
    echo "$2  $3" | sha256sum -c --quiet - || { rm -f "$3"; fail "$3 doesn't have the pinned SHA-256 (deleted; run again to fetch it anew)"; }
}
tool=${APPIMAGETOOL:-$cache/appimagetool-1.9.1-x86_64.AppImage}
runtime=${APPIMAGE_RUNTIME:-$cache/runtime-20251108-x86_64}
fetch "$APPIMAGETOOL_URL" "$APPIMAGETOOL_SHA256" "$tool"
fetch "$RUNTIME_URL" "$RUNTIME_SHA256" "$runtime"
chmod +x "$tool"

# --- The AppDir
appdir="$out/TokimekiPatcher.AppDir"
rm -rf "${appdir:?}"
mkdir -p "$appdir/usr/bin" "$appdir/usr/share/applications"
cp "$program" "$appdir/usr/bin/TokimekiPatcher"
chmod 755 "$appdir/usr/bin/TokimekiPatcher"
ln -s usr/bin/TokimekiPatcher "$appdir/AppRun"
for size in 16 24 32 48 64 128 256 512; do
    dir="$appdir/usr/share/icons/hicolor/${size}x${size}/apps"
    mkdir -p "$dir"
    cp "$gen/icon-$size.png" "$dir/tokimeki-patcher.png"
done
cp "$gen/icon-256.png" "$appdir/tokimeki-patcher.png"
ln -s tokimeki-patcher.png "$appdir/.DirIcon"
cat > "$appdir/tokimeki-patcher.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Tokimeki Memorial English Patch
Comment=English patch and native PC version of Tokimeki Memorial
Exec=TokimekiPatcher %F
Icon=tokimeki-patcher
Terminal=false
Categories=Game;
StartupNotify=true
StartupWMClass=TokimekiPatcher
X-AppImage-Version=$version
EOF
cp "$appdir/tokimeki-patcher.desktop" "$appdir/usr/share/applications/"

# --- The AppImage (appimagetool unpacks itself: no FUSE needed here)
image="$out/TokimekiPatcher-linux-$arch.AppImage"
rm -f "$image"
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=$arch "$tool" --no-appstream --runtime-file "$runtime" "$appdir" "$image"
[ -f "$image" ] || fail "appimagetool didn't write $image"
chmod 755 "$image"

# --- Check: the program inside is the one built
check=$(mktemp -d "${TMPDIR:-/tmp}/toki-appimage.XXXXXX")
trap 'rm -rf "$check"' EXIT
(cd "$check" && "$image" --appimage-extract usr/bin/TokimekiPatcher >/dev/null)
cmp -s "$check/squashfs-root/usr/bin/TokimekiPatcher" "$program" || fail "the program inside $image isn't the one built"
rm -rf "${appdir:?}"
echo "AppImage: $image ($(du -h "$image" | cut -f1)), its program identical to the build"
