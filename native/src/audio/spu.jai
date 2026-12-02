// The sound voices, natively (docs/native-port.md "Sound"). The game's
// sequencer, libsnd, stays recompiled; the library functions that drove
// the sound chip are replaced by native ones (hle/sound.jai) that call the
// procedures here. This is the sampler they drive: 512 KB of sound RAM
// holding ADPCM samples, 24 voices (ADPCM decoding with the loop flags,
// 4-point Gaussian interpolation, pitch and pitch modulation, ADSR
// envelope, volume and volume sweeps, noise), the reverb, and the mix,
// 44,100 stereo frames a second into audio/wasapi.jai's ring.
//
// Behaviour as psx-spx "Sound Processing Unit" describes it; where it
// leaves a detail open, as DuckStation does (the reference the port is
// compared with). Addresses are in sound RAM bytes.

SOUND_RAM_SIZE :: 512 * 1024;
VOICES :: 24;

Env_Phase :: enum u8 { OFF; ATTACK; DECAY; SUSTAIN; RELEASE; }

// The volume envelope / sweep counter (rate = shift * 4 + step).
Envelope :: struct {
    rate:        u8;
    decreasing:  bool;
    exponential: bool;
    counter:     u32;
    increment:   u32;
    step:        s32;
}

Volume :: struct {
    raw:   u16;    // as the game set it: bit 15 clear = fixed, set = sweep
    level: s32;    // current, -0x8000..0x7FFF
    env:   Envelope;
}

Voice :: struct {
    vol_l, vol_r: Volume;
    pitch:      u16;
    start:      u32;      // bytes
    repeat:     u32;
    adsr1, adsr2: u16;
    // Playback.
    on:         bool;
    address:    u32;      // the block being played
    counter:    u32;      // pitch counter: 12 bits of fraction, then the sample index
    samples:    [3 + 28] s16;   // the previous block's last 3 samples, then this block's 28
    has_block:  bool;
    flags:      u8;       // this block's loop flags
    last:       [2] s16;  // ADPCM history
    ignore_loop: bool;    // the game set the repeat address after key on
    phase:      Env_Phase;
    env:        Envelope;
    level:      s32;      // envelope level 0..0x7FFF
    output:     s32;      // last sample after the envelope (pitch modulation source)
}

Reverb :: struct {
    regs:    [32] u16;    // dAPF1 .. vRIN, in psx-spx's order (0x1F801DC0 + 2k)
    base:    u32;         // mBASE, bytes
    current: u32;         // the buffer address, bytes
    out_l, out_r: s32;    // the last 22 kHz output
    odd:     bool;
    // The resampling filters' histories (REVERB_FIR), 44.1 kHz: the wet
    // input, and the output with zeros between its 22 kHz samples.
    down_l, down_r: [39] s16;
    up_l, up_r:     [39] s16;
    down_pos, up_pos: s64;
}

// psx-spx "Reverb Buffer Resampling": 39 taps, symmetric, every other one
// zero but the middle (0x4000). Checked against DuckStation's executable
// (2026-12-02: the same half, -1 .. 0x2806, stored as 16-bit pairs).
REVERB_FIR :: s32.[-0x0001, 0, 0x0002, 0, -0x000A, 0, 0x0023, 0, -0x0067, 0, 0x010A, 0, -0x0268, 0, 0x0534, 0, -0x0B90, 0, 0x2806,
                   0x4000,
                   0x2806, 0, -0x0B90, 0, 0x0534, 0, -0x0268, 0, 0x010A, 0, -0x0067, 0, 0x0023, 0, -0x000A, 0, 0x0002, 0, -0x0001];

// The filter over a history whose oldest sample is at `pos`.
reverb_fir :: (hist: *[39] s16, pos: s64, shift: s32) -> s32 {
    sum: s32;
    for k: 0..38  sum += REVERB_FIR[k] * cast(s32) hist.*[(pos + k) % 39];
    return clamp16(sum >> shift);
}

