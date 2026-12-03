// Tests for the Save Viewer's parser (app/src/saves/tokisave.jai), on a
// card built here (no game data). With the test cards of .emu/memcard_backup
// present (never committed), it also checks what game-internals §15 says
// about them.
//
//   jai app/tests/save_test.jai && app/tests/save_test.exe

#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";

#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #load "../src/platform/files_windows.jai";
} else {
    #import "POSIX";
    #load "../src/platform/files_posix.jai";
}
#load "../../native/src/hle/card_image.jai";
#load "../src/saves/tokisave.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

put16 :: (p: *u8, v: u16) { p[0] = cast,trunc(u8) v; p[1] = cast,trunc(u8) (v >> 8); }
put32 :: (p: *u8, v: u32) { put16(p, cast,trunc(u16) v); put16(p + 2, cast,trunc(u16) (v >> 16)); }

// A directory frame for a one-block file in block `n`.
add_file :: (image: [] u8, n: s64, name: string) {
    f := image.data + n * FRAME_SIZE;
    memset(f, 0, FRAME_SIZE);
    f[0] = 0x51;
    put32(f + 4, 8192);
    put16(f + 8, 0xFFFF);
    memcpy(f + 10, name.data, name.count);
    x: u8 = 0;
    for 0..126  x ^= f[it];
    f[127] = x;
}

// The payload's checksum, in both copies.
seal :: (block: *u8) {
    for c: 0..1 {
        p := block + SAVE_PAYLOAD + c * SAVE_PAYLOAD_SIZE;
        if c == 1  memcpy(p, block + SAVE_PAYLOAD, SAVE_PAYLOAD_SIZE);
        sum: u32 = 0;
        for i: 4..SAVE_PAYLOAD_SIZE - 1  sum += p[i];
        put32(p, sum);
    }
}

main :: () {
    card: Memory_Card;
    format_card(*card);
    image := card.data;

    // Album 1 in block 1.
    add_file(image, 1, "BISLPS-000651");
    b := image.data + 1 * 8192;
    b[0] = #char "S"; b[1] = #char "C"; b[2] = 0x13; b[3] = 1;
    title := "\x82\xc6\x82\xab\x82\xdf\x82\xab\x81\x40\x81\x40";   // ときめき and two full-width spaces
    memcpy(b + 4, title.data, title.count);
    put16(b + 0x60 + 2, 0x7C1F);                                   // colour 1: magenta
    b[0x80] = 0x10;                                                // pixel 0 clear, pixel 1 colour 1
    p := b + SAVE_PAYLOAD;
    p[5] = 95; p[6] = 4; p[7] = 23; p[8] = 6;                      // Sunday 95/4/23
    put16(p + 0x0A, 19);
    name := "\x82\xdc";                                            // ま
    memcpy(p + 0x09C, name.data, name.count);
    memcpy(p + 0x0A4, name.data, name.count);
    memcpy(p + 0x0AC, name.data, name.count);
    put16(p + 0x0BC, 0xB000);                                      // club 11: None
    put32(p + 0x0C0, (1 << 9) | (17 << 4) | 2);                    // February 17, blood type A
    put32(p + 0x0C4, 0x0062C000);                                  // Health 98.75
    put32(p + 0x0C4 + 8 * 4, 0x000D8000);                          // Stress 13.5
    r := p + 0x108;                                                // Shiori's record
    put16(r + 0x02, 25);
    put16(r + 0x06, 0xFFFD);                                        // -3
    put32(r + 0x0C, 0x0070_1002);                                  // club 7, warning, met
    put32(r + 0x10, (3 << 4) | 3);                                 // March 3
    p[0x488 + 2] = 1;                                              // an ending with Yuina
    seal(b);

    // The system file in block 2, its copy 0 damaged.
    add_file(image, 2, "BISLPS-000650");
    s := image.data + 2 * 8192;
    s[0] = #char "S"; s[1] = #char "C"; s[2] = 0x11; s[3] = 1;
    q := s + SAVE_PAYLOAD;
    q[0x04 + 1] = 1;
    q[0x14 + 0] = 1;
    q[0x26] = 1;
    q[0x856 + 1] = 95; q[0x866 + 1] = 4; q[0x876 + 1] = 23;
    memcpy(q + 0x886 + 8, name.data, name.count);
    q[0xA86 + 1] = 11;
    seal(s);
    q[100] ^= 0xFF;

    // Another game's save.
    add_file(image, 3, "BESLES-01234XYZ");

    info := card_info_from_image(image);
    expect(info.saves.count == 3, tprint("% saves", info.saves.count));
    expect(info.used == 3 && info.bad_frames == 0, tprint("used %, bad frames %", info.used, info.bad_frames));
    album := *info.saves[0];
    expect(album.tokimeki && album.album == 1, "album 1");
    expect(album.title == "ときめき", tprint("title \"%\"", album.title));
    expect(album.frames == 3, "three icon frames");
    expect(album.icon[0][0] == 0 && album.icon[0][1] == 1, "icon pixels, low nibble first");
    r8, g8, b8, a8 := save_icon_color(album, 1);
    expect(r8 == 255 && g8 == 0 && b8 == 255 && a8 == 255, "BGR555 magenta");
    _, _, _, a0 := save_icon_color(album, 0);
    expect(a0 == 0, "colour 0 is clear");
    expect(album.good == 0 && album.copy_ok[0] && album.copy_ok[1], "both copies good");

    a := save_album(album.payload);
    expect(a.date.year == 95 && a.date.month == 4 && a.date.day == 23 && a.date.weekday == 6, "date");
    expect(save_date_text(a.date) == "Sun 4/23/1995", save_date_text(a.date));
    expect(save_school_year(a.date) == 1, "1st year");
    expect(a.days == 19, "day count");
    expect(a.family == "ま" && a.given == "ま" && a.nickname == "ま", "names");
    expect(a.club == 11 && save_club_name(a.club) == "None", "club");
    expect(a.birthday.month == 2 && a.birthday.day == 17 && a.birthday.blood == 0, "birthday, blood type A");
    expect(a.stats[0] == 98.75 && a.stats[8] == 13.5, tprint("stats % %", a.stats[0], a.stats[8]));
    sh := a.people[0];
    expect(sh.heart == 25 && sh.affection == -3, "Shiori's scores (signed)");
    expect(sh.met && sh.warning && sh.club == 7, "Shiori's flags and club");
    expect(sh.birthday.month == 3 && sh.birthday.day == 3 && sh.birthday.blood == -1, "Shiori's birthday, no blood type");
    expect(!a.people[1].met, "Mio not met");
    expect(a.endings[2] && !a.endings[0], "endings");

    sys := *info.saves[1];
    expect(sys.tokimeki && sys.album == 0, "the system file");
    expect(!sys.copy_ok[0] && sys.copy_ok[1] && sys.good == 1, "copy 0 damaged, copy 1 used");
    st := save_system(sys.payload);
    expect(st.current == 1 && st.clears[0] && st.albums[1].state == 1, "system state");
    expect(st.albums[1].date.month == 4 && st.albums[1].family == "ま" && st.albums[1].club == 11, "album summary");

    other := *info.saves[2];
    expect(!other.tokimeki && other.good == -1 && !other.has_header, "another game's file");

    // The other blood types: stored (index + 1) & 3.
    for i: 0..3  expect(save_album_blood(cast(u32) ((i + 1) & 3)) == i, tprint("blood %", i));

    save_album_free(*a);
    save_system_free(*st);
    card_info_free(*info);

    // The real test cards, when they're here.
    dev_check_cards();

    if failures  { print("% FAILED\n", failures); exit(1); }
    print("All save tests passed.\n");
}

