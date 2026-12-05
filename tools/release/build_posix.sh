#!/bin/sh
# Build the macOS or Linux app for a release, run its tests, and write the
# checksum. The macOS/Linux counterpart of build_windows.ps1.
#
#   tools/release/build_posix.sh [OUT]          (default: dist)
#
# Environment:
#   JAI        the compiler (default: ~/bin/jai/bin/jai-macos on a Mac,
#              ~/jai/bin/jai-linux on Linux, else jai-macos/jai-linux/jai on
#              PATH; `jai` is often a shell alias, which scripts can't see)
#   JAI_ARCH   x86_64 on a Mac: the Intel build, with the compiler's x86-64
#              half under Rosetta (docs/native-app.md "On macOS")
#   TOKI_CUE   the original disc: then python3 -m tokipatch and the CLI must
#              write byte-identical copies (in a temp folder, deleted after)
#   SKIP_TESTS 1 to only build
#
# What it does (release.yml runs it on the self-hosted Mac and Linux runners):
#   1. jai app/build.jai - out=OUT: the app and its release package,
#      TokimekiPatcher-macos-<cpu>.zip (the .app, ad-hoc signed; made by the
#      build) or TokimekiPatcher-linux-x86_64.AppImage (made after it by
#      make_appimage.sh, which also checks the program inside is the one
#      built). The CLI is built too, for the checks below only.
#   2. The Jai tests: app/tests/*_test.jai, and native/tests/recomp_test.jai
#      when a C compiler is there.
#   3. The CLI's --version is APP_VERSION.
#   4. The package: on a Mac the bundle's executable is only this CPU's
#      (lipo) and its signature verifies; on Linux the programs need only
#      libc.so.6 and nothing newer than glibc 2.34.
#   5. With TOKI_CUE: the same output as the Python patcher.
#   6. OUT/SHA256SUMS.txt for the package.

set -eu
cd "$(dirname "$0")/../.."
root=$(pwd)
out=${1:-dist}
case $out in /*) ;; *) out="$root/$out" ;; esac

fail() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

os=$(uname -s)
case $os in
Darwin)
    arch=${JAI_ARCH:-$(uname -m)}
    [ "$arch" = "aarch64" ] && arch=arm64
    default_jai="$HOME/bin/jai/bin/jai-macos"; path_jai=jai-macos
    package="TokimekiPatcher-macos-$arch.zip"
    ;;
Linux)
    arch=$(uname -m)
    [ "$arch" = "aarch64" ] && arch=arm64
    default_jai="$HOME/jai/bin/jai-linux"; path_jai=jai-linux
    package="TokimekiPatcher-linux-$arch.AppImage"
    ;;
*) fail "unsupported system $os (Windows: build_windows.ps1)" ;;
esac

JAI=${JAI:-}
if [ -z "$JAI" ]; then
    if [ -x "$default_jai" ]; then JAI=$default_jai
    elif command -v "$path_jai" >/dev/null 2>&1; then JAI=$(command -v "$path_jai")
    elif command -v jai >/dev/null 2>&1; then JAI=$(command -v jai)
    else fail "no Jai compiler: set JAI to its path"
    fi
fi
[ -x "$JAI" ] || fail "JAI isn't an executable: $JAI"

jai() {
    echo "> $JAI $*"
    if [ "$os" = Darwin ] && [ "$arch" = x86_64 ] && [ "$(uname -m)" != x86_64 ]; then
        arch -x86_64 "$JAI" "$@"
    else
        "$JAI" "$@"
    fi
}

jai_home=$(dirname "$(dirname "$JAI")")
echo "Jai: $JAI, $(head -n 1 "$jai_home/CHANGELOG.txt" 2>/dev/null || echo '(version unknown)')"
version=$(sed -n 's/^APP_VERSION :: "\(.*\)";.*/\1/p' app/src/version.jai)
[ -n "$version" ] || fail "APP_VERSION not found in app/src/version.jai"
echo "App version: $version, building for $os $arch"

# --- 1. Build
step "Build"
mkdir -p "$out"
rm -rf "${out:?}/$package" "$out/SHA256SUMS.txt" "$out/TokimekiPatcher" "$out/tokipatch-cli" \
       "$out/Tokimeki Memorial English Patch.app"