Spu :: struct {
    ram:        [SOUND_RAM_SIZE] u8;
    voices:     [VOICES] Voice;
    main_l, main_r: Volume;
    reverb_vol_l, reverb_vol_r: s16;
    cd_vol_l, cd_vol_r: s16;
    ext_vol_l, ext_vol_r: s16;
    enabled:    bool;     // SPUCNT bit 15
    unmuted:    bool;     // bit 14
    noise_clock: u8;      // bits 13-8
    reverb_on:  bool;     // bit 7: reverb master enable
    cd_reverb:  bool;     // bit 2
    cd_on:      bool;     // bit 0
    pmon, non, eon: u32;
    endx:       u32;
    reverb:     Reverb;
    noise_level: s16;
    noise_count: s32;
    cnt:        u16;      // SPUCNT as the library last set it (it read-modify-writes it)
    irq_addr:   u32;
    capture_pos: u32;     // the CD capture buffers at sound RAM 0x000 (left) and 0x400 (right)
    frame_carry: float64; // fractional frames owed to the next video frame
    mix:        [..] s16; // this frame's output, interleaved
    cd_input:   [..] s16;
    wav_path:   string;
    wav:        [..] s16; // CD audio (XA / CD-DA) for this frame, stereo, filled by audio/cd.jai
    cd_pos:     s64;
}

spu: Spu;

// --- What the library replacements call ------------------------------

spu_write_ram :: (addr: u32, data: *u8, count: s64) {
    a := addr % SOUND_RAM_SIZE;
    for i: 0..count - 1  spu.ram[(a + cast(u32) i) % SOUND_RAM_SIZE] = data[i];
}

spu_read_ram :: (addr: u32, data: *u8, count: s64) {
    a := addr % SOUND_RAM_SIZE;
    for i: 0..count - 1  data[i] = spu.ram[(a + cast(u32) i) % SOUND_RAM_SIZE];
}

spu_key_on :: (mask: u32) {
    for k: 0..VOICES - 1  if mask & (1 << k) {
        v := *spu.voices[k];
        v.on = true;
        v.address = v.start & 0x7_FFF0;
        v.counter = 0;
        v.has_block = false;
        v.ignore_loop = false;
        v.last = .[0, 0];
        for * v.samples  it.* = 0;
        v.level = 0;
        set_phase(v, .ATTACK);
        spu.endx &= ~(cast(u32) 1 << k);
    }
}

spu_key_off :: (mask: u32) {
    for k: 0..VOICES - 1  if mask & (1 << k) {
        v := *spu.voices[k];
        if v.phase != .OFF && v.phase != .RELEASE  set_phase(v, .RELEASE);
    }
}

spu_set_volume :: (vol: *Volume, raw: u16) {
    vol.raw = raw;
    if raw & 0x8000 {
        // Sweep: bit 14 exponential, 13 decreasing, 12 phase (ignored), 6-0 rate.
        reset_envelope(*vol.env, cast(u8) (raw & 0x7F), 0x7F, (raw & 0x2000) != 0, (raw & 0x4000) != 0);
    } else {
        vol.level = cast(s32) (cast,no_check(s16) ((cast(u32) raw) << 1));   // 15 bits signed, times two
    }
}

spu_set_repeat :: (v: *Voice, addr: u32) {
    v.repeat = addr;
    if v.on  v.ignore_loop = true;   // the loop-start flag no longer moves it
}

// The envelope's current level as the chip would report it.
spu_voice_level :: (k: s64) -> u16 { return cast(u16) spu.voices[k].level; }

// --- Generating sound ------------------------------------------------

// Once a video frame (the frame hook): generate the frame's samples and
// queue them for output. Frames owed are 44100 / 59.826; when the output
// is far ahead (the window can't keep up, or there's no device) generation
// still runs so the game's sound state advances the same way.
spu_frame :: () {
    owed := cast(float64) AUDIO_RATE / NTSC_FRAME_RATE + spu.frame_carry;
    n := cast(s64) owed;
    spu.frame_carry = owed - cast(float64) n;
    array_resize(*spu.mix, n * 2, initialize = false);
    cd_audio_frame(n);   // fills spu.cd_input
    spu.cd_pos = 0;
    for i: 0..n - 1 {
        l, r := spu_sample();
        spu.mix[i * 2] = cast(s16) l;
        spu.mix[i * 2 + 1] = cast(s16) r;
    }
    if runtime.screen.realtime  audio_out_queue(spu.mix);
    if spu.wav_path  array_add(*spu.wav, ..spu.mix);
}

