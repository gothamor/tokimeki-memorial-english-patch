// The sequenced music, played the way the game's sound library (PsyQ's
// libsnd) plays it, on the PC version's sound chip (native/src/audio/
// spu.jai): a SEQ (pQES) sequence on its VAB instrument bank. Timing,
// pitch, volume, pan, voice allocation and loops follow the game's own
// libsnd, read from its recompiled code (docs/game-internals.md "Music",
// with each function's address).
//
// pQES: "pQES", version (u32 BE), resolution (ticks a quarter note, u16
// BE), tempo (us a quarter note, 24-bit BE), rhythm (2 bytes), then MIDI
// events with running status, each followed by a variable-length delta.
// The game's sequences use note-on (velocity 0 = off), pitch bend, program
// change, controllers 1, 6, 7, 10 and 99 (NRPN 20 = loop start, 30 = loop
// end), and the metas FF 51 (tempo, 3 bytes, no length) and FF 2F (end).
//
// VAB: a 32-byte header ("pBAV", the bank's volume at 0x18), 128 programs
// of 16 bytes (tones, volume, priority, mode, pan), 16 tone slots of 32
// bytes for each program that has tones, in program order, then 256 VAG
// sizes (u16, 8-byte units; entry 0 is 0). The VB is the VAGs one after
// another, uploaded to sound RAM as one block.

VB_ADDRESS   :: 0x1010;     // where the bank goes in sound RAM (after the CD capture buffers and libspu's silent block)
TICK_RATE    :: 59.826;     // libsnd's tick: the VSync callback (NTSC); its arithmetic assumes 60
SAMPLES_PER_TICK :: AUDIO_RATE / TICK_RATE;
SEQ_VOL_DROP :: 25;
REVERB_DEPTH :: 60;         // SsUtSetReverbDepth(60, 60) in the sound set-up (0x8007B8A4)

Seq_Tone :: struct {
    prior, mode, vol, pan, center, shift, min, max: u8;
    pbmin, pbmax: u8;
    adsr1, adsr2: u16;
    vag:   s64;
}

Seq_Program :: struct {
    tones: s64;
    vol, prior, mode, pan: u8;
    first: s64;            // its first slot in the tone table
}

Seq_Voice :: struct {
    keyed:   bool;
    note:    s64;
    program: s64;
    tone:    s64;          // index into tones
    prior:   u8;
    env:     s64;          // the envelope level as libsnd last saw it (0x7FFF at key-on)
}

Seq_Player :: struct {
    data:       [] u8;     // the SEQ file
    start:      s64;       // after the first delta (where FF 2F goes back to)
    pos:        s64;
    running:    u8;
    resolution: s64;
    T:          s64;       // tenths of a sequence tick a libsnd tick advances
    D:          s64;       // tenths of a tick to the next event
    tick_carry: float64;   // output samples to the next libsnd tick
    loop_flag:  bool;      // NRPN 20 seen: the next CC 6 arms the count
    loop_armed: bool;
    loop_count: u8;
    loop_pos:   s64 = -1;
    loop_running: u8;
    seq_vol:    s64;       // SsSeqSetVol: as the game sets it
    damper:     u16;       // CC 64: added to ADSR2

    vab_vol:    s64;
    programs:   [128] Seq_Program;
    tones:      [..] Seq_Tone;
    vag_addr:   [256] u32;

    prog:       [16] s64;
    vol:        [16] s64;
    pan:        [16] s64;
    voices:     [VOICES] Seq_Voice;

    loops:      s64;       // loop ends passed
    looped:     bool;      // this render passed one
    ended:      bool;      // the sequence's end (FF 2F)
    finished:   bool;      // ended, and every note has died away
}

