// CD audio into the sound mix: XA ADPCM voice streams (the game's XA_G/
// files) and, later, CD-DA. libcd's streaming read (hle/libcd.jai) moves
// the head through the disc at the drive's speed; each frame the sectors
// the head has passed are decoded here when they are real-time audio for
// the file and channel the game filtered on, resampled to 44.1 kHz and
// handed to the voice engine's CD input (audio/spu.jai), which mixes them
// with the CD volume.
//
// psx-spx "CDROM XA Audio ADPCM Compression": a Form 2 sector holds 18
// sound groups of 128 bytes; each group 16 header bytes (the parameters
// of 8 sound units at bytes 4-11 for 4-bit samples, 4 units at 4-7 for
// 8-bit) and 112 data bytes, 28 samples a unit. The coding byte of the
// subheader: bit 0 stereo, bit 2 18,900 Hz (else 37,800), bit 4 8-bit.
// Stereo alternates units: even left, odd right. The drive turns 37,800 Hz
// into 44,100 Hz as the hardware does (xa_resample: seven outputs for six
// inputs, each a 29-tap filter of the last samples; 18,900 Hz samples go in
// twice). A stream is held back until two video frames of it are decoded:
// sectors are decoded once a frame, so one can land up to a frame after
// the samples before it have been played, and the voice would stop short.

Cd_Audio :: struct {
    next_lba:   s64;        // the first sector not yet looked at
    active:     bool;
    decoder:    Xa_Decoder;
    resampler:  Xa_Resampler;
    fifo:       [..] s16;   // decoded, 44.1 kHz stereo, not yet mixed
    fifo_pos:   s64;
    buffering:  bool;       // a stream (re)started: nothing played until a sector and CD_PREBUFFER frames are decoded
    sector_frames: s64;     // what one sector of this stream gives at 44.1 kHz (1,176 to 4,704 frames)
    starved:    s64;        // gaps: a playing stream ran short and then went on (development: --trace-reads prints it)
    playing, short: bool;
}

// Held back beyond one sector: a sector can come a video frame early or
// late against the frames it is played in (measured on the attract
// narration, 2026-12-02: with one sector alone, two frames in thirty began
// with 562 or 703 of their 737 frames).
CD_PREBUFFER :: 1500;   // stereo frames, about two video frames

// The ADPCM history of each side (the previous two samples).
Xa_Decoder :: struct {
    hist_l, hist_r: [2] s32;
}

// The drive's interpolation (DuckStation's, as the reference: its tables,
// read from its executable, 2026-12-02): the last 32 samples of each side,
// the write position, and the inputs left until the next seven outputs.
Xa_Resampler :: struct {
    ring_l, ring_r: [32] s16;
    p:          u32;
    sixstep:    s32 = 6;
}

// Seven 29-tap filters, one per output phase; tap i weighs the sample i+1
// back from the newest. Each sums to about 0x7400 (the drive's XA is a
// little quieter than full scale).
XA_ZIGZAG :: s16.[   // 7 tables of 29
    0, 0, 0, 0, 0, -2, 10, -34, 65, -84, 52, 9, -266, 1024, -2680, 9036, 26516, -6016, 3021, -1571, 848, -365, 107, 10, -16, 17, -8, 3, -1,
    0, 0, 0, -2, 0, 3, -19, 60, -75, 162, -227, 306, -67, -615, 3229, 29883, -4532, 2488, -1471, 882, -424, 166, -27, 5, 6, -8, 3, -1, 0,
    0, 0, -1, 3, -2, -5, 31, -74, 179, -402, 689, -926, 1272, -1446, 31033, -1446, 1272, -926, 689, -402, 179, -74, 31, -5, -2, 3, -1, 0, 0,
    0, -1, 3, -8, 6, 5, -27, 166, -424, 882, -1471, 2488, -4532, 29883, 3229, -615, -67, 306, -227, 162, -75, 60, -19, 3, 0, -2, 0, 0, 0,
    -1, 3, -8, 17, -16, 10, 107, -365, 848, -1571, 3021, -6016, 26516, 9036, -2680, 1024, -266, 9, 52, -84, 65, -34, 10, -1, 0, 1, 0, 0, 0,
    2, -8, 16, -35, 43, 26, -235, 635, -1352, 2810, -5882, 21472, 15367, -4681, 2062, -839, 347, -68, -23, 70, -35, 17, -5, 0, 0, 0, 0, 0, 0,
    -5, 17, -35, 70, -23, -68, 347, -839, 2062, -4681, 15367, 21472, -5882, 2810, -1352, 635, -235, 26, 43, -35, 16, -8, 2, 0, 0, 0, 0, 0, 0,
];