// tkn --wav FILE (development): everything mixed, as a 44.1 kHz stereo WAV,
// written when the game stops.
spu_write_wav :: () {
    // Where the sound broke up (development): CD audio that ran short while
    // playing and went on, and the output running dry (each a fade out and in).
    if runtime.trace_reads || spu.wav_path  print("[sound] CD audio gaps %; output ran dry % time(s)\n", cd_audio.starved, audio_out.underruns);
    if !spu.wav_path  return;
    data_bytes := spu.wav.count * 2;
    header: [44] u8;
    put32 :: (o: s64, v: u32) #expand { (cast(*u32) (header.data + o)).* = v; }
    put16 :: (o: s64, v: u16) #expand { (cast(*u16) (header.data + o)).* = v; }
    memcpy(header.data, "RIFF".data, 4); put32(4, cast(u32) (36 + data_bytes));
    memcpy(header.data + 8, "WAVEfmt ".data, 8); put32(16, 16); put16(20, 1); put16(22, 2);
    put32(24, AUDIO_RATE); put32(28, AUDIO_RATE * 4); put16(32, 4); put16(34, 16);
    memcpy(header.data + 36, "data".data, 4); put32(40, cast(u32) data_bytes);
    file, ok := file_open(spu.wav_path, for_writing = true);
    if !ok { print("Can't write %\n", spu.wav_path); return; }
    file_write(*file, header.data, 44);
    file_write(*file, spu.wav.data, data_bytes);
    file_close(*file);
    print("Saved % (% s)\n", spu.wav_path, spu.wav.count / 2 / AUDIO_RATE);
}

#scope_file

clamp16 :: inline (v: s32) -> s32 { return ifx v < -0x8000 then -0x8000 else ifx v > 0x7FFF then 0x7FFF else v; }

ADPCM_POS :: s32.[0, 60, 115, 98, 122];
ADPCM_NEG :: s32.[0, 0, -52, -55, -60];

decode_block :: (v: *Voice) {
    // Keep the last three samples for the interpolation across blocks.
    v.samples[0] = v.samples[28]; v.samples[1] = v.samples[29]; v.samples[2] = v.samples[30];
    a := v.address % SOUND_RAM_SIZE;
    header := spu.ram[a];
    v.flags = spu.ram[(a + 1) % SOUND_RAM_SIZE];
    shift := cast(s32) (header & 0x0F);
    if shift > 12  shift = 9;
    filter := cast(s64) ((header >> 4) & 7);
    if filter > 4  filter = 4;
    f0 := ADPCM_POS[filter]; f1 := ADPCM_NEG[filter];
    old := cast(s32) v.last[0]; older := cast(s32) v.last[1];
    for i: 0..27 {
        byte := spu.ram[(a + 2 + cast(u32) (i / 2)) % SOUND_RAM_SIZE];
        nibble := cast(s32) ((byte >> ((i & 1) * 4)) & 0xF);
        s := (cast(s32) (cast,no_check(s16) ((cast(u32) nibble) << 12))) >> shift;   // sign-extended, times 0x1000
        s += (old * f0 + older * f1 + 32) >> 6;
        s = clamp16(s);
        v.samples[3 + i] = cast(s16) s;
        older = old; old = s;
    }
    v.last[0] = cast(s16) old; v.last[1] = cast(s16) older;
    if (v.flags & 4) && !v.ignore_loop  v.repeat = v.address;   // loop start
    v.has_block = true;
}

reset_envelope :: (e: *Envelope, rate: u8, rate_mask: u8, decreasing: bool, exponential: bool) {
    e.rate = rate; e.decreasing = decreasing; e.exponential = exponential;
    e.counter = 0;
    e.increment = 0x8000;
    base := 7 - cast(s32) (rate & 3);
    e.step = ifx decreasing then ~base else base;     // -8 + n when decreasing
    if rate < 44  e.step <<= (11 - cast(s32) (rate >> 2));
    else if rate >= 48  e.increment >>= cast(u32) ((rate >> 2) - 11);
    if (rate & rate_mask) == rate_mask  e.increment = 0;
}

// One envelope step on `level`; false when it has reached its end.
tick_envelope :: (e: *Envelope, level: *s32) -> bool {
    increment := e.increment;
    step := e.step;
    if e.exponential {
        if e.decreasing {
            step = (step * level.*) >> 15;
        } else if level.* >= 0x6000 {
            if e.rate < 40  step >>= 2;
            else if e.rate >= 44  increment >>= 2;
            else { step >>= 1; increment >>= 1; }
        }
    }
    e.counter += increment;
    if !(e.counter & 0x8000)  return true;
    e.counter = 0;
    level.* = clamp(level.* + step, 0, 0x7FFF);
    return ifx e.decreasing then level.* > 0 else level.* < 0x7FFF;
}