jai app/build.jai - "out=$out"
[ "$os" = Linux ] && sh "$root/tools/release/make_appimage.sh" "$out"
[ -f "$out/$package" ] || fail "the build didn't write $package"

# --- 2. Tests
if [ "${SKIP_TESTS:-0}" != 1 ]; then
    step "Tests"
    for t in engine_test crt_test settings_test save_test pictures_test update_test; do
        jai "app/tests/$t.jai"
        # pictures_test decodes every BS still when it's given the disc.
        if [ "$t" = pictures_test ] && [ -n "${TOKI_CUE:-}" ]; then
            "./app/tests/$t" --disc "$TOKI_CUE"
        else
            "./app/tests/$t"
        fi
    done
    if [ "$os" = Darwin ] || command -v clang >/dev/null 2>&1 || ls /usr/bin/clang-[0-9]* >/dev/null 2>&1; then
        jai native/tests/recomp_test.jai
        ./native/tests/recomp_test
    else
        echo "warning: recomp_test skipped: no clang" >&2
    fi
fi

# --- 3. The version it reports
step "Version"
cli="$out/tokipatch-cli"
reported=$("$cli" --version)
[ "$reported" = "tokipatch-cli $version" ] || fail "tokipatch-cli --version printed '$reported', expected 'tokipatch-cli $version'"
echo "$reported"

# --- 4. The package
step "Package"
if [ "$os" = Darwin ]; then
    app="$out/Tokimeki Memorial English Patch.app"
    archs=$(lipo -archs "$app/Contents/MacOS/TokimekiPatcher")
    [ "$archs" = "$arch" ] || fail "the bundle's executable is '$archs', expected '$arch' only"
    codesign --verify --strict "$app" || fail "the bundle's signature doesn't verify"
    plist_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null || true)
    echo "bundle: $archs, signature verifies, Info.plist version '$plist_version'"
else
    command -v readelf >/dev/null 2>&1 && command -v objdump >/dev/null 2>&1 || fail "readelf and objdump are needed (binutils)"
    for p in TokimekiPatcher tokipatch-cli; do
        needed=$(readelf -d "$out/$p" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | tr '\n' ' ')
        [ "$needed" = "libc.so.6 " ] || fail "$p needs more than libc.so.6: $needed"
        newest=$(objdump -T "$out/$p" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
        newer=$(printf '%s\n2.34\n' "$newest" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
        [ "$newer" = "2.34" ] || fail "$p needs glibc $newest (the release promises 2.34)"
        echo "$p: only libc.so.6, glibc $newest at most"
    done
fi

# --- 5. Same output as the Python patcher (only where the disc is)
if [ -n "${TOKI_CUE:-}" ]; then
    step "Same output as the Python patcher"
    [ -f "$TOKI_CUE" ] || fail "TOKI_CUE doesn't exist: $TOKI_CUE"
    tmp=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/toki-equiv.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    python3 -m tokipatch "$TOKI_CUE" -o "$tmp/py" --force
    "$cli" "$TOKI_CUE" -o "$tmp/cli" --force --verify
    [ "$(ls "$tmp/py")" = "$(ls "$tmp/cli")" ] || fail "different files: $(ls "$tmp/py") / $(ls "$tmp/cli")"
    for f in "$tmp/py"/*; do
        name=$(basename "$f")
        cmp -s "$f" "$tmp/cli/$name" || fail "not byte-identical to the Python patcher: $name"
        echo "identical  $name"
    done
    rm -rf "$tmp"; trap - EXIT
else
    echo "Equivalence with the Python patcher skipped (no TOKI_CUE)."
fi

# --- 6. Checksum
step "Checksum"
if command -v sha256sum >/dev/null 2>&1; then
    (cd "$out" && sha256sum "$package") > "$out/SHA256SUMS.txt"
else
    (cd "$out" && shasum -a 256 "$package") > "$out/SHA256SUMS.txt"
fi
cat "$out/SHA256SUMS.txt"
echo "Done: $out/$package"
