// Memory cards, natively. The game uses the BIOS card functions directly
// (game-internals §13): InitCard, StartCard, _bu_init, _card_info,
// _card_async_load_directory, and files on "bu00:" (FileOpen/Read/Write).
// Results come back as SwCARD events (class 0xF4000001), which the game
// opens in polled mode at 0x80053838 and checks with TestEvent.
//
// A card is the standard 128 KB image (the format DuckStation's .mcd files
// use): frame 0 "MC", 15 directory frames, 15 blocks of 8 KB. P2 gives
// slot 1 a freshly formatted card and leaves slot 2 empty; P4 adds files,
// saving to disk and importing DuckStation cards.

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
}

Memcards :: struct {
    slots: [2] Memory_Card;
    auto_format: bool;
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

memcards_init :: () {
    format_card(*runtime.memcards.slots[0]);
    runtime.memcards.slots[1].present = false;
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