seq_open :: (lib: *Music_Library, t: *Music_Track) -> *Seq_Player, string {
    folder := path_combine(lib.folder, "seq");
    seq_path := path_combine(folder, tprint("%.SEQ", t.seq_name));
    vh_path := path_combine(folder, tprint("%.VH", t.seq_name));
    vb_path := path_combine(folder, tprint("%.VB", t.seq_name));
    data, ok := read_entire_file(seq_path, log_errors = false);
    if !ok  return null, tprint("Couldn't read %.", seq_path);
    vh, vh_ok := read_entire_file(vh_path, log_errors = false);
    if !vh_ok { free(data); return null, tprint("Couldn't read %.", vh_path); }
    defer free(vh);
    vb, vb_ok := read_entire_file(vb_path, log_errors = false);
    if !vb_ok { free(data); free(vh); return null, tprint("Couldn't read %.", vb_path); }
    defer free(vb);

    p := New(Seq_Player);
    p.data.data = data.data;
    p.data.count = data.count;
    fail :: (message: string) #expand { seq_close(p); return,invoker null, message; }

    // The sequence (f_80091250, SsSeqOpen).
    if t.seq_index < 0 || t.seq_index > 15  fail("There's no such sequence.");
    offset := cast(s64) (cast(*u32) (data.data + t.seq_index * 4)).* + 0x10;
    if offset + 15 > data.count || memcmp(data.data + offset, "pQES".data, 4) != 0
        fail(tprint("% has no sequence %.", t.seq_name, t.seq_index));
    h := data.data + offset;
    p.resolution = ((cast(s64) h[8]) << 8) | h[9];
    us := ((cast(s64) h[10]) << 16) | ((cast(s64) h[11]) << 8) | h[12];
    if p.resolution <= 0 || us <= 0  fail(tprint("% %'s header is damaged.", t.seq_name, t.seq_index));
    bpm := 60_000_000 / us;
    if 60_000_000 % us > us / 2  bpm += 1;   // rounded at open, truncated by FF 51
    set_tempo(p, bpm);
    p.pos = offset + 15;
    p.D = read_delta(p);
    p.start = p.pos;
    for c: 0..15 { p.prog[c] = c; p.vol[c] = 127; p.pan[c] = 64; }

    // The bank.
    if vh.count < 32 + 128 * 16 || memcmp(vh.data, "pBAV".data, 4) != 0  fail(tprint("%.VH isn't a VAB header.", t.seq_name));
    nprograms := cast(s64) (cast(*u16) (vh.data + 0x12)).*;
    nvags := cast(s64) (cast(*u16) (vh.data + 0x16)).*;
    p.vab_vol = vh[0x18];
    // The game's SsSeqSetVol: the bank's volume less 25 (0x8007B0A8, after
    // SsVabGetHead; 24 less again while a flag at 0x80125D10 has bit 5).
    p.seq_vol = clamp(p.vab_vol - SEQ_VOL_DROP, 0, 127);
    tone_base := 32 + 128 * 16;
    vag_base := tone_base + nprograms * 16 * 32;
    if vag_base + 512 > vh.count  fail(tprint("%.VH is too short.", t.seq_name));
    slot := 0;   // the tone table is indexed by position among the programs that have tones
    for k: 0..127 {
        a := vh.data + 32 + k * 16;
        pr := *p.programs[k];
        pr.vol = a[1]; pr.prior = a[2]; pr.mode = a[3]; pr.pan = a[4];
        if !a[0]  continue;
        if slot >= nprograms  break;
        pr.tones = min(cast(s64) a[0], 16);
        pr.first = p.tones.count;
        for j: 0..pr.tones - 1 {
            b := vh.data + tone_base + (slot * 16 + j) * 32;
            tone: Seq_Tone;
            tone.prior = b[0]; tone.mode = b[1]; tone.vol = b[2]; tone.pan = b[3];
            tone.center = b[4]; tone.shift = b[5]; tone.min = b[6]; tone.max = b[7];
            tone.pbmin = b[12]; tone.pbmax = b[13];
            tone.adsr1 = (cast(*u16) (b + 16)).*;
            tone.adsr2 = (cast(*u16) (b + 18)).*;
            tone.vag = (cast(*s16) (b + 22)).*;
            array_add(*p.tones, tone);
        }
        slot += 1;
    }
    // VAG k starts after the sizes of 0..k-1 (entry 0 is 0).
    sizes := cast(*u16) (vh.data + vag_base);
    running: u32 = VB_ADDRESS;
    for k: 0..255 {
        p.vag_addr[k] = running;
        if k <= nvags  running += cast(u32) sizes[k] * 8;
    }
    reverb_bytes := ifx lib.reverb_work then SOUND_RAM_SIZE - cast(s64) lib.reverb_work * 8 else 0;
    if VB_ADDRESS + vb.count > SOUND_RAM_SIZE - reverb_bytes  fail(tprint("%.VB is too big for sound RAM.", t.seq_name));

    // The chip, as the game sets it up: the bank, the reverb (the game's
    // mode, depth 60), main volume full (SsSetMVol(127, 127)).
    spu = .{};
    spu_write_ram(VB_ADDRESS, vb.data, vb.count);
    spu.enabled = true;
    spu.unmuted = true;
    spu.cnt = 0xC000;
    spu_set_volume(*spu.main_l, 0x3FFF);
    spu_set_volume(*spu.main_r, 0x3FFF);
    if lib.reverb_work {
        regs := cast(*u16) (lib.reverb.data + 4);
        for i: 0..31  spu.reverb.regs[i] = regs[i];
        spu.reverb.base = lib.reverb_work * 8;
        spu.reverb.current = spu.reverb.base;
        set_reverb_depth(REVERB_DEPTH);
        spu.reverb_on = true;
        spu.cnt |= 0x80;
    }
    for k: 0..VOICES - 1 {
        v := *spu.voices[k];
        v.adsr1 = 0x80FF; v.adsr2 = 0x4000; v.pitch = 0x1000; v.start = 0x1000;
    }
    return p, "";
}

