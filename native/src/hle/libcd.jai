// libcd, natively (game-internals §13, native/data/hooks.txt). The game's
// CD request queue (0x800455C4) issues libcd commands; here they act on the
// virtual disc. Data reads complete at once. A streaming read (CdRead2 /
// ReadS) keeps a position that advances with time, at the drive's speed, so
// code that waits for a voice clip's end sector sees it move; its audio is
// played by the audio layer (P5).

// CdlXXX command codes.
CDL_NOP :: 0x01; CDL_SETLOC :: 0x02; CDL_PLAY :: 0x03; CDL_FORWARD :: 0x04; CDL_BACKWARD :: 0x05;
CDL_READN :: 0x06; CDL_STANDBY :: 0x07; CDL_STOP :: 0x08; CDL_PAUSE :: 0x09; CDL_INIT :: 0x0A;
CDL_MUTE :: 0x0B; CDL_DEMUTE :: 0x0C; CDL_SETFILTER :: 0x0D; CDL_SETMODE :: 0x0E; CDL_GETPARAM :: 0x0F;
CDL_GETLOCL :: 0x10; CDL_GETLOCP :: 0x11; CDL_GETTN :: 0x13; CDL_GETTD :: 0x14; CDL_SEEKL :: 0x15;
CDL_SEEKP :: 0x16; CDL_READS :: 0x1B;

// CdSync / CdReady results.
CDL_NO_INTR :: 0; CDL_DATA_READY :: 1; CDL_COMPLETE :: 2; CDL_ACKNOWLEDGE :: 3; CDL_DATA_END :: 4; CDL_DISK_ERROR :: 5;

// Status bits.
CD_STAT_STANDBY :: 0x02; CD_STAT_SEEK :: 0x40; CD_STAT_READ :: 0x20; CD_STAT_PLAY :: 0x80;

// Mode bits.
CD_MODE_SPEED :: 0x80; CD_MODE_RT :: 0x40; CD_MODE_SIZE1 :: 0x20; CD_MODE_SF :: 0x08; CD_MODE_DA :: 0x01;

TRACK2_LBA :: 298650;   // CD-DA track 2, INDEX 01 (game-internals §1)

Libcd :: struct {
    status:        u8 = CD_STAT_STANDBY;
    mode:          u8;
    filter_file:   u8;
    filter_chan:   u8;
    setloc:        s64;       // LBA
    position:      s64;       // where the head is (LBA)
    reading:       bool;      // ReadN/ReadS running
    playing:       bool;      // CD-DA
    muted:         bool;
    stream_start_frame: u32;  // vblank at which the stream started, for the position
    stream_start_lba:   s64;
    ready_callback: u32;      // CdReadyCallback
    data_next:      s64;      // the next sector of the stream to hand to the ready callback
    sector:         [SECTOR_SIZE] u8;   // the sector being delivered (what the data FIFO would hold)
    dma3_pending:   bool;     // StCdInterrupt asked for the frame-done DMA3 completion
    last_com:       u8;
    reads:          s64;      // CdRead calls, for the boot trace
}

// --- Helpers ---

bcd :: inline (v: s64) -> u8 { return cast(u8) (((v / 10) << 4) | (v % 10)); }
from_bcd :: inline (b: u8) -> s64 { return (b >> 4) * 10 + (b & 15); }

msf_to_lba :: (m: u8, s: u8, f: u8) -> s64 { return (from_bcd(m) * 60 + from_bcd(s)) * 75 + from_bcd(f) - 150; }

lba_to_msf :: (lba: s64) -> u8, u8, u8 {
    a := lba + 150;
    return bcd(a / 4500), bcd((a / 75) % 60), bcd(a % 75);
}

cd :: () -> *Libcd #expand { return *runtime.libcd; }

// The head position of a running stream: 75 sectors a second at single
// speed, 150 at double, counted in frames (59.94 per second).
cd_update_position :: () {
    c := cd();
    if !c.reading && !c.playing  return;
    frames := runtime.libetc.vblanks - c.stream_start_frame;
    per_second := ifx c.mode & CD_MODE_SPEED then 150 else 75;
    if c.playing && !c.reading  per_second = 75;   // CD-DA always plays at 1x
    c.position = c.stream_start_lba + cast(s64) frames * per_second * 1001 / 60000;
}

cd_start_stream :: () {
    c := cd();
    c.stream_start_frame = runtime.libetc.vblanks;
    c.stream_start_lba = c.setloc;
    c.position = c.setloc;
    c.data_next = c.setloc;
}

