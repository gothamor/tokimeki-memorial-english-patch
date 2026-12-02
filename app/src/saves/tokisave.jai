// Tokimeki Memorial's saves on a memory card, read for the desktop's Save
// Viewer (game-internals §15). Read-only: nothing here writes a card.
//
// A card image (128 KB, as card_image_from_file gives it) has 15 directory
// frames and 15 blocks of 8 KB. The game's saves are one block each:
// BISLPS-00065N is album N, BISLPS-000650 the system file. Each block
// holds the standard header (title, icon) and two copies of a 0xF00-byte
// payload with a byte-sum checksum; the game loads the first good copy.

SAVE_PRODUCT      :: "BISLPS-00065";
SAVE_BLOCK        :: 8192;
SAVE_PAYLOAD      :: 0x200;     // copy 0; copy 1 follows at +0xF00
SAVE_PAYLOAD_SIZE :: 0xF00;
SAVE_GIRLS        :: 13;        // the girls an ending can be with (records 0-12)
SAVE_RECORDS      :: 16;        // character records in an album

SAVE_STAT_NAMES :: string.["Health", "Literature", "Science", "Art", "Sports", "Trivia", "Looks", "Guts", "Stress"];
SAVE_CLUB_NAMES :: string.["Literature", "Drama", "Science", "Computer", "Art", "Band", "Baseball", "Soccer", "Tennis", "Swimming", "Basketball", "None"];
// The character records' order (the short-name table 0x800B35F4).
SAVE_PEOPLE :: string.["Shiori Fujisaki", "Mio Kisaragi", "Yuina Himoo", "Ayako Katagiri", "Saki Nijino", "Yukari Koshiki",
                       "Nozomi Kiyokawa", "Mira Kagami", "Yuko Asahina", "Megumi Mikihara", "Yumi Saotome", "Miharu Tatebayashi",
                       "Rei Ijuin", "Yoshio Saotome", "Sotoi", "Yumi (2)"];
SAVE_BLOOD :: string.["A", "B", "AB", "O"];
SAVE_WEEKDAYS :: string.["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

Card_Save :: struct {
    frame:     s64;            // its directory frame = its first block (1-15)
    blocks:    s64;
    name:      string;         // heap: the file name on the card
    title:     string;         // heap: the header's title, as UTF-8
    has_header: bool;          // the block starts with "SC"
    frames:    s64;            // icon frames (0-3)
    clut:      [16] u16;       // the icon's colours, BGR555 (0 = clear)
    icon:      [3] [256] u8;   // the icon's pixels, colour indices

    tokimeki:  bool;           // one of the game's files
    album:     s64;            // its album number; 0 = the system file
    copy_ok:   [2] bool;       // each payload copy's checksum
    good:      s64 = -1;       // the copy the game would load (-1: none)
    payload:   [] u8;          // that copy (a view into the card image)
}

Card_Info :: struct {
    image:     [] u8;          // heap: the card image
    saves:     [..] Card_Save;
    used:      s64;            // blocks in use
    bad_frames: s64;           // directory frames whose checksum is wrong
}

Save_Date :: struct { year, month, day, weekday: s64; }

Save_Birthday :: struct { month, day: s64; blood: s64 = -1; }   // blood: index into SAVE_BLOOD

Save_Person :: struct {
    affection: s64;            // s16 +0x06: the base of score A
    heart:     s64;            // s16 +0x02: the base of score B
    met:       bool;           // flags bit 1
    warning:   bool;           // flags bit 12: Yoshio will warn about her
    club:      s64;            // bits 20-23
    birthday:  Save_Birthday;
}

Save_Album :: struct {
    date:      Save_Date;
    days:      s64;            // days since 95/4/4
    full_name, family, given, nickname: string;   // heap, UTF-8
    club:      s64;
    birthday:  Save_Birthday;
    stats:     [9] float;
    people:    [SAVE_RECORDS] Save_Person;
    endings:   [SAVE_GIRLS] bool;  // the in-game Load panel's "Cleared"
    menu_mode: s64;
}

Save_Summary :: struct {
    state:     u8;             // 0 empty, 0xFF damaged, else in use
    date:      Save_Date;
    family, given, nickname: string;   // heap
    club:      s64;
}

Save_System :: struct {
    current:   s64;            // the album played last
    clears:    [SAVE_GIRLS] bool;
    albums:    [16] Save_Summary;   // by album number (0 unused)
}

// --- The card ---

card_info_from_file :: (path: string) -> Card_Info, ok: bool, why: string {
    info: Card_Info;
    data, ok := read_entire_file(path, log_errors = false);
    if !ok  return info, false, "Can't read the file.";
    defer free(data);
    image, why := card_image_from_file(cast([] u8) data);
    if !image.count  return info, false, tprint("It isn't a memory card (%).", why);
    info = card_info_from_image(image);
    return info, true, "";
}

// Takes ownership of `image`.
card_info_from_image :: (image: [] u8) -> Card_Info {
    info: Card_Info;
    info.image = image;
    if image.count < CARD_SIZE  return info;
    for n: 1..15 {
        f := image.data + n * FRAME_SIZE;
        x: u8 = 0;
        for 0..126  x ^= f[it];
        if x != f[127]  info.bad_frames += 1;
        state := f[0];
        if state == 0x51 || state == 0x52 || state == 0x53  info.used += 1;
        if state != 0x51  continue;

        s: Card_Save;
        s.frame = n;
        size := cast(s64) (cast(*u32) (f + 4)).*;
        s.blocks = max(1, (size + SAVE_BLOCK - 1) / SAVE_BLOCK);
        len := 0;
        while len < 20 && f[10 + len]  len += 1;
        s.name = copy_string(string.{len, f + 10});

        block := array_view(image, n * SAVE_BLOCK, SAVE_BLOCK);
        if block[0] == #char "S" && block[1] == #char "C" {
            s.has_header = true;
            s.frames = clamp(cast(s64) (block[2] & 0x0F), 0, 3);
            tl := 0;
            while tl < 64 && block[4 + tl]  tl += 1;
            s.title = copy_string(trim_wide(sjis_to_utf8(string.{tl, block.data + 4})));
            for i: 0..15  s.clut[i] = (cast(*u16) (block.data + 0x60 + 2 * i)).*;
            for fr: 0..s.frames - 1 {
                src := block.data + 0x80 + fr * 0x80;
                for p: 0..127 {
                    s.icon[fr][2 * p]     = src[p] & 0x0F;
                    s.icon[fr][2 * p + 1] = src[p] >> 4;
                }
            }
        }
        if begins_with(s.name, SAVE_PRODUCT) {
            digits := slice(s.name, SAVE_PRODUCT.count, s.name.count - SAVE_PRODUCT.count);
            number, ok, rest := string_to_int(digits);
            if digits.count && ok && !rest.count && number >= 0 && number <= 15 {
                s.tokimeki = true;
                s.album = number;
                for c: 0..1 {
                    p := array_view(block, SAVE_PAYLOAD + c * SAVE_PAYLOAD_SIZE, SAVE_PAYLOAD_SIZE);
                    s.copy_ok[c] = save_copy_valid(p);
                    if s.copy_ok[c] && s.good < 0 { s.good = c; s.payload = p; }
                }
            }
        }
        array_add(*info.saves, s);
    }
    return info;
}