seq_close :: (p: *Seq_Player) {
    free(p.data.data);
    array_free(p.tones);
    free(p);
    spu = .{};
}

// Renders `frames` stereo frames into `out`, running libsnd's tick between them.
seq_render :: (p: *Seq_Player, out: *[..] s16, frames: s64) -> looped: bool {
    p.looped = false;
    for f: 0..frames - 1 {
        if p.tick_carry <= 0 {
            seq_tick(p);
            p.tick_carry += SAMPLES_PER_TICK;
        }
        p.tick_carry -= 1;
        l, r := spu_sample();
        array_add(out, cast(s16) l, cast(s16) r);
    }
    return p.looped;
}

#scope_file

// T: tenths of a sequence tick per 60 Hz tick, rounded (f_80091250 and FF 51).
set_tempo :: (p: *Seq_Player, bpm: s64) {
    RATE :: 60;
    n := 10 * p.resolution * max(bpm, 1);
    p.T = n / (60 * RATE);
    if n % (60 * RATE) > 30 * RATE  p.T += 1;
    p.T = max(p.T, 1);
}

set_reverb_depth :: (depth: s64) {
    d := cast,no_check(s16) (((depth << 15) - depth) / 127);
    spu.reverb_vol_l = d;
    spu.reverb_vol_r = d;
}

// One libsnd tick (f_80090f40 → f_80092500): the voices' envelope levels
// as _SsVmFlush reads them, then the time that passed, and every event due.
seq_tick :: (p: *Seq_Player) {
    for * v, k: p.voices  v.env = ifx spu.voices[k].on then spu.voices[k].level else 0;
    if p.ended {
        // After the end: let the last notes ring out, then stop.
        any := false;
        for spu.voices  if it.on && it.level > 16  any = true;
        if !any  p.finished = true;
        return;
    }
    if p.D - p.T > 0 { p.D -= p.T; return; }
    acc := p.D;
    guard := 0;
    while true {
        while true {
            seq_event(p);
            guard += 1;
            if p.ended || guard > 100_000 { p.ended = true; return; }
            if p.D != 0  break;
        }
        acc += p.D;
        if acc >= p.T  break;
    }
    p.D = acc - p.T;
}

// A delta, in tenths of a tick (f_800941a0).
read_delta :: (p: *Seq_Player) -> s64 {
    v := 0;
    for 1..4 {
        if p.pos >= p.data.count { p.ended = true; return 0; }
        c := p.data[p.pos];
        p.pos += 1;
        v = (v << 7) | (c & 0x7F);
        if !(c & 0x80)  break;
    }
    return v * 10;
}

byte :: (p: *Seq_Player) -> s64 {
    if p.pos >= p.data.count { p.ended = true; return 0; }
    b := p.data[p.pos];
    p.pos += 1;
    return b;
}