// Once a vblank (frame_tick): the data sectors the head has passed in a
// streaming read go to the game's ready callback, as the drive's "data
// ready" interrupt would (movies: StCdInterrupt fills the ring). Real-time
// audio sectors don't raise it (the drive plays them, audio/cd.jai).
cd_deliver_sectors :: () {
    c := cd();
    if !c.reading { c.data_next = c.position; return; }
    cd_update_position();
    while c.data_next < c.position {
        lba := c.data_next;
        c.data_next += 1;
        if !c.ready_callback  continue;
        if vdisc_read_sector(runtime.vd, lba, c.sector.data) != ""  continue;
        submode := c.sector[18];
        if (c.mode & CD_MODE_RT) && (submode & 0x44) == 0x44  continue;   // real-time audio
        p := guest_ptr(CD_READY_RESULT, 1);
        if p  p.* = 0x22;   // status: reading, motor on
        c.dma3_pending = false;
        call_guest(c.ready_callback, CDL_DATA_READY, CD_READY_RESULT);
        if c.dma3_pending { c.dma3_pending = false; dma_complete(3); }
    }
}

CD_READY_RESULT :: 0x800E_5B18;   // where libcd's interrupt handler leaves the ready result

write_result :: (addr: u32, bytes: [] u8) {
    if !addr  return;
    for bytes { p := guest_ptr(addr + cast(u32) it_index); if p  p.* = it; }
}

// One command; returns 1 (accepted), as libcd does.
cd_command :: (com: u8, param: u32, result: u32) -> u32 {
    c := cd();
    cd_update_position();
    c.last_com = com;
    stat := c.status;
    // CdControl/F/B send a Setloc first when a parameter comes with Play,
    // ReadN, SeekL, SeekP or ReadS (libcd's table 0x800DC4F0).
    if param && (com == CDL_PLAY || com == CDL_READN || com == CDL_SEEKL || com == CDL_SEEKP || com == CDL_READS) {
        p := guest_ptr(param, 3);
        if p  c.setloc = msf_to_lba(p[0], p[1], p[2]);
    }
    if com == {
      case CDL_NOP;
      case CDL_SETLOC;
        p := guest_ptr(param, 3);
        if p  c.setloc = msf_to_lba(p[0], p[1], p[2]);
      case CDL_PLAY;
        c.playing = true; c.reading = false;
        cd_start_stream();
      case CDL_FORWARD; #through;
      case CDL_BACKWARD;
      case CDL_READN; #through;
      case CDL_READS;
        c.reading = true; c.playing = false;
        cd_start_stream();
      case CDL_STANDBY; #through;
      case CDL_STOP; #through;
      case CDL_PAUSE;
        c.reading = false; c.playing = false;
      case CDL_INIT;
        c.reading = false; c.playing = false; c.mode = 0; c.muted = false;
      case CDL_MUTE;   c.muted = true;
      case CDL_DEMUTE; c.muted = false;
      case CDL_SETFILTER;
        p := guest_ptr(param, 2);
        if p { c.filter_file = p[0]; c.filter_chan = p[1]; }
      case CDL_SETMODE;
        p := guest_ptr(param, 1);
        if p  c.mode = p[0];
      case CDL_GETPARAM;
        write_result(result, .[stat, c.mode, 0, c.filter_file, c.filter_chan]);
        return 1;
      case CDL_GETLOCL;
        // The header and subheader of the sector under the head.
        raw: [SECTOR_SIZE] u8;
        if vdisc_read_sector(runtime.vd, c.position, raw.data) == ""  write_result(result, array_view(raw, 12, 8));
        return 1;
      case CDL_GETLOCP;
        track: u8 = 1;
        start: s64 = 0;
        if c.position >= TRACK2_LBA { track = 2; start = TRACK2_LBA; }
        rm, rs, rf := lba_to_msf(c.position - start - 150);
        am, as, af := lba_to_msf(c.position);
        write_result(result, .[bcd(track), 1, rm, rs, rf, am, as, af]);
        return 1;
      case CDL_GETTN;
        write_result(result, .[stat, 1, 2]);
        return 1;
      case CDL_GETTD;
        p := guest_ptr(param, 1);
        track := ifx p then from_bcd(p[0]) else 0;
        lba: s64 = ifx track == 2 then TRACK2_LBA else ifx track == 0 then runtime.vd.sectors + 150 + 45151344 / SECTOR_SIZE else 0;
        m, s, _ := lba_to_msf(lba);
        write_result(result, .[stat, m, s]);
        return 1;
      case CDL_SEEKL; #through;
      case CDL_SEEKP;
        c.position = c.setloc;
      case;
        report_and_stop(tprint("CD command % isn't implemented natively", com), 0);
    }
    c.status = CD_STAT_STANDBY | ifx c.reading then cast(u8) CD_STAT_READ else ifx c.playing then cast(u8) CD_STAT_PLAY else 0;
    write_result(result, .[c.status]);
    return 1;
}

