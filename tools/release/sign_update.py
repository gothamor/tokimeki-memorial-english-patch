"""Signs a release's update manifest, which the app's updater reads.

The launcher checks for updates by downloading

    https://github.com/<repo>/releases/latest/download/update.ini

(GitHub sends the newest *published* release's file). The manifest names
the version and, for each system, the package's file name, size and
SHA-256. Its last line is an Ed25519 signature over everything before it;
the app knows only the public key (app/src/update/update_key.jai) and
ignores a manifest whose signature doesn't verify. So a release without a
signed update.ini is never offered as an update, and nobody without the
private key can make one that is (docs/releasing.md "Updates").

The private key never goes to GitHub: it stays on the machine that signs.

    python tools/release/sign_update.py --new-key [KEYFILE]
        Makes a key pair. Prints the public key for update_key.jai.
    python tools/release/sign_update.py vX.Y [--key KEYFILE]
        For the draft release vX.Y (made by .github/workflows/release.yml):
        reads its SHA256SUMS.txt and file sizes with `gh`, writes and signs
        update.ini, uploads it to the draft. Run it before Publish.
    python tools/release/sign_update.py --local DIR --version X.Y [--key KEYFILE]
        The same from packages in DIR (tests): writes DIR/update.ini.
    python tools/release/sign_update.py --check FILE [--public HEX]
        Verifies a manifest (with update_key.jai's key by default).

KEYFILE defaults to $TOKI_UPDATE_KEY, else ~/.tokimeki-release/update-signing-key:
the 32-byte Ed25519 seed as 64 hex digits. Back it up somewhere safe: a new
key means every installed copy has to be updated by hand once.

Pure standard library (Ed25519 from RFC 8032's reference code), so it runs
wherever the release is published from.
"""

import argparse
import hashlib
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
KEY_SOURCE = os.path.join(ROOT, "app", "src", "update", "update_key.jai")
VERSION_SOURCE = os.path.join(ROOT, "app", "src", "version.jai")

# The packages, by the app's platform name (update.jai's UPDATE_PLATFORM).
PACKAGES = {
    "windows-x64": "TokimekiPatcher.exe",
    "macos-arm64": "TokimekiPatcher-macos-arm64.zip",
    "macos-x86_64": "TokimekiPatcher-macos-x86_64.zip",
    "linux-x86_64": "TokimekiPatcher-linux-x86_64.AppImage",
}

MANIFEST_FORMAT = 1
SAFE = re.compile(r"^[A-Za-z0-9._-]+$")

# --- Ed25519 (RFC 8032, section 6) ---

