// Tests for the patch engine (no disc needed).
//
//   jai app/tests/engine_test.jai && app/tests/engine_test.exe
//
// The EDC/ECC and CRC reference values come from tokipatch/cd.py and zlib,
// so a pass means the Jai port computes exactly what the Python patcher does.

#import "Basic";
#import "String";
#import "File";
#import "Thread";
#import "Atomics";

#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #load "../src/platform/files_windows.jai";
} else {
    #import "POSIX";
    #load "../src/platform/files_posix.jai";
}
#load "../src/patch/patch.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

hex :: (v: u32) -> string { return tprint("%", formatInt(v, base = 16, minimum_digits = 8)); }

main :: () {
    // CRC32 (zlib).
    expect(crc32("123456789") == 0xcbf43926, "crc32 check value");
    a := repeat("Tokimeki ", 1000);
    b := repeat("Memorial ", 777);
    ab := join(a, b);
    expect(crc32(a) == 0xce5e3453 && crc32(b) == 0xa8b9825e, "crc32 of the two parts");
    expect(crc32(ab) == 0xefb2e7e5, "crc32 of the whole");
    expect(crc32_combine(crc32(a), crc32(b), b.count) == 0xefb2e7e5,
           tprint("crc32_combine gives %", hex(crc32_combine(crc32(a), crc32(b), b.count))));
    expect(crc32_combine(0, crc32(b), b.count) == crc32(b), "combine with an empty first part");

    // EDC/ECC of a synthetic Mode 2 Form 1 sector, as tokipatch.cd.regenerate_form1 makes it.
    sector: [SECTOR_SIZE] u8;
    sector[0] = 0;
    for 1..10  sector[it] = 0xFF;
    sector[12] = 0x00; sector[13] = 0x02; sector[14] = 0x16; sector[15] = 0x02;
    sector[18] = 8; sector[22] = 8;
    for i: 0..DATA_SIZE - 1  sector[DATA_OFFSET + i] = cast(u8) ((i * 7 + (i >> 3)) & 0xFF);
    expect(is_form1(sector.data), "is_form1");
    regenerate_form1(sector.data);
    edc := (cast(*u32) (sector.data + 0x818)).*;
    expect(edc == 0xba8ec568, tprint("EDC is %", hex(edc)));
    expect(crc32_update(0, sector.data + 0x81C, 276) == 0xadd88019, "ECC P/Q bytes");
    expect(crc32_update(0, sector.data, SECTOR_SIZE) == 0x5fded577, "whole sector");
    expect(sector[12] == 0x00 && sector[15] == 0x02, "header restored after ECC");

    // .cue parsing, same rules as tokipatch/__main__.parse_cue.
    cue := #string END
FILE "Game (Track 1).bin" BINARY
  TRACK 01 MODE2/2352
    INDEX 01 00:00:00
FILE "Game (Track 2).bin" BINARY
  TRACK 02 AUDIO
    INDEX 01 00:02:00
END
    info := parse_cue_text(cue);
    expect(info.files.count == 2, "two FILE lines");
    expect(info.data_file == "Game (Track 1).bin", tprint("data file is '%'", info.data_file));
    info2 := parse_cue_text("\xEF\xBB\xBFFILE track01.bin BINARY\r\n  TRACK 01 MODE2/2352\r\n");
    expect(info2.data_file == "track01.bin", "unquoted name, BOM, CRLF");
    info3 := parse_cue_text("FILE \"a.bin\" BINARY\n  TRACK 01 AUDIO\n");
    expect(info3.data_file == "", "no data track");

    // The built-in bundle parses and its tables are consistent.
    bundle, ok, error := parse_bundle(EMBEDDED_BUNDLE);
    expect(ok, tprint("embedded bundle: %", error));
    if ok {
        expect(bundle.sectors.count > 0, "bundle has sectors");
        expect(translation_problem(bundle, bundle) == "", "matching translation");
        candidate := bundle;
        header := bundle.header.*;
        candidate.header = *header;
        header.original_crc ^= 1;
        expect(translation_problem(candidate, bundle) != "", "translation for a different pressing");
        header.original_crc ^= 1;
        header.track_size += 1;
        expect(translation_problem(candidate, bundle) != "", "translation for a different track length");
        header.track_size -= 1;
        candidate.sectors.count = 0;
        expect(translation_problem(candidate, bundle) != "", "empty translation");
        total: s64 = 0;
        for bundle.runs  total += it.length;
        expect(total == bundle.header.data_size, "runs cover the data blob exactly");
    }

    // A corrupted bundle is rejected.
    broken := copy_string(EMBEDDED_BUNDLE);
    broken[100] ^= 1;
    _, ok2 := parse_bundle(broken);
    expect(!ok2, "corrupt bundle rejected");
    _, ok3 := parse_bundle(slice(EMBEDDED_BUNDLE, 0, 40));
    expect(!ok3, "truncated bundle rejected");

    // Every run stays inside a sector's 2048 user bytes (a guard after them must survive).
    if ok {
        user: [DATA_SIZE + 16] u8;
        for 0..15  user[DATA_SIZE + it] = 0xA5;
        for s: bundle.sectors  apply_runs(*bundle, s, user.data);
        guard_ok := true;
        for 0..15  if user[DATA_SIZE + it] != 0xA5  guard_ok = false;
        expect(guard_ok, "runs stay inside the sector");
    }

    // patch_one_sector (shared by the patcher and the native port's virtual disc).
    {
        make_sector :: (fill: u8) -> [SECTOR_SIZE] u8 {
            s: [SECTOR_SIZE] u8;
            for 1..10  s[it] = 0xFF;
            s[15] = 0x02; s[18] = 8; s[22] = 8;
            for i: 0..DATA_SIZE - 1  s[DATA_OFFSET + i] = cast(u8) ((fill + i) & 0xFF);
            regenerate_form1(s.data);
            return s;
        }
        new_bytes := "English";
        run := Bundle_Run.{offset = 100, length = cast(u16) new_bytes.count, data_off = 0};
        b: Bundle;
        b.runs.data = *run; b.runs.count = 1;
        b.data = new_bytes.data;

        target := make_sector(3);
        source := make_sector(40);
        entry := Bundle_Sector.{lba = 7, source = 7, first_run = 0, run_count = 1};
        entry.original_crc = crc32_update(0, target.data + DATA_OFFSET, DATA_SIZE);

        // Plain sector: runs applied, EDC/ECC regenerated.
        plain := target;
        expect(patch_one_sector(*b, entry, plain.data) == "", "plain sector patches");
        expect(memcmp(plain.data + DATA_OFFSET + 100, new_bytes.data, new_bytes.count) == 0, "run applied");
        expect(plain[DATA_OFFSET + 99] == target[DATA_OFFSET + 99], "bytes outside the run kept");
        check := plain;
        regenerate_form1(check.data);
        expect(memcmp(check.data, plain.data, SECTOR_SIZE) == 0, "EDC/ECC regenerated");

        // A sector that doesn't match the bundle is refused and left alone.
        other := make_sector(9);
        before := other;
        expect(patch_one_sector(*b, entry, other.data) != "", "mismatch refused");
        expect(memcmp(before.data, other.data, SECTOR_SIZE) == 0, "refused sector untouched");

        // A grown file's copy starts from its source, gets the subheader, then the runs.
        copy_entry := entry;
        copy_entry.source = 3;
        copy_entry.flags = SECTOR_COPY | SECTOR_SUBHEADER;
        copy_entry.source_crc = crc32_update(0, source.data + DATA_OFFSET, DATA_SIZE);
        copy_entry.subheader = .[0, 0, 0x89, 0];
        copied := target;
        expect(patch_one_sector(*b, copy_entry, copied.data, source.data) == "", "copy sector patches");
        expect(copied[DATA_OFFSET + 5] == source[DATA_OFFSET + 5], "copy starts from the source");
        expect(memcmp(copied.data + DATA_OFFSET + 100, new_bytes.data, new_bytes.count) == 0, "copy gets the runs");
        expect(copied[0x12] == 0x89 && copied[0x16] == 0x89, "subheader set in both copies");
        expect(patch_one_sector(*b, copy_entry, target.data, null) != "", "copy without its source refused");
    }

    // Shift-JIS as Windows decodes it (code page 932): a cue made on a
    // Japanese Windows, and the game's text. 0x8160 is CP932's ～ (U+FF5E),
    // where plain SHIFT_JIS would give 〜 (U+301C).
    sjis := "\x82\xc6\x82\xab\x82\xdf\x82\xab\x81\x60";
    expect(sjis_to_utf8(sjis) == "ときめき～", tprint("Shift-JIS decodes as code page 932 (got \"%\")", sjis_to_utf8(sjis)));
    // A cue's own text: on macOS and Linux UTF-8, else Shift-JIS. Windows
    // reads it in the system's ANSI code page (files_windows.jai), which is
    // 932 only on a Japanese Windows, so this holds only off Windows.
    #if OS != .WINDOWS  expect(os_ansi_to_utf8(sjis) == "ときめき～", "a Shift-JIS cue decodes");
    expect(os_ansi_to_utf8("Track 01.bin") == "Track 01.bin", "an ASCII cue stays as it is");

    if failures { print("% test(s) failed\n", failures); exit(1); }
    print("All engine tests passed.\n");
}

repeat :: (s: string, n: s64) -> string {
    b: String_Builder;
    for 1..n  append(*b, s);
    return builder_to_string(*b);
}