save_album_blood :: (bits: u32) -> s64 {
    p := NewArray(SAVE_PAYLOAD_SIZE, u8,, temp);
    put32(p.data + 0x0C0, (bits << 9) | (1 << 4) | 1);
    a := save_album(p);
    defer save_album_free(*a);
    return a.birthday.blood;
}

dev_check_cards :: () {
    dir := tprint("%/../../.emu/memcard_backup", #filepath);
    if os_path_kind(dir) != .DIRECTORY  return;
    files: [..] string;
    visit_files(dir, false, *files, (info: *File_Visit_Info, files: *[..] string) {
        if ends_with(info.short_name, ".mcd")  array_add(files, copy_string(info.full_name));
    });
    for path: files {
        info, ok := card_info_from_file(path);
        expect(ok, path);
        if !ok  continue;
        for * info.saves {
            if !it.tokimeki  continue;
            expect(it.copy_ok[0] && it.copy_ok[1], tprint("% %: both copies", path_filename(path), it.name));
            if it.album == 0 {
                st := save_system(it.payload);
                expect(st.current == 1 && st.albums[1].state == 1, "the system file names album 1");
                save_system_free(*st);
                continue;
            }
            a := save_album(it.payload);
            print("%: % %, %, club %, Health %, Looks %, Shiori affection % met %\n", path_filename(path), it.title,
                  save_date_text(a.date), save_player_name(*a), save_club_name(a.club), a.stats[0], a.stats[6],
                  a.people[0].affection, a.people[0].met);
            expect(a.date.year == 95 && a.date.month == 4, "an April 1995 save");
            expect(a.people[0].met && a.people[12].met, "Shiori and Ijuin met in the prologue");
            if a.date.day == 23 {
                expect(a.people[0].affection == 48 && a.people[0].heart == 25, "Shiori 48 / 25 on 4/23");
                expect(a.people[1].club == 1 && a.people[2].club == 3, "Mio Drama, Yuina Computer");
                expect(a.birthday.month == 1 && a.birthday.day == 1 && a.birthday.blood == 0, "the player's 1/1, A");
            }
            save_album_free(*a);
        }
        card_info_free(*info);
    }
}
