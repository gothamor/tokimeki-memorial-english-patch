// Tests for the updater's manifest (app/src/update/manifest.jai): reading
// update.ini as tools/release/make_update_ini.py writes it, refusing a
// damaged one, and version comparison.
//
//   jai app/tests/update_test.jai && app/tests/update_test.exe

#import "Basic";
#import "String";

#load "../src/update/manifest.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

// As make_update_ini.py writes it.
MANIFEST :: "# Tokimeki Memorial English Patch: what the app's updater installs.\nformat=1\nversion=1.2\ntag=v1.2\nwindows-x64=TokimekiPatcher.exe 8578560 abababababababababababababababababababababababababababababababab\nlinux-x86_64=TokimekiPatcher-linux-x86_64.AppImage 5600000 CDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCDCD\n";

main :: () {
    m, error := update_read_manifest(MANIFEST, "windows-x64");
    expect(error == "", tprint("a good manifest: %", error));
    expect(m.version == "1.2" && m.tag == "v1.2", "its version and tag");
    expect(m.file == "TokimekiPatcher.exe" && m.size == 8578560 && m.sha256.count == 64 && m.sha256[0] == #char "a", "its Windows package");
    m, error = update_read_manifest(MANIFEST, "linux-x86_64");
    expect(error == "" && m.file == "TokimekiPatcher-linux-x86_64.AppImage" && m.size == 5600000, "its Linux package");
    expect(m.sha256[0] == #char "c", "the checksum in lower case");
    m, error = update_read_manifest(MANIFEST, "macos-arm64");
    expect(error == "" && m.file == "" && m.version == "1.2", "no package for this system: no file, no error");
    m, error = update_read_manifest(replace(MANIFEST, "\n", "\r\n"), "windows-x64");
    expect(error == "" && m.size == 8578560, "CRLF line ends read the same");

    // Damaged or unexpected ones are refused.
    refused :: (text: string, what: string, loc := #caller_location) {
        _, error := update_read_manifest(text, "windows-x64");
        expect(error != "", what, loc);
    }
    refused(replace(MANIFEST, "format=1", "format=2"), "a newer format");
    refused(replace(MANIFEST, "format=1\n", ""), "no format");
    refused("", "empty");
    refused("<!DOCTYPE html><html>Not Found</html>", "a web page");
    refused(replace(MANIFEST, "TokimekiPatcher.exe 8578560", "../TokimekiPatcher.exe 8578560"), "a path in the file name");
    refused(replace(MANIFEST, "tag=v1.2", "tag=v1.2/../x"), "a path in the tag");
    refused(replace(MANIFEST, " 8578560 ", " -5 "), "a negative size");
    refused(replace(MANIFEST, " 8578560 ", " big "), "a size that isn't a number");
    refused(replace(MANIFEST, " abab", " zzab"), "a checksum that isn't hex");
    refused(replace(MANIFEST, "abababababababababababababababababababababababababababababababab", "abab"), "a short checksum");
    refused(replace(MANIFEST, "TokimekiPatcher.exe 8578560", "TokimekiPatcher.exe extra 8578560"), "four fields");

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