set_phase :: (v: *Voice, phase: Env_Phase) {
    v.phase = phase;
    a1 := v.adsr1; a2 := v.adsr2;
    if phase == {
      case .ATTACK;  reset_envelope(*v.env, cast(u8) ((a1 >> 8) & 0x7F), 0x7F, false, (a1 & 0x8000) != 0);
      case .DECAY;   reset_envelope(*v.env, cast(u8) (((a1 >> 4) & 0xF) << 2), 0x7C, true, true);
      case .SUSTAIN; reset_envelope(*v.env, cast(u8) ((a2 >> 6) & 0x7F), 0x7F, (a2 & 0x4000) != 0, (a2 & 0x8000) != 0);
      case .RELEASE; reset_envelope(*v.env, cast(u8) ((a2 & 0x1F) << 2), 0x7C, true, (a2 & 0x20) != 0);
    }
}

tick_voice_envelope :: (v: *Voice) {
    if v.phase == .OFF  return;
    going := tick_envelope(*v.env, *v.level);
    if v.phase == {
      case .ATTACK;  if !going  set_phase(v, .DECAY);
      case .DECAY;
        sustain := (cast(s32) (v.adsr1 & 0xF) + 1) * 0x800;
        if v.level <= sustain  set_phase(v, .SUSTAIN);
      case .RELEASE; if !going { v.phase = .OFF; v.on = false; }
    }
}

tick_volume :: (vol: *Volume) {
    if !(vol.raw & 0x8000)  return;
    level := ifx vol.level < 0 then -vol.level else vol.level;
    tick_envelope(*vol.env, *level);
    vol.level = ifx vol.raw & 0x1000 then -level else level;
}

// One sample of voice k (after its envelope), and its left/right parts.
sample_voice :: (k: s64) -> s32, s32, s32 {
    v := *spu.voices[k];
    if !v.on { v.output = 0; return 0, 0, 0; }
    if !v.has_block  decode_block(v);

    s: s32;
    if spu.non & (1 << k) {
        s = spu.noise_level;
    } else {
        idx := cast(s64) (v.counter >> 12) + 3;
        i := cast(s64) ((v.counter >> 4) & 0xFF);
        out := (cast(s32) GAUSS[0x0FF - i]) * v.samples[idx - 3];
        out += (cast(s32) GAUSS[0x1FF - i]) * v.samples[idx - 2];
        out += (cast(s32) GAUSS[0x100 + i]) * v.samples[idx - 1];
        out += (cast(s32) GAUSS[0x000 + i]) * v.samples[idx];
        s = out >> 15;
    }
    s = (s * v.level) >> 15;
    v.output = s;
    l := (s * v.vol_l.level) >> 15;
    r := (s * v.vol_r.level) >> 15;

    // Advance: pitch (modulated by the previous voice's output), blocks, loops.
    step := cast(u32) v.pitch;
    if k > 0 && (spu.pmon & (1 << k)) {
        factor := spu.voices[k - 1].output + 0x8000;
        step = cast(u32) ((cast(s64) step * factor) >> 15);
    }
    if step > 0x3FFF  step = 0x4000;
    v.counter += step;
    while (v.counter >> 12) >= 28 {
        v.counter -= 28 << 12;
        if v.flags & 1 {   // loop end
            spu.endx |= cast(u32) 1 << k;
            v.address = v.repeat & 0x7_FFF0;
            if !(v.flags & 2) {   // without repeat: the voice stops
                v.phase = .OFF; v.on = false; v.level = 0;
            }
        } else {
            v.address = (v.address + 16) % SOUND_RAM_SIZE;
        }
        decode_block(v);
    }
    tick_voice_envelope(v);
    tick_volume(*v.vol_l);
    tick_volume(*v.vol_r);
    return l, r, s;
}

