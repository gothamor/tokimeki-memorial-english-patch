// A memory card image as bytes: its size, formatting an empty one, reading
// one from a card file, and the names of the saves on it. No runtime: the
// native port (hle/memcard.jai), the launcher and its tests share it.

CARD_SIZE  :: 128 * 1024;
FRAME_SIZE :: 128;

// The part of a card the game sees (memcard.jai has the rest).
Memory_Card :: struct {
    present: bool;
    data:    [] u8;
    dirty:   bool;   // changed since loaded or saved
    changed_frame: u32;   // the frame of the last change
    path:    string;      // the card file ("" = memory only)
}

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