XA_MAX_SAMPLES :: 4032;   // a sector's samples at most (mono 4-bit: 18 groups x 8 units x 28)

cd_audio: Cd_Audio;

XA_POS :: s32.[0, 60, 115, 98];
XA_NEG :: s32.[0, 0, -52, -55];

// Called from spu_frame before the frame's samples: decode up to the head,
// then hand `frames` stereo frames to the voice engine.
cd_audio_frame :: (frames: s64) {
    c := cd();
    ca := *cd_audio;
    cd_update_position();
    streaming := c.reading && (c.mode & CD_MODE_RT) != 0;
    if streaming {
        if !ca.active || ca.next_lba < c.stream_start_lba || ca.next_lba > c.position + 75 {
            ca.active = true;
            ca.next_lba = c.stream_start_lba;
            ca.decoder = .{};
            ca.resampler = .{};
            ca.buffering = true;
            ca.sector_frames = 0;
            if runtime.trace_reads  print("[cd audio] frame % XA stream from lba % (file % channel %, mode 0x%)\n", runtime.libetc.vblanks, c.stream_start_lba, c.filter_file, c.filter_chan, formatInt(c.mode, base = 16));
        }
        while ca.next_lba <= c.position {
            decode_xa_sector(ca.next_lba);
            ca.next_lba += 1;
        }
    } else if c.playing && !c.muted {
        // CD-DA: 44.1 kHz stereo already, one sector is 588 frames.
        if !ca.active || ca.next_lba < c.stream_start_lba || ca.next_lba > c.position + 75 {
            ca.active = true;
            ca.next_lba = c.stream_start_lba;
            ca.buffering = true;
            if runtime.trace_reads  print("[cd audio] frame % CD-DA from lba %\n", runtime.libetc.vblanks, c.stream_start_lba);
        }
        raw: [SECTOR_SIZE] u8;
        while ca.next_lba <= c.position {
            if vdisc_read_audio(runtime.vd, ca.next_lba, raw.data) {
                pcm: [] s16;
                pcm.data = cast(*s16) raw.data;
                pcm.count = SECTOR_SIZE / 2;
                array_add(*ca.fifo, ..pcm);
                ca.sector_frames = 588;
            }
            ca.next_lba += 1;
        }
    } else {
        ca.active = false;
    }

    array_reset_keeping_memory(*spu.cd_input);
    available := (ca.fifo.count - ca.fifo_pos) / 2;
    if ca.buffering && ((ca.sector_frames && available >= ca.sector_frames + CD_PREBUFFER) || !ca.active)  ca.buffering = false;   // enough, or the stream ended short
    if ca.buffering  available = 0;
    n := min(available, frames);
    // A gap: a playing stream ran short, then went on (not its end).
    if available >= frames { if ca.short  ca.starved += 1; ca.short = false; ca.playing = true; }
    else if ca.playing && ca.active && !ca.buffering { ca.short = true; ca.playing = false; }
    if !ca.active { ca.short = false; ca.playing = false; }
    if n > 0  array_add(*spu.cd_input, ..array_view(ca.fifo, ca.fifo_pos, n * 2));
    ca.fifo_pos += n * 2;
    // Keep the FIFO small: drop what's consumed, and never let it lag by
    // more than half a second (the head moved on).
    if ca.fifo_pos > 0 {
        remaining := ca.fifo.count - ca.fifo_pos;
        if remaining > AUDIO_RATE  { ca.fifo_pos = ca.fifo.count - AUDIO_RATE; remaining = AUDIO_RATE; }
        memcpy(ca.fifo.data, ca.fifo.data + ca.fifo_pos, remaining * 2);
        ca.fifo.count = remaining;
        ca.fifo_pos = 0;
    }
}