card_info_free :: (info: *Card_Info) {
    for info.saves { free(it.name); free(it.title); }
    array_free(info.saves);
    free(info.image.data);
    info.* = .{};
}

// What the loader (0x80055A38) accepts: the word at the start is the byte
// sum of the rest, and the rest isn't all zero.
save_copy_valid :: (p: [] u8) -> bool {
    if p.count < SAVE_PAYLOAD_SIZE  return false;
    sum: u32 = 0;
    nonzero := false;
    for i: 4..SAVE_PAYLOAD_SIZE - 1 { sum += p[i]; if p[i]  nonzero = true; }
    return nonzero && sum == (cast(*u32) p.data).*;
}

// An icon pixel as a colour (alpha 0 where the PlayStation draws nothing).
save_icon_color :: (s: *Card_Save, index: u8) -> r: u8, g: u8, b: u8, a: u8 {
    c := s.clut[index & 15];
    if c == 0  return 0, 0, 0, 0;
    five :: (v: u16) -> u8 { return cast(u8) ((v & 31) * 255 / 31); }
    return five(c), five(c >> 5), five(c >> 10), 255;
}

// --- An album ---

save_album :: (p: [] u8) -> Save_Album {
    a: Save_Album;
    if p.count < SAVE_PAYLOAD_SIZE  return a;
    a.date = save_date(p[5], p[6], p[7], p[8]);
    a.days = cast(s64) u16_at(p, 0x0A);
    // The player: RAM 0x800E6344 at payload +0x08C.
    a.full_name = save_text(p, 0x08C, 16);
    a.family    = save_text(p, 0x09C, 8);
    a.given     = save_text(p, 0x0A4, 8);
    a.nickname  = save_text(p, 0x0AC, 16);
    a.club      = cast(s64) (u16_at(p, 0x0BC) >> 12);
    a.birthday  = save_birthday(u32_at(p, 0x0C0));
    for i: 0..8  a.stats[i] = cast(float) u32_at(p, 0x0C4 + 4 * i) / 65536.0;
    // The character records: RAM 0x800E643C + 0x38 g at payload +0x108.
    for g: 0..SAVE_RECORDS - 1 {
        r := 0x108 + 0x38 * g;
        c := *a.people[g];
        c.heart     = cast(s64) cast,no_check(s16) u16_at(p, r + 0x02);
        c.affection = cast(s64) cast,no_check(s16) u16_at(p, r + 0x06);
        flags := u32_at(p, r + 0x0C);
        c.met     = (flags & 0x2) != 0;
        c.warning = (flags & 0x1000) != 0;
        c.club    = cast(s64) ((flags >> 20) & 0xF);
        c.birthday = save_birthday(u32_at(p, r + 0x10), with_blood = false);
    }
    for g: 0..SAVE_GIRLS - 1  a.endings[g] = p[0x488 + g] != 0;
    a.menu_mode = cast(s64) p[0xE1E];
    return a;
}

