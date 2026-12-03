// Sound output, the part every system shares: 44.1 kHz 16-bit stereo from
// a ring buffer that the game thread fills once a frame (audio/spu.jai),
// played by the system's own device code: wasapi.jai on Windows,
// coreaudio.jai on macOS. Each provides audio_out_start_from and
// audio_out_stop, and copies from the ring with audio_out_fill.

AUDIO_RATE :: 44100;
RING_FRAMES :: 16384;   // stereo frames, about 0.37 s

// Pops (2026-12-02): the game paces itself by the PC's clock and the sound
// card plays by its own, and nothing kept the ring between them filled, so
// it sat near empty: a late frame, the settings page's pause or the two
// clocks drifting apart ran it dry, and the device got a burst of silence
// in the middle of a wave. Now the ring is filled to AUDIO_TARGET before
// playing starts (again after running dry), the game's pace follows the
// ring's level (audio_pace_factor, display.jai's pace_frame), and running
// dry or starting again is a FADE_FRAMES fade, never a step.
AUDIO_TARGET :: 1800;   // stereo frames queued ahead of the device's own buffer, about 40 ms
FADE_FRAMES  :: 96;     // about 2 ms

Audio_Out :: struct {
    ring:       [RING_FRAMES * 2] s16;
    write_pos:  u64;          // frames written by the game thread
    read_pos:   u64;          // frames consumed by the render thread
    running:    bool;
    muted:      bool;         // tkn play --mute: consumed at the same pace, played as silence
    thread:     *void;        // the backend's (a thread handle, an audio unit)
    underruns:  s64;          // times the ring ran dry while playing
    // The render thread's.
    open:       bool;         // a device is playing (the game's pace follows the ring then)
    primed:     bool;         // playing from the ring (else waiting for AUDIO_TARGET frames)
    fade_in:    s32;          // frames into the fade after priming
    fade_out:   s32;          // frames left of the fade after running dry
    last_l, last_r: s32;      // the last frame played (what fades out)
    // The game thread's: the ring's level, smoothed, and audio_out_frame's
    // rate converter.
    level:      float64;
    conv:       Rate_Converter;
    draining:   bool;         // far too much queued: dropping until it's back at the target
    trace_dry:  bool;         // TOKI_FRAME_STATS=1: say when it runs dry
    ctx:        #Context;           // the render thread's own (see audio_out_start)
    temp:       Temporary_Storage;
}

audio_out: Audio_Out;

// The game thread: queue stereo frames (interleaved L, R). Drops what
// doesn't fit (the render thread fell behind or there's no device).
audio_out_queue :: (frames: [] s16) {
    a := *audio_out;
    count := frames.count / 2;
    free := RING_FRAMES - cast(s64) (a.write_pos - a.read_pos);
    if count > free  count = free;
    for k: 0..count - 1 {
        slot := cast(s64) ((a.write_pos + cast(u64) k) % RING_FRAMES);
        a.ring[slot * 2] = frames[k * 2];
        a.ring[slot * 2 + 1] = frames[k * 2 + 1];
    }
    atomic_add(*a.write_pos, cast(u64) count);
}

// The game thread, once a video frame: its sound into the ring, at the pace
// the game runs. Fast-forward plays it sped up (a higher pitch: N times
// fewer samples, each the average of the N it stands for) or not at all
// (the ring runs dry, faded, and fills again afterwards). Locked to the
// display (display.jai "Frame pacing"), the game runs at the display's
// rate, so the sound is resampled by that small difference, steered by the
// ring's level (audio_lock_step).
audio_out_frame :: (frames: [] s16) {
    a := *audio_out;
    fast := runtime.screen.fast;
    if fast != 0 {
        if fast < 0 || !game_settings.ff_sound { a.conv = .{}; return; }
        audio_out_queue(convert_rate(*a.conv, frames, cast(float64) fast));
        return;
    }
    // Far too much queued (the game ran unpaced: tkn's --fast-until, a
    // stall): the small steering would take a minute to bring it back, so
    // let what's there play and drop the game's sound until it's down to
    // the target again.
    queued := audio_out_queued();
    if queued > AUDIO_TARGET * 4 && a.open && a.primed  a.draining = true;
    if a.draining {
        if queued > AUDIO_TARGET + frames.count / 2 && a.open && a.primed { a.conv = .{}; return; }
        a.draining = false;
    }
    step := audio_lock_step();
    if step == 1 && a.conv.pos == 0 { audio_out_queue(frames); return; }
    audio_out_queue(convert_rate(*a.conv, frames, step));
}

// 1, or while the game is locked to the display: how many of the game's
// samples make one of the sound card's.
audio_lock_step :: () -> float64 {
    a := *audio_out;
    lock_rate := runtime.screen.lock_rate;
    if lock_rate <= 0 || !a.open || !a.primed || !a.running { a.level = AUDIO_TARGET + cast(float64) AUDIO_RATE / NTSC_FRAME_RATE; return 1; }
    a.level += (cast(float64) audio_out_queued() - a.level) * 0.03;
    target := AUDIO_TARGET + cast(float64) AUDIO_RATE / NTSC_FRAME_RATE;   // plus the frame just queued
    error := (a.level - target) / AUDIO_TARGET;
    return lock_rate / NTSC_FRAME_RATE * (1 + clamp(error * 0.01, -0.005, 0.005));
}

// A stream's rate converter: `pos` is where the next output sample falls,
// in input samples from the start of the next chunk (-1: the last one of
// the chunk before, kept in prev).
Rate_Converter :: struct {
    pos:    float64;
    prev_l, prev_r: s16;
}