// --- Hooks ---

hle_cd_init :: (t: *Tk) {
    runtime.libcd = .{};
    hle_ret(t, 1);
}

hle_cd_control :: (t: *Tk) { hle_ret(t, cd_command(cast(u8) (hle_arg(t, 0) & 0xFF), hle_arg(t, 1), hle_arg(t, 2))); }
hle_cd_control_f :: (t: *Tk) { hle_ret(t, cd_command(cast(u8) (hle_arg(t, 0) & 0xFF), hle_arg(t, 1), 0)); }
hle_cd_control_b :: (t: *Tk) { hle_ret(t, cd_command(cast(u8) (hle_arg(t, 0) & 0xFF), hle_arg(t, 1), hle_arg(t, 2))); }

// CdSync(mode, result): commands complete at once.
hle_cd_sync :: (t: *Tk) {
    write_result(hle_arg(t, 1), .[cd().status]);
    hle_ret(t, CDL_COMPLETE);
}

hle_cd_ready_callback :: (t: *Tk) {
    c := cd();
    old := c.ready_callback;
    c.ready_callback = hle_arg(t, 0);
    hle_ret(t, old);
}

hle_cd_flush :: (t: *Tk) { hle_ret(t, 1); }

// CdRead(sectors, buf, mode): read now; CdReadSync then reports done.
hle_cd_read :: (t: *Tk) {
    c := cd();
    count := cast(s64) hle_arg(t, 0);
    buf := hle_arg(t, 1);
    mode := hle_arg(t, 2);
    size: s64 = ifx mode & CD_MODE_SIZE1 then 2340 else DATA_SIZE;
    lba := c.setloc;
    trace_cd_read(lba, count, buf, t.r[31] - 8);
    raw: [SECTOR_SIZE] u8;
    for k: 0..count - 1 {
        problem := vdisc_read_sector(runtime.vd, lba + k, raw.data);
        if problem { report_and_stop(tprint("CdRead: %", problem), 0); return; }
        src := raw.data + ifx size == DATA_SIZE then DATA_OFFSET else 12;
        dst := guest_ptr(buf + cast(u32) (k * size), size);
        if !dst { report_and_stop(tprint("CdRead into % (not RAM)", hex32(buf)), 0); return; }
        memcpy(dst, src, size);
    }
    c.position = lba + count;
    c.reads += 1;
    note_overlay_load(lba, buf);
    hle_ret(t, 1);
}

// The overlay loader (game-internals §3) reads a whole EXEDIR overlay to
// 0x80132000; from then on, calls into that window go to its module.
OVERLAY_WINDOW :: 0x8013_2000;
note_overlay_load :: (lba: s64, buf: u32) {
    if (buf | 0x8000_0000) != OVERLAY_WINDOW  return;
    g := runtime.game;
    for k: 1..g.module_lbas.count - 1 {
        if cast(s64) g.module_lbas[k] == lba {
            runtime.tk.overlay = cast(s32) k;
            if runtime.trace_reads  print("[overlay] % is in the window\n", g.module_names[k]);
            return;
        }
    }
    runtime.tk.overlay = -1;   // something else was read over it
}

// CdReadSync(mode, result): sectors still to read (always 0: done).
hle_cd_read_sync :: (t: *Tk) {
    write_result(hle_arg(t, 1), .[cd().status]);
    hle_ret(t, 0);
}

// CdRead2(mode): Setmode, then ReadS (a stream: XA voice, movies).
hle_cd_read2 :: (t: *Tk) {
    c := cd();
    mode := hle_arg(t, 0);
    c.mode = cast(u8) (mode & 0xFF);
    // Stream mode (0x100, movies): as CdRead2 0x800880C0, "old type" 2048-byte
    // sectors unless 0x20, the DMA3 callback 0x8008B630 (a frame is done) and
    // StCdInterrupt 0x80088210 as the ready callback.
    if mode & 0x100 {
        w := guest_ptr(0x8012_8AE8, 4);
        if w { (cast(*u32) w).* = ifx mode & 0x20 then cast(u32) 0 else 1; }
        runtime.libetc.dma_callbacks[3] = 0x8008_B630;
        c.ready_callback = 0x8008_8210;
    }
    c.reading = true; c.playing = false;
    cd_start_stream();
    hle_ret(t, 1);
}