save_album_free :: (a: *Save_Album) {
    free(a.full_name); free(a.family); free(a.given); free(a.nickname);
    a.* = .{};
}

// --- The system file ---

save_system :: (p: [] u8) -> Save_System {
    s: Save_System;
    if p.count < SAVE_PAYLOAD_SIZE  return s;
    for g: 0..SAVE_GIRLS - 1  s.clears[g] = p[0x14 + g] != 0;
    s.current = cast(s64) p[0x26];
    for n: 1..15 {
        a := *s.albums[n];
        a.state = p[0x04 + n];
        a.date = save_date(p[0x856 + n], p[0x866 + n], p[0x876 + n], 255);
        a.family   = save_text(p, 0x886 + 8 * n, 8);
        a.given    = save_text(p, 0x906 + 8 * n, 8);
        a.nickname = save_text(p, 0x986 + 16 * n, 16);
        a.club     = cast(s64) p[0xA86 + n];
    }
    return s;
}

save_system_free :: (s: *Save_System) {
    for * s.albums { free(it.family); free(it.given); free(it.nickname); }
    s.* = .{};
}

// --- Reading it out ---

save_date_text :: (d: Save_Date) -> string {
    if d.year == 0  return "";
    year := 1900 + d.year;
    if d.weekday >= 0 && d.weekday < 7  return tprint("% %/%/%", SAVE_WEEKDAYS[d.weekday], d.month, d.day, year);
    return tprint("%/%/%", d.month, d.day, year);
}

// 1st, 2nd or 3rd year: the school year starts in April 1995.
save_school_year :: (d: Save_Date) -> s64 {
    y := d.year - 95 - (ifx d.month < 4 then 1 else 0) + 1;
    return clamp(y, 1, 3);
}

save_ordinal :: (n: s64) -> string {
    if n == 1  return "1st";
    if n == 2  return "2nd";
    if n == 3  return "3rd";
    return tprint("%th", n);
}

save_club_name :: (club: s64) -> string {
    if club >= 0 && club < SAVE_CLUB_NAMES.count  return SAVE_CLUB_NAMES[club];
    return tprint("(%)", club);
}

save_birthday_text :: (b: Save_Birthday) -> string {
    if b.month < 1 || b.month > 12 || b.day < 1  return "";
    MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    return tprint("% %", MONTHS[b.month - 1], b.day);
}

save_player_name :: (a: *Save_Album) -> string {
    if a.family.count || a.given.count  return tprint("% %", a.given, a.family);
    return a.full_name;
}

#scope_file

u16_at :: (p: [] u8, at: s64) -> u16 { lo: u16 = p[at]; hi: u16 = p[at + 1]; return lo | (hi << 8); }
u32_at :: (p: [] u8, at: s64) -> u32 { lo: u32 = u16_at(p, at); hi: u32 = u16_at(p, at + 2); return lo | (hi << 16); }

save_date :: (year: u8, month: u8, day: u8, weekday: u8) -> Save_Date {
    if year == 0 || month < 1 || month > 12 || day < 1 || day > 31  return .{};
    return .{year = year, month = month, day = day, weekday = ifx weekday < 7 then cast(s64) weekday else -1};
}

// Month in bits 0-3, day in 4-8, blood type in 9-10 as (index + 1) & 3
// (NAME_ENT 0x80138E0C writes it, 0x8013E770 reads it).
save_birthday :: (v: u32, with_blood := true) -> Save_Birthday {
    b: Save_Birthday;
    b.month = cast(s64) (v & 0xF);
    b.day   = cast(s64) ((v >> 4) & 0x1F);
    if with_blood  b.blood = cast(s64) (((v >> 9) + 3) & 3);
    return b;
}

// Shift-JIS text up to its NUL, at most `size` bytes, as UTF-8 (heap).
save_text :: (p: [] u8, at: s64, size: s64) -> string {
    n := 0;
    while n < size && p[at + n]  n += 1;
    return copy_string(trim_wide(sjis_to_utf8(string.{n, p.data + at})));
}

// Trims ASCII and full-width (U+3000) spaces: titles are padded with them.
trim_wide :: (s: string) -> string {
    t := trim(s);
    while true {
        if begins_with(t, "　")     t = trim(slice(t, 3, t.count - 3));
        else if ends_with(t, "　")  t = trim(slice(t, 0, t.count - 3));
        else break;
    }
    return t;
}