// One real-time audio sector (raw, 2352 bytes) decoded: `count` samples
// per side into `out` (interleaved when stereo), its format, or count 0
// when it isn't an audio sector. The history carries over to the next
// sector of the same stream. Shared with the launcher's music player.
xa_decode_sector :: (raw: *u8, dec: *Xa_Decoder, out: *[XA_MAX_SAMPLES] s32) -> count: s64, stereo: bool, rate: float64 {
    if raw[15] != 2  return 0, false, 0;               // mode 2 only
    submode := raw[18]; coding := raw[19];
    if !(submode & 0x04)  return 0, false, 0;          // not audio
    stereo := (coding & 1) != 0;
    rate: float64 = ifx coding & 4 then 18900.0 else 37800.0;
    eight := (coding & 0x10) != 0;
    units := ifx eight then 4 else 8;

    for g: 0..17 {
        group := raw + 24 + g * 128;
        for u: 0..units - 1 {
            param := group[4 + u];
            shift := cast(s32) (param & 0xF);
            if shift > 12  shift = 9;
            filter := cast(s64) ((param >> 4) & 3);
            right := stereo && (u & 1) != 0;
            hist := ifx right then *dec.hist_r else *dec.hist_l;
            old := hist.*[0]; older := hist.*[1];
            for j: 0..27 {
                s: s32;
                if eight {
                    s = (cast(s32) (cast,no_check(s16) ((cast(u32) group[16 + j * 4 + u]) << 8))) >> shift;
                } else {
                    nibble := (group[16 + j * 4 + u / 2] >> ((u & 1) * 4)) & 0xF;
                    s = (cast(s32) (cast,no_check(s16) ((cast(u32) nibble) << 12))) >> shift;
                }
                s += (old * XA_POS[filter] + older * XA_NEG[filter] + 32) >> 6;
                s = ifx s < -0x8000 then -0x8000 else ifx s > 0x7FFF then 0x7FFF else s;
                older = old; old = s;
                // Units interleave in time: unit u covers samples u*28 .. (per channel).
                if stereo {
                    index := (g * (units / 2) + u / 2) * 28 + j;
                    out.*[index * 2 + (ifx right then 1 else 0)] = s;
                } else {
                    out.*[(g * units + u) * 28 + j] = s;
                }
            }
            hist.*[0] = old; hist.*[1] = older;
        }
    }
    count := ifx stereo then 18 * units / 2 * 28 else 18 * units * 28;
    return count, stereo, rate;
}

// The drive's resampling to 44.1 kHz (psx-spx "XA-ADPCM Zigzag
// Interpolation"), appended to `out` (stereo, interleaved). 37,800 Hz:
// every sixth sample makes seven outputs; 18,900 Hz samples go in twice.
xa_resample :: (rs: *Xa_Resampler, samples: *s32, count: s64, stereo: bool, rate: float64, out: *[..] s16) {
    twice := rate < 30000;
    for i: 0..count - 1 {
        l := samples[ifx stereo then i * 2 else i];
        r := samples[ifx stereo then i * 2 + 1 else i];
        for 1..(ifx twice then 2 else 1) {
            rs.ring_l[rs.p & 31] = cast(s16) l;
            rs.ring_r[rs.p & 31] = cast(s16) r;
            rs.p += 1;
            rs.sixstep -= 1;
            if rs.sixstep > 0  continue;
            rs.sixstep = 6;
            for t: 0..6 {
                ol := zigzag(*rs.ring_l, rs.p, t);
                o_r := ifx stereo then zigzag(*rs.ring_r, rs.p, t) else ol;
                array_add(out, ol, o_r);
            }
        }
    }
}

zigzag :: (ring: *[32] s16, p: u32, table: s64) -> s16 {
    sum: s32;
    for i: 0..28  sum += ((cast(s32) ring.*[(p - 1 - cast(u32) i) & 31]) * cast(s32) XA_ZIGZAG[table * 29 + i]) >> 15;
    return cast(s16) clamp(sum, -0x8000, 0x7FFF);
}

#scope_file

decode_xa_sector :: (lba: s64) {
    c := cd();
    raw: [SECTOR_SIZE] u8;
    if vdisc_read_sector(runtime.vd, lba, raw.data) != ""  return;
    if raw[15] != 2  return;                          // mode 2 only
    file := raw[16]; chan := raw[17]; submode := raw[18];
    if !(submode & 0x04)  return;                     // not audio
    if (c.mode & CD_MODE_SF) && (file != c.filter_file || chan != c.filter_chan)  return;
    if c.muted  return;
    out: [XA_MAX_SAMPLES] s32;   // decoded samples of this sector (interleaved when stereo)
    count, stereo, rate := xa_decode_sector(raw.data, *cd_audio.decoder, *out);
    if !count  return;
    before := cd_audio.fifo.count;
    xa_resample(*cd_audio.resampler, out.data, count, stereo, rate, *cd_audio.fifo);
    cd_audio.sector_frames = (cd_audio.fifo.count - before) / 2;
}