// psx-spx "SPU Noise Generator": a timer counts down by the step (4..7,
// SPUCNT bits 9-8) each sample; when it goes below zero the level shifts
// in a parity bit and the timer is reloaded with 0x20000 >> shift (bits
// 13-10), twice if once isn't enough. (It used to count up without a
// bound at the fastest clocks.)
tick_noise :: () {
    shift := cast(s32) ((spu.noise_clock >> 2) & 0xF);
    step := cast(s32) (spu.noise_clock & 3) + 4;
    spu.noise_count -= step;
    if spu.noise_count >= 0  return;
    n := cast,no_check(u16) spu.noise_level;
    parity := ((n >> 15) ^ (n >> 12) ^ (n >> 11) ^ (n >> 10) ^ 1) & 1;
    spu.noise_level = cast,no_check(s16) ((((cast(u32) n) << 1) | parity) & 0xFFFF);
    spu.noise_count += cast(s32) 0x20000 >> shift;
    if spu.noise_count < 0  spu.noise_count += cast(s32) 0x20000 >> shift;
}

// --- Reverb (psx-spx "SPU Reverb Formula", at 22,050 Hz) ---------------

R_DAPF1 :: 0; R_DAPF2 :: 1; R_VIIR :: 2; R_VCOMB1 :: 3; R_VCOMB2 :: 4; R_VCOMB3 :: 5; R_VCOMB4 :: 6;
R_VWALL :: 7; R_VAPF1 :: 8; R_VAPF2 :: 9; R_MLSAME :: 10; R_MRSAME :: 11; R_MLCOMB1 :: 12; R_MRCOMB1 :: 13;
R_MLCOMB2 :: 14; R_MRCOMB2 :: 15; R_DLSAME :: 16; R_DRSAME :: 17; R_MLDIFF :: 18; R_MRDIFF :: 19;
R_MLCOMB3 :: 20; R_MRCOMB3 :: 21; R_MLCOMB4 :: 22; R_MRCOMB4 :: 23; R_DLDIFF :: 24; R_DRDIFF :: 25;
R_MLAPF1 :: 26; R_MRAPF1 :: 27; R_MLAPF2 :: 28; R_MRAPF2 :: 29; R_VLIN :: 30; R_VRIN :: 31;

// An address in the work area (mBASE to the end of sound RAM), `offset`
// bytes from the current buffer address, wrapping.
reverb_addr :: (offset: s64) -> s64 {
    r := *spu.reverb;
    base := cast(s64) r.base;
    size := SOUND_RAM_SIZE - base;
    if size <= 0  return 0;
    rel := (cast(s64) r.current - base + offset) % size;
    if rel < 0  rel += size;
    return (base + rel) & ~1;
}

rv_read :: (reg: s64, back: s64 = 0) -> s32 {
    a := reverb_addr((cast(s64) spu.reverb.regs[reg]) * 8 - back);
    return cast(s32) (cast(*s16) (spu.ram.data + a)).*;
}

rv_write :: (reg: s64, value: s32) {
    if !spu.reverb_on  return;   // the work area is written only with reverb enabled
    a := reverb_addr((cast(s64) spu.reverb.regs[reg]) * 8);
    (cast(*s16) (spu.ram.data + a)).* = cast(s16) clamp16(value);
}

vol :: inline (reg: s64) -> s32 { return cast(s32) (cast,no_check(s16) spu.reverb.regs[reg]); }   // a signed volume in a u16 register
mul :: inline (a: s32, b: s32) -> s32 { return (a * b) >> 15; }

reverb_step :: (in_l: s32, in_r: s32) {
    r := *spu.reverb;
    lin := mul(in_l, vol(R_VLIN));
    rin := mul(in_r, vol(R_VRIN));
    viir := vol(R_VIIR); vwall := vol(R_VWALL);
    same :: (dst: s64, src: s64, input: s32) #expand {
        prev := rv_read(dst, 2);
        rv_write(dst, mul(input + mul(rv_read(src), vwall) - prev, viir) + prev);
    }
    same(R_MLSAME, R_DLSAME, lin);
    same(R_MRSAME, R_DRSAME, rin);
    same(R_MLDIFF, R_DRDIFF, lin);
    same(R_MRDIFF, R_DLDIFF, rin);
    lout := mul(vol(R_VCOMB1), rv_read(R_MLCOMB1)) + mul(vol(R_VCOMB2), rv_read(R_MLCOMB2)) +
            mul(vol(R_VCOMB3), rv_read(R_MLCOMB3)) + mul(vol(R_VCOMB4), rv_read(R_MLCOMB4));
    rout := mul(vol(R_VCOMB1), rv_read(R_MRCOMB1)) + mul(vol(R_VCOMB2), rv_read(R_MRCOMB2)) +
            mul(vol(R_VCOMB3), rv_read(R_MRCOMB3)) + mul(vol(R_VCOMB4), rv_read(R_MRCOMB4));
    apf :: (out: *s32, m: s64, d: s64, v: s64) #expand {
        back := (cast(s64) r.regs[d]) * 8;
        delayed := rv_read(m, back);
        out.* = clamp16(out.* - mul(vol(v), delayed));
        rv_write(m, out.*);
        out.* = clamp16(mul(out.*, vol(v)) + delayed);
    }
    apf(*lout, R_MLAPF1, R_DAPF1, R_VAPF1);
    apf(*rout, R_MRAPF1, R_DAPF1, R_VAPF1);
    apf(*lout, R_MLAPF2, R_DAPF2, R_VAPF2);
    apf(*rout, R_MRAPF2, R_DAPF2, R_VAPF2);
    r.out_l = clamp16(lout); r.out_r = clamp16(rout);
    r.current = cast(u32) reverb_addr(2);
}

