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
#import "Windows";
#import "Windows_Utf8";

#load "../src/platform/files_windows.jai";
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

    if failures { print("% test(s) failed\n", failures); exit(1); }
    print("All engine tests passed.\n");
}

repeat :: (s: string, n: s64) -> string {
    b: String_Builder;
    for 1..n  append(*b, s);
    return builder_to_string(*b);
}
