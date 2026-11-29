// Memory cards, natively. The game uses the BIOS card functions directly
// (game-internals §13): InitCard, StartCard, _bu_init, _card_info,
// _card_async_load_directory, and files on "bu00:" (FileOpen/Read/Write).
// Results come back as SwCARD events (class 0xF4000001), which the game
// opens in polled mode at 0x80053838 and checks with TestEvent.
//
// A card is the standard 128 KB image (the format DuckStation's .mcd files
// use): frame 0 "MC", 15 directory frames, 15 blocks of 8 KB. Each slot's
// card is a file (`tkn play`: %APPDATA%\TokimekiNative\saves\card1.mcd,
// card2.mcd only if it exists), read at start and written back a moment
// after the game changes it, through a temporary file so a crash can't
// leave half a card. `tkn import-card` copies a DuckStation (or other raw,
// .mcr, .gme) card in. Without a saves folder (`tkn run`) the cards live
// only in memory.

SWCARD :: 0xF400_0001;
HWCARD :: 0xF000_0011;
EVSP_IOE    :: 0x0004;
EVSP_ERROR  :: 0x8000;
EVSP_TIMOUT :: 0x0100;
EVSP_NEW    :: 0x2000;

CARD_SIZE  :: 128 * 1024;
FRAME_SIZE :: 128;

Memory_Card :: struct {
    present: bool;
    data:    [] u8;
    dirty:   bool;   // changed since loaded or saved
    changed_frame: u32;   // the frame of the last change
    path:    string;      // the card file ("" = memory only)
}

Memcards :: struct {
    slots: [2] Memory_Card;
    auto_format: bool;
    saves_dir: string;    // "" = no files
}

CARD_WRITE_DELAY :: 30;   // frames without further changes before a card is written

// An empty, formatted card (psx-spx "Memory Card Data Format").
format_card :: (card: *Memory_Card) {
    if !card.data.count  card.data = NewArray(CARD_SIZE, u8);
    memset(card.data.data, 0, CARD_SIZE);
    frame :: (n: s64) -> *u8 #expand { return card.data.data + n * FRAME_SIZE; }
    checksum :: (f: *u8) { x: u8 = 0; for 0..126  x ^= f[it]; f[127] = x; }
    f := frame(0);
    f[0] = #char "M"; f[1] = #char "C";
    checksum(f);
    for n: 1..15 {
        f = frame(n);
        f[0] = 0xA0;                    // free, never used
        f[8] = 0xFF; f[9] = 0xFF;       // no next block
        checksum(f);
    }
    for n: 16..35 {                     // the broken-sector list: none
        f = frame(n);
        (cast(*u32) f).* = 0xFFFF_FFFF;
        f[8] = 0xFF; f[9] = 0xFF;
        checksum(f);
    }
    f = frame(63);                      // the header frame again, at the end of the directory block
    f[0] = #char "M"; f[1] = #char "C";
    checksum(f);
    card.present = true;
}

memcards_init :: () -> bool, string {
    m := *runtime.memcards;
    m.slots[1].present = false;
    if !m.saves_dir {
        format_card(*m.slots[0]);
        return true, "";
    }
    if !make_directory_if_it_does_not_exist(m.saves_dir, recursive = true)  return false, tprint("Can't create the saves folder %", m.saves_dir);
    for k: 0..1 {
        c := *m.slots[k];
        c.path = copy_string(tprint("%/card%.mcd", m.saves_dir, k + 1));
        if file_exists(c.path) {
            data, ok := read_entire_file(c.path);
            if !ok  return false, tprint("Can't read the memory card %", c.path);
            image, why := card_image_from_file(cast([] u8) data);
            if !image.count  return false, tprint("% isn't a memory card: %", c.path, why);
            c.data = image;
            c.present = true;
        } else if k == 0 {
            format_card(c);   // written when the game first saves
        }
    }
    return true, "";
}

// A card image from a card file: raw 128 KB (.mcd, .mcr, DuckStation's),
// or DexDrive .gme (a 3904-byte header first).
card_image_from_file :: (data: [] u8) -> [] u8, why: string {
    raw: [] u8;
    if data.count == CARD_SIZE  raw = data;
    else if data.count == CARD_SIZE + 3904 && data[0] == #char "1" && data[1] == #char "2"  raw = array_view(data, 3904, CARD_SIZE);
    else return .[], tprint("% bytes; a card is % bytes", data.count, CARD_SIZE);
    if raw[0] != #char "M" || raw[1] != #char "C"  return .[], "no MC header";
    image := NewArray(CARD_SIZE, u8);
    memcpy(image.data, raw.data, CARD_SIZE);
    return image, "";
}

