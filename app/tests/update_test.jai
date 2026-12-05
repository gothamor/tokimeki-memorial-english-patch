// Tests for the updater's checks (app/src/update/): SHA-512, Ed25519
// against RFC 8032's vectors and signatures from tools/release/sign_update.py,
// refusing tampered and malleable signatures, the manifest's reading, and
// version comparison. The manifests here are signed with a test key, not
// the release key (whose private half is never in the repository).
//
//   jai app/tests/update_test.jai && app/tests/update_test.exe

#import "Basic";
#import "String";

#load "../src/update/ed25519.jai";
#load "../src/update/manifest.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

bytes :: (hex: string, $N: s64) -> [N] u8 {
    out: [N] u8;
    ok := hex_to_bytes(hex, out);
    assert(ok, "bad hex in a test");
    return out;
}

hex_of :: (data: [] u8) -> string {
    digits :: "0123456789abcdef";
    out := talloc_string(data.count * 2);
    for data { out[2 * it_index] = digits[it >> 4]; out[2 * it_index + 1] = digits[it & 15]; }
    return out;
}

message_of :: (hex: string) -> [] u8 {
    out := NewArray(hex.count / 2, u8,, temp);
    if out.count  hex_to_bytes(hex, out);
    return out;
}

verify :: (pub_hex: string, msg: [] u8, sig_hex: string) -> bool {
    return ed25519_verify(bytes(pub_hex, 32), msg, bytes(sig_hex, 64));
}

as_bytes :: (s: string) -> [] u8 {
    b: [] u8;
    b.data = s.data;
    b.count = s.count;
    return b;
}

TEST_KEY :: "2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12";   // seed 0x42 x 32
MANIFEST :: "# Tokimeki Memorial English Patch: what the app's updater installs.\n# Signed: changing any byte above the signature makes the app ignore it.\nformat=1\nversion=1.2\ntag=v1.2\nwindows-x64=TokimekiPatcher.exe 8578560 abababababababababababababababababababababababababababababababab\nlinux-x86_64=TokimekiPatcher-linux-x86_64.AppImage 5600000 cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd\nsignature=366b8390167eca51685e3ff1b86139a0dbe1028002887aa75debbae99dd95f389ee51f98e7b3d6456c906cf54f252757fffbbe96d7e99fca02bb8755c85fd70e\n";