// One event and the delta after it (f_80092604).
seq_event :: (p: *Seq_Player) {
    if p.pos >= p.data.count { p.ended = true; return; }
    status := p.data[p.pos];
    if status & 0x80 { p.running = status; p.pos += 1; }
    else status = p.running;
    c := cast(s64) (status & 0xF);
    if status == 0xFF {
        meta := byte(p);
        if meta == 0x51 {
            b0 := byte(p); b1 := byte(p); b2 := byte(p);
            us := (b0 << 16) | (b1 << 8) | b2;
            if us > 0  set_tempo(p, 60_000_000 / us);
            p.D = read_delta(p);
        } else if meta == 0x2F {
            // The end (the player repeats the piece itself when asked).
            for * v, k: p.voices  if v.keyed { spu_key_off(cast(u32) 1 << k); v.keyed = false; }
            p.ended = true;
        } else {
            p.ended = true;   // not in the game's sequences
        }
        return;
    }
    if status & 0xF0 == {
      case 0x90;
        note := byte(p); velocity := byte(p);
        p.D = read_delta(p);
        if velocity  note_on(p, c, note, velocity);
        else         note_off(p, c, note);
      case 0xB0;
        cc := byte(p); value := byte(p);
        if cc == 99 && value == 20 {
            // Loop start: the point is after this event's delta.
            p.loop_flag = true;
            p.D = read_delta(p);
            p.loop_pos = p.pos;
            p.loop_running = p.running;
            return;
        }
        if cc == 99 && value == 30 && p.loop_pos >= 0 {
            p.loops += 1;
            p.looped = true;
            if p.loop_count < 127 {
                p.loop_count -= 1;   // an unarmed count is 0: it wraps to 255
                p.D = read_delta(p);
                if p.loop_count != 0 { p.pos = p.loop_pos; p.running = p.loop_running; }
                else p.loop_armed = false;
            } else {
                p.D = 0;
                p.pos = p.loop_pos;
                p.running = p.loop_running;
            }
            return;
        }
        p.D = read_delta(p);
        if cc == {
          case 6; #through;
          case 98;
            if p.loop_flag && !p.loop_armed { p.loop_count = cast(u8) value; p.loop_armed = true; }
          case 7;  p.vol[c] = value;   // later notes only: sounding voices keep theirs
          case 10; p.pan[c] = value;
          case 11; p.vol[c] = value * p.programs[p.prog[c] & 0x7F].vol / 127;
          case 64; p.damper = ifx value >= 64 then cast(u16) 2 else 0;
          case 91; set_reverb_depth(value);
          case 121; p.vol[c] = 127; p.pan[c] = 64;
        }
      case 0xC0;
        p.prog[c] = byte(p);
        p.D = read_delta(p);
      case 0xE0;
        byte(p);   // the low 7 bits aren't used
        bend := byte(p);
        p.D = read_delta(p);
        pitch_bend(p, c, bend - 64);
      case;
        p.ended = true;   // 0x8n, 0xAn, 0xDn: libsnd skips them without a delta; not in the game's sequences
    }
}

// _SsVmKeyOn (f_8008e4b8): a voice for each tone whose range has the note.
note_on :: (p: *Seq_Player, c: s64, note: s64, velocity: s64) {
    program := p.prog[c] & 0x7F;
    pr := *p.programs[program];
    if !pr.tones  return;
    for j: 0..pr.tones - 1 {
        ti := pr.first + j;
        tone := *p.tones[ti];
        if note < tone.min || note > tone.max  continue;
        if tone.vag <= 0 || tone.vag >= 0xFF  continue;   // 0xFF: a noise tone (none in the music)
        k := allocate_voice(p, tone.prior);
        if k < 0  continue;
        p.voices[k] = .{keyed = true, note = note, program = program, tone = ti, prior = tone.prior, env = 0x7FFF};
        sv := *spu.voices[k];
        sv.start = p.vag_addr[tone.vag];
        sv.adsr1 = tone.adsr1;
        sv.adsr2 = tone.adsr2 + p.damper;
        sv.pitch = note_pitch(note, 0, tone);
        set_key_on_volume(p, k, c, velocity, pr, tone);
        if tone.mode & 4  spu.eon |= cast(u32) 1 << k;
        else              spu.eon &= ~(cast(u32) 1 << k);
        spu_key_on(cast(u32) 1 << k);
    }
}