P = 2 ** 255 - 19
Q = 2 ** 252 + 27742317777372353535851937790883648493
D = -121665 * pow(121666, P - 2, P) % P
SQRT_M1 = pow(2, (P - 1) // 4, P)


def _sha512_int(data):
    return int.from_bytes(hashlib.sha512(data).digest(), "little")


def _add(a, b):
    pa = (a[1] - a[0]) * (b[1] - b[0]) % P
    pb = (a[1] + a[0]) * (b[1] + b[0]) % P
    pc = 2 * a[3] * b[3] * D % P
    pd = 2 * a[2] * b[2] % P
    e, f, g, h = pb - pa, pd - pc, pd + pc, pb + pa
    return (e * f % P, g * h % P, f * g % P, e * h % P)


def _mul(s, point):
    result = (0, 1, 1, 0)
    while s > 0:
        if s & 1:
            result = _add(result, point)
        point = _add(point, point)
        s >>= 1
    return result


def _equal(a, b):
    return (a[0] * b[2] - b[0] * a[2]) % P == 0 and (a[1] * b[2] - b[1] * a[2]) % P == 0


def _recover_x(y, sign):
    if y >= P:
        return None
    x2 = (y * y - 1) * pow(D * y * y + 1, P - 2, P)
    if x2 == 0:
        return None if sign else 0
    x = pow(x2, (P + 3) // 8, P)
    if (x * x - x2) % P != 0:
        x = x * SQRT_M1 % P
    if (x * x - x2) % P != 0:
        return None
    if (x & 1) != sign:
        x = P - x
    return x


_GY = 4 * pow(5, P - 2, P) % P
_GX = _recover_x(_GY, 0)
G = (_GX, _GY, 1, _GX * _GY % P)


def _compress(point):
    zinv = pow(point[2], P - 2, P)
    x, y = point[0] * zinv % P, point[1] * zinv % P
    return (y | ((x & 1) << 255)).to_bytes(32, "little")


def _decompress(data):
    if len(data) != 32:
        return None
    y = int.from_bytes(data, "little")
    sign = y >> 255
    y &= (1 << 255) - 1
    x = _recover_x(y, sign)
    if x is None:
        return None
    return (x, y, 1, x * y % P)


def _expand(seed):
    h = hashlib.sha512(seed).digest()
    a = int.from_bytes(h[:32], "little")
    a &= (1 << 254) - 8
    a |= 1 << 254
    return a, h[32:]


def public_key(seed):
    a, _ = _expand(seed)
    return _compress(_mul(a, G))


def sign(seed, message):
    a, prefix = _expand(seed)
    pub = _compress(_mul(a, G))
    r = _sha512_int(prefix + message) % Q
    big_r = _compress(_mul(r, G))
    h = _sha512_int(big_r + pub + message) % Q
    s = (r + h * a) % Q
    return big_r + s.to_bytes(32, "little")


def verify(pub, message, signature):
    if len(pub) != 32 or len(signature) != 64:
        return False
    a = _decompress(pub)
    if a is None:
        return False
    r = _decompress(signature[:32])
    if r is None:
        return False
    s = int.from_bytes(signature[32:], "little")
    if s >= Q:
        return False
    h = _sha512_int(signature[:32] + pub + message) % Q
    return _equal(_mul(s, G), _add(r, _mul(h, a)))


# --- Keys ---


def default_key_path():
    return os.environ.get("TOKI_UPDATE_KEY") or os.path.join(
        os.path.expanduser("~"), ".tokimeki-release", "update-signing-key")


def read_seed(path):
    try:
        with open(path, "r", encoding="ascii") as f:
            text = f.read().strip()
    except OSError as e:
        sys.exit(f"Can't read the signing key {path}: {e}")
    if not re.fullmatch(r"[0-9a-fA-F]{64}", text):
        sys.exit(f"{path} isn't a signing key (64 hex digits).")
    return bytes.fromhex(text)


def app_public_key():
    with open(KEY_SOURCE, encoding="utf-8") as f:
        m = re.search(r'UPDATE_PUBLIC_KEY_HEX\s*::\s*"([0-9a-fA-F]{64})"', f.read())
    if not m:
        sys.exit(f"No UPDATE_PUBLIC_KEY_HEX in {KEY_SOURCE}")
    return bytes.fromhex(m.group(1))


def app_version():
    with open(VERSION_SOURCE, encoding="utf-8") as f:
        m = re.search(r'APP_VERSION\s*::\s*"([^"]+)"', f.read())
    return m.group(1) if m else ""


def new_key(path):
    if os.path.exists(path):
        sys.exit(f"{path} already exists; not replacing a signing key.")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    seed = secrets.token_bytes(32)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="ascii") as f:
        f.write(seed.hex() + "\n")
    print(f"Signing key written to {path}. Back it up; never commit or upload it.")
    print("Public key, for app/src/update/update_key.jai:")
    print(f'UPDATE_PUBLIC_KEY_HEX :: "{public_key(seed).hex()}";')


# --- The manifest ---


def manifest_text(version, tag, entries):
    """entries: {platform: (file name, size, sha256 hex)}. Unsigned text."""
    for value in [version, tag] + [e[0] for e in entries.values()]:
        if not SAFE.match(value):
            sys.exit(f"Refusing an unsafe name in the manifest: {value!r}")
    lines = [
        "# Tokimeki Memorial English Patch: what the app's updater installs.",
        "# Signed: changing any byte above the signature makes the app ignore it.",
        f"format={MANIFEST_FORMAT}",
        f"version={version}",
        f"tag={tag}",
    ]
    for platform in PACKAGES:
        if platform in entries:
            name, size, digest = entries[platform]
            lines.append(f"{platform}={name} {size} {digest.lower()}")
    return "\n".join(lines) + "\n"


def signed_manifest(text, seed):
    return text + "signature=" + sign(seed, text.encode("utf-8")).hex() + "\n"


def check_manifest(data, pub):
    """(ok, message) for a manifest's bytes."""
    marker = b"\nsignature="
    i = data.rfind(marker)
    if i < 0:
        return False, "no signature line"
    body = data[: i + 1]
    sig_hex = data[i + len(marker):].strip()
    if not re.fullmatch(rb"[0-9a-fA-F]{128}", sig_hex):
        return False, "malformed signature"
    if not verify(pub, body, bytes.fromhex(sig_hex.decode("ascii"))):
        return False, "the signature doesn't match"
    return True, "signature OK"


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def gh(*args):
    result = subprocess.run(["gh", *args], capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"gh {' '.join(args)} failed:\n{result.stderr.strip()}")
    return result.stdout


def sign_release(tag, key_path):
    seed = read_seed(key_path)
    if public_key(seed) != app_public_key():
        sys.exit(f"{key_path} isn't the key whose public half is in update_key.jai.")
    if not tag.startswith("v"):
        sys.exit("The tag starts with v (v1.1).")
    version = tag[1:]
    info = json.loads(gh("release", "view", tag, "--json", "isDraft,assets"))
    sizes = {a["name"]: a["size"] for a in info["assets"]}
    with tempfile.TemporaryDirectory() as tmp:
        gh("release", "download", tag, "--pattern", "SHA256SUMS.txt", "--dir", tmp)
        with open(os.path.join(tmp, "SHA256SUMS.txt"), encoding="utf-8") as f:
            sums = {}
            for line in f:
                parts = line.split()
                if len(parts) == 2:
                    sums[parts[1].lstrip("*")] = parts[0]
        entries = {}
        for platform, name in PACKAGES.items():
            if name not in sizes or name not in sums:
                sys.exit(f"{tag} has no {name} (or it isn't in SHA256SUMS.txt); not signing a partial release.")
            entries[platform] = (name, sizes[name], sums[name])
        text = signed_manifest(manifest_text(version, tag, entries), seed)
        path = os.path.join(tmp, "update.ini")
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        gh("release", "upload", tag, path, "--clobber")
    state = "draft" if info["isDraft"] else "published release"
    print(f"Signed update.ini uploaded to the {state} {tag}:\n")
    print(text)
    if info["isDraft"]:
        print("Players get it once the release is published.")


def sign_local(folder, version, key_path):
    seed = read_seed(key_path)
    entries = {}
    for platform, name in PACKAGES.items():
        path = os.path.join(folder, name)
        if os.path.isfile(path):
            entries[platform] = (name, os.path.getsize(path), sha256_file(path))
    if not entries:
        sys.exit(f"No packages in {folder}.")
    text = signed_manifest(manifest_text(version, "v" + version, entries), seed)
    out = os.path.join(folder, "update.ini")
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    print(f"Wrote {out} ({len(entries)} package(s)), public key {public_key(seed).hex()}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag", nargs="?", help="the draft release to sign, e.g. v1.1")
    ap.add_argument("--key", default=None, help="the signing key file")
    ap.add_argument("--new-key", nargs="?", const="", default=None, metavar="KEYFILE")
    ap.add_argument("--local", metavar="DIR")
    ap.add_argument("--version")
    ap.add_argument("--check", metavar="FILE")
    ap.add_argument("--public", help="public key (hex) for --check")
    args = ap.parse_args()
    key_path = args.key or default_key_path()

    if args.new_key is not None:
        new_key(args.new_key or key_path)
    elif args.check:
        pub = bytes.fromhex(args.public) if args.public else app_public_key()
        with open(args.check, "rb") as f:
            ok, message = check_manifest(f.read(), pub)
        print(message)
        sys.exit(0 if ok else 1)
    elif args.local:
        sign_local(args.local, args.version or app_version(), key_path)
    elif args.tag:
        sign_release(args.tag, key_path)
    else:
        ap.print_help()


if __name__ == "__main__":
    main()