main :: () {
    // SHA-512 (FIPS 180-4 examples: empty, "abc", and 1000 bytes: eight blocks).
    sha :: (data: [] u8) -> string {
        s: Sha512;
        sha512_init(*s);
        // In uneven pieces, to cross block boundaries in update.
        i := 0;
        step := 1;
        while i < data.count {
            n := min(step, data.count - i);
            sha512_update(*s, data.data + i, n);
            i += n;
            step = step * 3 + 1;
        }
        d := sha512_final(*s);
        return hex_of(d);
    }
    expect(sha(.[]) == "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e", "SHA-512 of nothing");
    expect(sha(as_bytes("abc")) == "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f", "SHA-512 of abc");
    thousand := NewArray(1000, u8,, temp);
    for * thousand  it.* = #char "a";
    expect(sha(thousand) == "67ba5535a46e3f86dbfbed8cbbaf0125c76ed549ff8b0b9e03e0c88cf90fa634fa7b12b47d77b694de488ace8d9a65967dc96df599727d3292a8d9d447709c97", "SHA-512 of 1000 a's");

    // Ed25519: RFC 8032 7.1, tests 1-3.
    expect(verify("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", .[],
                  "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"), "RFC 8032 test 1");
    expect(verify("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", message_of("72"),
                  "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"), "RFC 8032 test 2");
    expect(verify("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", message_of("af82"),
                  "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"), "RFC 8032 test 3");
    // A 1000-byte message signed by sign_update.py (seed 00 01 .. 1f).
    long := NewArray(1000, u8,, temp);
    for * long  it.* = cast,trunc(u8) (it_index * 7 + 3);
    LONG_PUB :: "03a107bff3ce10be1d70dd18e74bc09967e4d6309ba50d5f1ddc8664125531b8";
    LONG_SIG :: "57f3ec07f8bbd550466b91c7aac979a19ac84a090cc067df8a713a7504a8925c33aab66751857c528b2ec9db03cb2e558325ad1c329cf30876fb895399baac07";
    expect(verify(LONG_PUB, long, LONG_SIG), "a long message from sign_update.py");

    // Refused: another message, a flipped bit anywhere in the signature or
    // the key, and S + L (the same point, a second signature: malleability).
    long[500] ^= 1;
    expect(!verify(LONG_PUB, long, LONG_SIG), "a changed message");
    long[500] ^= 1;
    for bit: u8.[0, 7] for at: s64.[0, 31, 32, 63] {
        sig := bytes(LONG_SIG, 64);
        sig[at] ^= cast(u8) (1 << bit);
        expect(!ed25519_verify(bytes(LONG_PUB, 32), long, sig), tprint("a flipped bit % of signature byte %", bit, at));
    }
    pub := bytes(LONG_PUB, 32);
    pub[3] ^= 0x10;
    expect(!ed25519_verify(pub, long, bytes(LONG_SIG, 64)), "another key");
    {
        L :: u8.[0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
                 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10];
        sig := bytes(LONG_SIG, 64);
        carry: s64 = 0;
        for i: 0..31 {
            v := (cast(s64) sig[32 + i]) + (cast(s64) L[i]) + carry;
            sig[32 + i] = cast,trunc(u8) v;
            carry = v >> 8;
        }
        expect(!ed25519_verify(bytes(LONG_PUB, 32), long, sig), "S + L refused");
    }

    // The manifest.
    m, error := update_read_manifest(MANIFEST, TEST_KEY, "windows-x64");
    expect(error == "", tprint("a good manifest: %", error));
    expect(m.version == "1.2" && m.tag == "v1.2", "its version and tag");
    expect(m.file == "TokimekiPatcher.exe" && m.size == 8578560 && m.sha256.count == 64 && m.sha256[0] == #char "a", "its Windows package");
    m, error = update_read_manifest(MANIFEST, TEST_KEY, "linux-x86_64");
    expect(error == "" && m.file == "TokimekiPatcher-linux-x86_64.AppImage" && m.size == 5600000, "its Linux package");
    m, error = update_read_manifest(MANIFEST, TEST_KEY, "macos-arm64");
    expect(error == "" && m.file == "" && m.version == "1.2", "no package for this system: no file, no error");
    // CRLF line ends (a download through something that changed them) break the signature.
    crlf := replace(MANIFEST, "\n", "\r\n");
    _, error = update_read_manifest(crlf, TEST_KEY, "windows-x64");
    expect(error != "", "CRLF refused");

    // Any change above the signature is refused.
    for string.["version=1.2", "8578560", "TokimekiPatcher.exe", "format=1"] {
        changed := copy_string(MANIFEST,, temp);
        i := find_index_from_left(changed, it);
        changed[i + it.count - 1] ^= 1;
        _, error = update_read_manifest(changed, TEST_KEY, "windows-x64");
        expect(error != "", tprint("a change in % refused", it));
    }
    // A line added after the signature isn't read: the signed part ends there.
    tail := tprint("%windows-x64=Evil.exe 1 %\n", MANIFEST, MANIFEST.count);
    _, error = update_read_manifest(tail, TEST_KEY, "windows-x64");
    expect(error != "", "text after the signature refused");
    _, error = update_read_manifest(MANIFEST, "77cbda55d6e2187275edb681e9a7cd2ef2c2f84f9251f3d59d6c6d65bc325676", "windows-x64");
    expect(error != "", "the test manifest isn't accepted with the release key");
    _, error = update_read_manifest("format=1\nversion=9.9\n", TEST_KEY, "windows-x64");
    expect(error != "", "unsigned refused");

    // Versions.
    expect(update_version_newer("1.1", "1.0"), "1.1 > 1.0");
    expect(update_version_newer("1.10", "1.9"), "1.10 > 1.9");
    expect(update_version_newer("2", "1.9.9"), "2 > 1.9.9");
    expect(update_version_newer("1.0.1", "1.0"), "1.0.1 > 1.0");
    expect(!update_version_newer("1.0", "1.0"), "1.0 = 1.0");
    expect(!update_version_newer("1.0", "1.0.0"), "1.0 = 1.0.0");
    expect(!update_version_newer("0.9", "1.0"), "0.9 < 1.0");

    // Names that may go into a URL or a file name.
    expect(update_safe_name("TokimekiPatcher-macos-arm64.zip") && update_safe_name("v1.2"), "safe names");
    expect(!update_safe_name("../x") && !update_safe_name("a/b") && !update_safe_name("a b") && !update_safe_name("") && !update_safe_name(".hidden"), "unsafe names");

    if failures { print("% failure(s)\n", failures); exit(1); }
    print("update_test: all passed\n");
}