// _SsVmKeyOff (f_8008e8a8): the note's voices of the channel's program.
note_off :: (p: *Seq_Player, c: s64, note: s64) {
    program := p.prog[c] & 0x7F;
    for * v, k: p.voices  if v.keyed && v.note == note && v.program == program {
        spu_key_off(cast(u32) 1 << k);
        v.keyed = false;
    }
}

// f_8008c810: a voice that's free and silent; else, of the released ones,
// the lowest priority (then the quietest); else, of the keyed ones of no
// higher priority, the same. -1: the note isn't played.
allocate_voice :: (p: *Seq_Player, prior: u8) -> s64 {
    for v, k: p.voices  if !v.keyed && v.env == 0  return k;
    released, keyed := -1, -1;
    for v, k: p.voices {
        if !v.keyed {
            if released < 0 || v.prior < p.voices[released].prior || (v.prior == p.voices[released].prior && v.env < p.voices[released].env)  released = k;
        } else if released < 0 && v.prior <= prior {
            if keyed < 0 || v.prior < p.voices[keyed].prior || (v.prior == p.voices[keyed].prior && v.env < p.voices[keyed].env)  keyed = k;
        }
    }
    return ifx released >= 0 then released else keyed;
}

// The pitch register (f_8008d6cc, f_8008d798): libsnd's table of
// 4096 * 2^(i/192), 16 steps a semitone, shifted by octaves from note 60.
note_pitch :: (note: s64, fine: s64, tone: *Seq_Tone) -> u16 {
    f8 := (fine + tone.shift) / 8;
    carry := 0;
    if f8 >= 16 { carry = 1; f8 -= 16; }
    x := note + 60 - cast(s64) tone.center + carry;
    octave := x / 12;
    semi := x % 12;   // as C: may be negative
    v := cast(s64) floor(4096.0 * pow(2.0, cast(float64) (semi * 16 + f8) / 192.0));
    s := octave - 5;
    if s > 0       v <<= s;
    else if s < 0  v >>= -s;
    return cast(u16) (v & 0xFFFF);
}

// Pitch bend (f_80093dc0 → f_8008df10): every keyed voice of the channel's
// program, re-pitched; the bend isn't kept for later notes. Up divides by
// 63, down by 64, as libsnd does.
pitch_bend :: (p: *Seq_Player, c: s64, b: s64) {
    program := p.prog[c] & 0x7F;
    for * v, k: p.voices  if v.keyed && v.program == program {
        tone := *p.tones[v.tone];
        n, f := v.note, 0;
        if b > 0 {
            x := b * tone.pbmax;
            n = v.note + x / 63;
            f = (x % 63) * 2;
        } else if b < 0 {
            x := b * tone.pbmin;
            n = v.note + x / 64 - 1;
            f = (x % 64) * 2 + 127;
        }
        spu.voices[k].pitch = note_pitch(n, f, tone);
    }
}

// The key-on volume (f_8008ca48): velocity with the channel's volume, the
// bank's, program's and tone's volumes, the sequence's, then the pans of
// the tone, the program and the channel, and libsnd's squared curve.
set_key_on_volume :: (p: *Seq_Player, k: s64, c: s64, velocity: s64, pr: *Seq_Program, tone: *Seq_Tone) {
    vel := velocity * p.vol[c] / 127;
    a := vel * (p.vab_vol * 0x3FFF) / 0x3F01;
    a = a * pr.vol * tone.vol / 0x3F01;
    l := a * p.seq_vol / 127;
    r := a * p.seq_vol / 127;
    for pan: s64.[tone.pan, pr.pan, p.pan[c]] {
        if pan < 64  r = (r * pan) >> 6;
        else         l = (l * (127 - pan)) >> 6;
    }
    l = l * l / 0x3FFF;
    r = r * r / 0x3FFF;
    spu_set_volume(*spu.voices[k].vol_l, cast(u16) l);
    spu_set_volume(*spu.voices[k].vol_r, cast(u16) r);
}
