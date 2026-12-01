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
// Stereo alternates units: even left, odd right. Resampling is linear
// here (the drive uses a 7-tap filter; a refinement for later).

Cd_Audio :: struct {
    next_lba:   s64;        // the first sector not yet looked at
    active:     bool;
    decoder:    Xa_Decoder;
    resampler:  Xa_Resampler;
    fifo:       [..] s16;   // decoded, 44.1 kHz stereo, not yet mixed
    fifo_pos:   s64;
}

// The ADPCM history of each side (the previous two samples).
Xa_Decoder :: struct {
    hist_l, hist_r: [2] s32;
}

Xa_Resampler :: struct {
    phase:      float64;
    prev_l, prev_r, cur_l, cur_r: s32;
    primed:     bool;
}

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
            ca.resampler.primed = false;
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
            if runtime.trace_reads  print("[cd audio] frame % CD-DA from lba %\n", runtime.libetc.vblanks, c.stream_start_lba);
        }
        raw: [SECTOR_SIZE] u8;
        while ca.next_lba <= c.position {
            if vdisc_read_audio(runtime.vd, ca.next_lba, raw.data) {
                pcm: [] s16;
                pcm.data = cast(*s16) raw.data;
                pcm.count = SECTOR_SIZE / 2;
                array_add(*ca.fifo, ..pcm);
            }
            ca.next_lba += 1;
        }
    } else {
        ca.active = false;
    }

    array_reset_keeping_memory(*spu.cd_input);
    available := (ca.fifo.count - ca.fifo_pos) / 2;
    n := min(available, frames);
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

// Linear resampling to 44.1 kHz, appended to `out` (stereo, interleaved).
xa_resample :: (rs: *Xa_Resampler, samples: *s32, count: s64, stereo: bool, rate: float64, out: *[..] s16) {
    step := rate / AUDIO_RATE;
    for i: 0..count - 1 {
        l := samples[ifx stereo then i * 2 else i];
        r := samples[ifx stereo then i * 2 + 1 else i];
        if !rs.primed { rs.cur_l = l; rs.cur_r = r; rs.primed = true; rs.phase = 0; }
        rs.prev_l = rs.cur_l; rs.prev_r = rs.cur_r;
        rs.cur_l = l; rs.cur_r = r;
        // Emit the output samples that fall between prev (0) and cur (1).
        while rs.phase < 1 {
            t := rs.phase;
            ol := cast(s32) (rs.prev_l + (rs.cur_l - rs.prev_l) * t);
            o_r := cast(s32) (rs.prev_r + (rs.cur_r - rs.prev_r) * t);
            array_add(out, cast(s16) ol, cast(s16) o_r);
            rs.phase += step;
        }
        rs.phase -= 1;
    }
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
    if count  xa_resample(*cd_audio.resampler, out.data, count, stereo, rate, *cd_audio.fifo);
}