#scope_export

// One stereo output sample.
spu_sample :: () -> s32, s32 {
    if !spu.enabled  return 0, 0;
    tick_noise();
    dry_l, dry_r, wet_l, wet_r: s32;
    for k: 0..VOICES - 1 {
        l, r := sample_voice(k);
        dry_l += l; dry_r += r;
        if spu.eon & (1 << k) { wet_l += l; wet_r += r; }
    }
    // CD audio (XA voice, CD-DA music), mixed in with its own volume.
    if spu.cd_on && spu.cd_pos + 1 < spu.cd_input.count {
        in_l := spu.cd_input[spu.cd_pos]; in_r := spu.cd_input[spu.cd_pos + 1];
        // The chip keeps the last 512 CD samples of each side in sound RAM;
        // the game reads them for the speakers' mouth movement (0x8007C030).
        (cast(*s16) (spu.ram.data + spu.capture_pos * 2)).* = in_l;
        (cast(*s16) (spu.ram.data + 0x400 + spu.capture_pos * 2)).* = in_r;
        spu.capture_pos = (spu.capture_pos + 1) & 0x1FF;
        cl := ((cast(s32) in_l) * spu.cd_vol_l) >> 15;
        cr := ((cast(s32) in_r) * spu.cd_vol_r) >> 15;
        spu.cd_pos += 2;
        dry_l += cl; dry_r += cr;
        if spu.cd_reverb { wet_l += cl; wet_r += cr; }
    }
    // Reverb runs at half the rate: its input is filtered down to 22,050 Hz
    // and its output filtered back up, through the hardware's 39-tap filter
    // (psx-spx "Reverb Buffer Resampling").
    rv := *spu.reverb;
    rv.down_l[rv.down_pos] = cast(s16) clamp16(wet_l);
    rv.down_r[rv.down_pos] = cast(s16) clamp16(wet_r);
    rv.down_pos = (rv.down_pos + 1) % REVERB_FIR.count;
    rv.odd = !rv.odd;
    made := false;
    if !rv.odd {
        reverb_step(reverb_fir(*rv.down_l, rv.down_pos, 15), reverb_fir(*rv.down_r, rv.down_pos, 15));
        made = true;
    }
    // The 22 kHz output with a zero between samples, filtered with twice
    // the gain (the zeros carry no energy).
    rv.up_l[rv.up_pos] = cast(s16) ifx made then rv.out_l else 0;
    rv.up_r[rv.up_pos] = cast(s16) ifx made then rv.out_r else 0;
    rv.up_pos = (rv.up_pos + 1) % REVERB_FIR.count;
    rev_l := reverb_fir(*rv.up_l, rv.up_pos, 14);
    rev_r := reverb_fir(*rv.up_r, rv.up_pos, 14);
    out_l := clamp16(dry_l); out_r := clamp16(dry_r);
    out_l = clamp16(out_l + ((rev_l * spu.reverb_vol_l) >> 15));
    out_r = clamp16(out_r + ((rev_r * spu.reverb_vol_r) >> 15));
    out_l = clamp16((out_l * spu.main_l.level) >> 15);
    out_r = clamp16((out_r * spu.main_r.level) >> 15);
    tick_volume(*spu.main_l);
    tick_volume(*spu.main_r);
    if !spu.unmuted  return 0, 0;
    return out_l, out_r;
}