hle_st_unset_ring :: (t: *Tk) {
    cd().ready_callback = 0;
    runtime.libetc.dma_callbacks[3] = 0;
    hle_ret(t, 0);
}

// CdSearchFile(CdlFILE *fp, char *name): from the ISO 9660 directory.
// CdlFILE: CdlLOC pos (minute, second, sector, track), u32 size, char name[16].
hle_cd_search_file :: (t: *Tk) {
    fp := hle_arg(t, 0);
    name := guest_cstring(hle_arg(t, 1));
    path := to_upper_copy(name,, temp);
    for 0..path.count - 1  if path[it] == #char "\\"  path[it] = #char "/";
    while begins_with(path, "/")  path = slice(path, 1, path.count - 1);
    semi := find_index_from_left(path, #char ";");
    if semi >= 0  path = slice(path, 0, semi);
    e := iso_find(runtime.iso, path);
    if !e { hle_ret(t, 0); return; }
    m, s, f := lba_to_msf(e.lba);
    write_result(fp, .[m, s, f, 0]);
    guest_set_u32(fp + 4, cast(u32) e.size);
    base := path_name(path);
    for k: 0..15 { p := guest_ptr(fp + 8 + cast(u32) k); if p  p.* = ifx k < base.count then base[k] else 0; }
    hle_ret(t, fp);
}

// --- The boot trace (compare with tools/emu/trace_reads.py) ---

trace_cd_read :: (lba: s64, count: s64, buf: u32, caller: u32) {
    if !runtime.trace_reads  return;
    name := "?";
    for runtime.iso  if !it.is_dir && lba >= it.lba && lba < it.lba + max(1, (it.size + DATA_SIZE - 1) / DATA_SIZE) { name = it.path; break; }
    print("[read] frame % lba % sectors % buf % (%) from %\n", runtime.libetc.vblanks, lba, count, hex32(buf), name, hex32(caller));
}

// --- libcd's streaming library (movies), natively --------------------
//
// StCdInterrupt 0x80088210 (the ready callback during a stream) files each
// STR sector into the ring StSetRing set up; StGetNext 0x80088D70 hands the
// player a complete frame. Both work on libcd's ring variables as the
// originals do (docs/native-port.md "Movies"). Slot i: a 32-byte header copy
// at ring + i*32, whose first halfword is the status (0 free, 1 wrap marker,
// 2 frame ready, 3 sector filled, 4 held by the player), and 2016 data bytes
// at ring + size*32 + i*2016.

#scope_file
ST_RING   :: 0x8012_8A9C;  ST_DEST :: 0x8012_8AA0;  ST_SIZE :: 0x8012_8AB0;
ST_WRITE  :: 0x8012_8AB4;  ST_FRAME_START :: 0x8012_8AB8;  ST_READ :: 0x8012_8ABC;
ST_MASK   :: 0x8012_8AC0;  ST_START :: 0x8012_8AC4;  ST_END :: 0x8012_8AC8;
ST_PENDING :: 0x8012_8ACC; ST_FUNC2 :: 0x8012_8AD4;  ST_FRAME :: 0x8012_8AD8;
ST_EXPECTED :: 0x8012_8ADC; ST_NEXT_TYPE :: 0x8012_8AE0; ST_TYPE :: 0x8012_8AE4;
ST_SLOT_PTR :: 0x800E_3700; ST_CODE :: 0x800D_C5E8;

g16 :: (a: u32) -> u16 { p := guest_ptr(a, 2); return ifx p then (cast(*u16) p).* else 0; }
g32 :: (a: u32) -> u32 { p := guest_ptr(a, 4); return ifx p then (cast(*u32) p).* else 0; }
p16 :: (a: u32, v: u16) { p := guest_ptr(a, 2); if p { (cast(*u16) p).* = v; } }
p32 :: (a: u32, v: u32) { p := guest_ptr(a, 4); if p { (cast(*u32) p).* = v; } }

clear_partial :: () {
    ring := g32(ST_RING);
    for i: g32(ST_FRAME_START)..g32(ST_WRITE) - 1  p16(ring + i * 32, 0);
}

#scope_export

hle_st_cd_interrupt :: (t: *Tk) {
    c := cd();
    if g32(ST_PENDING) == 1  return;           // the last frame's DMA isn't done
    ring := g32(ST_RING); size := g32(ST_SIZE); write := g32(ST_WRITE);
    slot := ring + write * 32;
    p32(ST_SLOT_PTR, slot);
    if g16(slot) != 0 { p32(ST_CODE, 4); return; }   // ring full
    user := c.sector.data + DATA_OFFSET;
    dst := guest_ptr(slot, 32);
    if !dst  return;
    memcpy(dst, user, 32);
    p32(slot + 0x1C, 0);
    if g32(ST_MASK) == 1 {
        start := g32(ST_START);
        if start != 0 && cast(u32) g16(slot + 8) != start { p16(slot, 0); return; }
        p32(ST_MASK, 0);
    }
    if g16(slot) != 0x0160 || cast(u32) ((g16(slot + 2) >> 10) & 0x1F) != g32(ST_TYPE) { p16(slot, 0); p32(ST_CODE, 5); return; }
    sector_no := g16(slot + 4); frame := cast(u32) g16(slot + 8);
    if sector_no != g16(ST_EXPECTED) || (g32(ST_FRAME) != 0 && frame != g32(ST_FRAME)) {
        p32(ST_FRAME, 0);
        clear_partial();
        p32(ST_WRITE, g32(ST_FRAME_START));
        p16(ST_EXPECTED, 0);
        p16(slot, 0);
        p32(ST_CODE, 6);
        return;
    }
    sectors := g16(slot + 6);
    if sector_no == 0 {
        p32(ST_FRAME, frame);
        end := g32(ST_END);
        if end != 0 && frame >= end {
            p16(slot, 0); p32(ST_MASK, 1);
            if g32(ST_FUNC2)  call_guest(g32(ST_FUNC2));
            p32(ST_CODE, 7);
            return;
        }
        if cast(s64) size - cast(s64) write - 1 < cast(s64) sectors {
            if end == 0 {
                p16(slot, 1); p32(ST_MASK, 1);
                if g32(ST_FUNC2)  call_guest(g32(ST_FUNC2));
                p32(ST_CODE, 8);
                return;
            }
            if g16(ring) != 0 { p16(slot, 0); p32(ST_CODE, 9); return; }
            // The frame doesn't fit before the ring's end: a wrap marker here,
            // the header again in slot 0.
            p16(slot, 1);
            first := guest_ptr(ring, 32);
            if first  memcpy(first, user, 32);
            p32(ring + 0x1C, 0);
            slot = ring; write = 0;
            p32(ST_SLOT_PTR, ring); p32(ST_WRITE, 0); p32(ST_FRAME_START, 0);
        }
    }
    p32(ST_CODE, 10);
    p16(ST_EXPECTED, g16(ST_EXPECTED) + 1);
    dest := ring + size * 32 + write * 2016;
    p32(ST_DEST, dest);
    d := guest_ptr(dest, 2016);
    if d  memcpy(d, user + 32, 2016);
    if sector_no == sectors - 1 {                // the frame's last sector
        p32(ST_PENDING, 1);
        c.dma3_pending = true;                   // its DMA3 completion runs after this returns
        p16(ST_EXPECTED, 0);
        p32(ST_FRAME, 0);
        p32(ST_TYPE, g32(ST_NEXT_TYPE));
    }
    p16(slot, 3);
    p32(ST_WRITE, write + 1);
}

// StGetNext(&addr, &header): 0 and the frame when one is ready, else 1. The
// player polls it in a tight loop; here each empty poll lets a vblank pass
// (the drive keeps reading meanwhile), as time would on the console.
hle_st_get_next :: (t: *Tk) {
    addr_out := hle_arg(t, 0); header_out := hle_arg(t, 1);
    ring := g32(ST_RING); size := g32(ST_SIZE); read := g32(ST_READ);
    slot := ring + read * 32;
    if g16(slot) == 1 {
        p32(ST_READ, 0); read = 0;
        if g32(ST_END) != 0  p16(slot, 0);
        slot = ring;
    }
    if g16(slot) == 2 {
        p16(slot, 4);
        p32(addr_out, ring + size * 32 + read * 2016);
        p32(header_out, slot);
        hle_ret(t, 0);
        return;
    }
    frame_tick();
    hle_ret(t, 1);
}