// `step` input samples per output sample: linear interpolation near 1, the
// average of each output sample's inputs when it's 1.5 or more. The result
// is in temporary storage.
convert_rate :: (c: *Rate_Converter, input: [] s16, step: float64) -> [] s16 {
    n := input.count / 2;
    out: [..] s16;
    out.allocator = temp;
    if n <= 0  return out;
    array_reserve(*out, cast(s64) (n / step + 4) * 2);
    sample :: (i: s64, ch: s64) -> s32 #expand {
        if i < 0  return cast(s32) ifx ch == 0 then c.prev_l else c.prev_r;
        return cast(s32) input[i * 2 + ch];
    }
    p := c.pos;
    if step >= 1.5 {
        while true {
            first := floor_s64(p);
            last := floor_s64(p + step) - 1;
            if last > n - 1  break;
            if last < first  last = first;
            l, r: s32;
            for i: first..last { l += sample(i, 0); r += sample(i, 1); }
            k := cast(s32) (last - first + 1);
            array_add(*out, cast(s16) (l / k), cast(s16) (r / k));
            p += step;
        }
    } else {
        while true {
            i := floor_s64(p);
            if i > n - 2  break;
            f := cast(float32) (p - cast(float64) i);
            for ch: 0..1 {
                v0 := cast(float32) sample(i, ch);
                v1 := cast(float32) sample(i + 1, ch);
                array_add(*out, cast(s16) (v0 + (v1 - v0) * f));
            }
            p += step;
        }
    }
    c.pos = p - cast(float64) n;
    c.prev_l = input[(n - 1) * 2];
    c.prev_r = input[(n - 1) * 2 + 1];
    return out;
}

floor_s64 :: (x: float64) -> s64 {
    i := cast(s64) x;
    if cast(float64) i > x  i -= 1;
    return i;
}

// Frames waiting in the ring (the game thread paces sound generation by it).
audio_out_queued :: () -> s64 { return cast(s64) (audio_out.write_pos - audio_out.read_pos); }

// The game thread, once a frame after queuing the frame's samples: how much
// longer this frame should be, so the ring stays at AUDIO_TARGET (plus the
// frame just queued) whatever the two clocks do: up to 0.5% either way (a
// 59.826 Hz frame between 59.53 and 60.13 Hz, which nobody hears or sees).
// 1 while nothing plays.
audio_pace_factor :: () -> float64 {
    a := *audio_out;
    target := AUDIO_TARGET + cast(float64) AUDIO_RATE / NTSC_FRAME_RATE;
    if !a.open || !a.primed || !a.running { a.level = target; return 1; }
    a.level += (cast(float64) audio_out_queued() - a.level) * 0.03;
    error := (a.level - target) / AUDIO_TARGET;
    return 1 + clamp(error * 0.01, -0.005, 0.005);
}

audio_out_start :: () {
    audio_out.trace_dry = env("TOKI_FRAME_STATS") == "1";
    audio_out_start_from(runtime.main_ctx);
}

// The backend's render thread or callback: `want` stereo frames into
// `data` from the ring, faded in after priming and out when it runs dry.
// Allocates nothing and doesn't block.
audio_out_fill :: (data: *s16, want: s64) {
    a := *audio_out;
    have := cast(s64) (a.write_pos - a.read_pos);
    if !a.primed && have >= AUDIO_TARGET { a.primed = true; a.fade_in = 0; }
    n: s64;
    for k: 0..want - 1 {
        l, r: s32;
        if a.primed && n < have {
            slot := cast(s64) ((a.read_pos + cast(u64) n) % RING_FRAMES);
            l = a.ring[slot * 2];
            r = a.ring[slot * 2 + 1];
            n += 1;
            if a.fade_in < FADE_FRAMES {   // starting again: from silence
                l = l * a.fade_in / FADE_FRAMES;
                r = r * a.fade_in / FADE_FRAMES;
                a.fade_in += 1;
            }
            a.last_l, a.last_r = l, r;
            a.fade_out = FADE_FRAMES;
        } else {
            if a.primed { a.primed = false; a.underruns += 1; if a.trace_dry  print("[sound] ran dry at frame %\n", runtime.libetc.vblanks); }
            // Dry: the last frame fades to silence instead of stopping.
            if a.fade_out > 0 {
                a.fade_out -= 1;
                l = a.last_l * a.fade_out / FADE_FRAMES;
                r = a.last_r * a.fade_out / FADE_FRAMES;
            }
        }
        data[k * 2] = cast(s16) l;
        data[k * 2 + 1] = cast(s16) r;
    }
    atomic_add(*a.read_pos, cast(u64) n);
}

// The render thread's own context, copied from `base` (see
// audio_out_start_from).
audio_out_set_context :: (base: #Context) {
    a := *audio_out;
    // The render thread's own context and temporary storage. It used to push
    // runtime.main_ctx, the context the window procedure pushes too:
    // push_context makes that one struct the current context, so both
    // threads linked Jai's stack-trace nodes through it and each wrote into
    // the other's stack. The window thread then crashed at random (a
    // corrupted local, a return to a garbage address; more often with a
    // DualSense, whose reports run the window procedure hundreds of times a
    // second). Found 2026-11-30.
    a.ctx = base;
    if !a.temp.data  a.temp.data = alloc(64 * 1024);
    a.temp.size = 64 * 1024;
    a.ctx.temporary_storage = *a.temp;
}