// Write a changed card once the game has left it alone for a moment
// (each frame), or at once (`now`, when the game stops).
memcards_flush :: (now := false) {
    for * c: runtime.memcards.slots {
        if !c.dirty || !c.path || !c.present  continue;
        if !now && runtime.libetc.vblanks - c.changed_frame < CARD_WRITE_DELAY  continue;
        tmp := tprint("%.tmp", c.path);
        if !write_entire_file(tmp, c.data.data, c.data.count) { print("Can't write %\n", tmp); continue; }
        if !MoveFileExW(utf8_to_wide(tmp,, temp), utf8_to_wide(c.path,, temp), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) {
            print("Can't replace %\n", c.path);
            continue;
        }
        c.dirty = false;
    }
}

// tkn import-card: a card file becomes the card in `slot` (0 or 1). The
// card it replaces is kept beside it as cardN.mcd.bak.
import_card :: (source: string, saves_dir: string, slot: s64) -> bool, string {
    data, ok := read_entire_file(source);
    if !ok  return false, tprint("Can't read %", source);
    image, why := card_image_from_file(cast([] u8) data);
    if !image.count  return false, tprint("% isn't a memory card: %", source, why);
    if !make_directory_if_it_does_not_exist(saves_dir, recursive = true)  return false, tprint("Can't create %", saves_dir);
    dest := tprint("%/card%.mcd", saves_dir, slot + 1);
    if file_exists(dest) {
        backup := tprint("%.bak", dest);
        if !MoveFileExW(utf8_to_wide(dest,, temp), utf8_to_wide(backup,, temp), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
            return false, tprint("Can't keep the old card as %", backup);
        print("The old card is kept as %\n", backup);
    }
    if !write_entire_file(dest, image.data, image.count)  return false, tprint("Can't write %", dest);
    return true, copy_string(dest);
}

// The saves on a card, for messages.
card_file_names :: (image: [] u8) -> [..] string {
    names: [..] string;
    if image.count < CARD_SIZE  return names;
    for n: 1..15 {
        f := image.data + n * FRAME_SIZE;
        if f[0] != 0x51  continue;
        len := 0;
        while len < 20 && f[10 + len]  len += 1;
        array_add(*names, copy_string(string.{len, f + 10}));
    }
    return names;
}

// port: 0x00 slot 1, 0x10 slot 2.
card_for_port :: (port: u32) -> *Memory_Card {
    k := ifx (port & 0x10) then 1 else 0;
    return *runtime.memcards.slots[k];
}

// _card_info / _card_async_load_directory: done, or a timeout for an empty slot.
card_finish :: (port: u32) {
    c := card_for_port(port);
    deliver_event(SWCARD, ifx c.present then cast(u32) EVSP_IOE else EVSP_TIMOUT);
}

// --- Files on a card (BIOS FileOpen/Read/Write/Close/Delete, FormatDevice
// on "bu00:" for slot 1, "bu10:" for slot 2). psx-spx "Memory Card Data
// Format": directory frames 1-15 (one per 8 KB block): state (0x51 first,
// 0x52 middle, 0x53 last block; 0xA0 free; 0xA1-0xA3 deleted), file size,
// next block (0xFFFF none), name, checksum; block n's data at n * 8 KB.

FMODE_READ   :: 0x0001;
FMODE_WRITE  :: 0x0002;
FMODE_ASYNC  :: 0x8000;
FMODE_CREATE :: 0x0200;
BLOCK_SIZE   :: 8192;

Card_File :: struct {
    open:   bool;
    slot:   s64;
    first:  s64;      // first block (1-15)
    pos:    s64;
    size:   s64;
    async:  bool;
}

Card_Files :: struct {
    files: [16] Card_File;   // fd = index + 2
}

#scope_file

frame_ptr :: (c: *Memory_Card, n: s64) -> *u8 { return c.data.data + n * FRAME_SIZE; }

frame_checksum :: (f: *u8) { x: u8 = 0; for 0..126  x ^= f[it]; f[127] = x; }

dir_name :: (f: *u8) -> string {
    n := 0;
    while n < 20 && f[10 + n]  n += 1;
    return string.{n, f + 10};
}

// "bu00:NAME" -> slot 0, "NAME".
parse_path :: (path: string) -> slot: s64, name: string, ok: bool {
    if path.count < 5 || !begins_with(path, "bu") || path[4] != #char ":"  return 0, "", false;
    slot := ifx path[2] == #char "1" then 1 else 0;
    return slot, slice(path, 5, path.count - 5), true;
}

find_file :: (c: *Memory_Card, name: string) -> s64 {
    if !c.present  return -1;
    for n: 1..15 {
        f := frame_ptr(c, n);
        if f[0] == 0x51 && dir_name(f) == name  return n;
    }
    return -1;
}

next_block :: (c: *Memory_Card, n: s64) -> s64 {
    v := cast(s64) (cast(*u16) (frame_ptr(c, n) + 8)).*;
    return ifx v == 0xFFFF then -1 else v + 1;
}

// The card bytes at a file position, following the block chain.
file_at :: (c: *Memory_Card, first: s64, pos: s64) -> *u8 {
    b := first;
    for 1..pos / BLOCK_SIZE { b = next_block(c, b); if b < 0  return null; }
    return c.data.data + b * BLOCK_SIZE + (pos % BLOCK_SIZE);
}

create_file :: (c: *Memory_Card, name: string, blocks: s64) -> s64 {
    free: [15] s64;
    count := 0;
    for n: 1..15  if count < blocks && (frame_ptr(c, n)[0] & 0xF0) == 0xA0 { free[count] = n; count += 1; }
    if count < blocks  return -1;
    for k: 0..blocks - 1 {
        f := frame_ptr(c, free[k]);
        memset(f, 0, FRAME_SIZE);
        f[0] = cast(u8) (ifx k == 0 then 0x51 else ifx k == blocks - 1 then 0x53 else 0x52);
        if blocks == 1  f[0] = 0x51;
        if k == 0 { (cast(*u32) (f + 4)).* = cast(u32) (blocks * BLOCK_SIZE); }
        (cast(*u16) (f + 8)).* = ifx k + 1 < blocks then cast(u16) (free[k + 1] - 1) else 0xFFFF;
        if k == 0  for i: 0..min(name.count, 20) - 1  f[10 + i] = name[i];
        frame_checksum(f);
        memset(c.data.data + free[k] * BLOCK_SIZE, 0, BLOCK_SIZE);
    }
    card_changed(c);
    return free[0];
}

new_fd :: () -> s64 {
    for * runtime.card_files.files  if !it.open  return it_index;
    return -1;
}

#scope_export

card_changed :: (c: *Memory_Card) { c.dirty = true; c.changed_frame = runtime.libetc.vblanks; }

card_file_open :: (path: string, mode: u32) -> s32 {
    slot, name, ok := parse_path(path);
    if !ok  return -1;
    c := *runtime.memcards.slots[slot];
    if !c.present  return -1;
    first := find_file(c, name);
    if mode & FMODE_CREATE {
        if first >= 0  return -1;   // the BIOS won't create over an existing file
        blocks := max(1, cast(s64) (mode >> 16));
        first = create_file(c, name, blocks);
    }
    if first < 0  return -1;
    k := new_fd();
    if k < 0  return -1;
    f := *runtime.card_files.files[k];
    f.* = .{open = true, slot = slot, first = first, pos = 0, async = (mode & FMODE_ASYNC) != 0};
    f.size = cast(s64) (cast(*u32) (frame_ptr(c, first) + 4)).*;
    return cast(s32) (k + 2);
}

card_fd :: (fd: s32) -> *Card_File {
    k := cast(s64) fd - 2;
    if k < 0 || k >= runtime.card_files.files.count || !runtime.card_files.files[k].open  return null;
    return *runtime.card_files.files[k];
}

// Read or write `count` bytes at the file position; returns the count done.
card_file_transfer :: (fd: s32, guest: u32, count: s64, write: bool) -> s32 {
    f := card_fd(fd);
    if !f  return -1;
    c := *runtime.memcards.slots[f.slot];
    done := 0;
    while done < count && f.pos < f.size {
        p := file_at(c, f.first, f.pos);
        if !p  break;
        g := guest_ptr(guest + cast(u32) done);
        if !g  break;
        if write  p.* = g.*; else g.* = p.*;
        f.pos += 1;
        done += 1;
    }
    if write && done  card_changed(c);
    if f.async  deliver_event(SWCARD, EVSP_IOE);
    return cast(s32) done;
}

card_file_close :: (fd: s32) -> s32 {
    f := card_fd(fd);
    if !f  return -1;
    f.open = false;
    return fd;
}

card_file_delete :: (path: string) -> s32 {
    slot, name, ok := parse_path(path);
    if !ok  return 0;
    c := *runtime.memcards.slots[slot];
    n := find_file(c, name);
    if n < 0  return 0;
    while n >= 0 {
        f := frame_ptr(c, n);
        next := next_block(c, n);
        f[0] = (f[0] & 0x0F) | 0xA0;
        frame_checksum(f);
        n = next;
    }
    card_changed(c);
    return 1;
}

card_format :: (path: string) -> s32 {
    slot, name, ok := parse_path(path);
    if !ok  return 0;
    c := *runtime.memcards.slots[slot];
    if !c.present  return 0;
    format_card(c);
    card_changed(c);
    return 1;
}

#scope_file
kernel32_card :: #system_library "kernel32";
MOVEFILE_REPLACE_EXISTING :: 0x1;
MOVEFILE_WRITE_THROUGH    :: 0x8;
MoveFileExW :: (from: *u16, to: *u16, flags: u32) -> s32 #foreign kernel32_card;
