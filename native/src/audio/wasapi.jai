// Sound output through WASAPI (Windows audio sessions), written against
// the COM interfaces directly: the default render endpoint in shared mode,
// 44.1 kHz 16-bit stereo, Windows' own converter to the device's mix
// format (AUTOCONVERTPCM). A render thread waits on the buffer event and
// copies from a ring buffer that the game thread fills once a frame
// (audio/spu.jai). When the device goes away (unplugged, default device
// changed) the stream is opened again on the new default.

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
    thread:     HANDLE;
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

// The same from a process that has no runtime (the launcher's music player):
// `base` is copied, so the render thread never shares a context struct.
audio_out_start_from :: (base: #Context) {
    a := *audio_out;
    if a.running  return;
    a.running = true;
    a.write_pos = 0;
    a.read_pos = 0;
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
    proc :: (param: *void) -> u32 #c_call {
        push_context audio_out.ctx {
            audio_thread();
        }
        return 0;
    }
    a.thread = CreateThread(null, 0, cast(*void) proc, null, 0, null);
}

// Stops the render thread and closes the device: it wakes at least every
// 200 ms (a second when there's no device), so this can wait that long.
// Not for the UI thread (the music player calls it from its own).
audio_out_stop :: () {
    a := *audio_out;
    if !a.running  return;
    a.running = false;
    if a.thread {
        WaitForSingleObject(a.thread, INFINITE);
        CloseHandle(a.thread);
        a.thread = null;
    }
    a.read_pos = a.write_pos;
}

#scope_file

kernel32_audio :: #system_library "kernel32";
ole32_audio    :: #system_library "ole32";
CoInitializeEx_  :: (reserved: *void, flags: u32) -> HRESULT #foreign ole32_audio "CoInitializeEx";
CoCreateInstance_ :: (clsid: *GUID, outer: *void, cls_context: u32, iid: *GUID, out: **void) -> HRESULT #foreign ole32_audio "CoCreateInstance";
CoTaskMemFree_   :: (p: *void) #foreign ole32_audio "CoTaskMemFree";
CreateEventW_    :: (attributes: *void, manual_reset: s32, initial: s32, name: *u16) -> HANDLE #foreign kernel32_audio "CreateEventW";
Sleep_           :: (ms: u32) #foreign kernel32_audio "Sleep";

CLSCTX_ALL_ :: 0x17;
AUDCLNT_SHAREMODE_SHARED :: 0;
AUDCLNT_STREAMFLAGS_EVENTCALLBACK :: 0x0004_0000;
AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM :: 0x8000_0000;
AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY :: 0x0800_0000;

WAVEFORMATEX_ :: struct {
    format_tag:      u16;
    channels:        u16;
    samples_per_sec: u32;
    avg_bytes_per_sec: u32;
    block_align:     u16;
    bits_per_sample: u16;
    size:            u16;
}

// A COM object: a pointer to its vtable. Methods are called by slot.
Com :: struct { vtable: *[32] *void; }

method :: (o: *Com, slot: s64, $T: Type) -> T { return cast(T) o.vtable.*[slot]; }
com_release :: (o: **Com) {
    if o.* {
        release := method(o.*, 2, #type (this: *Com) -> u32 #c_call);
        release(o.*);
        o.* = null;
    }
}

// IMMDeviceEnumerator: 4 GetDefaultAudioEndpoint. IMMDevice: 3 Activate.
// IAudioClient: 3 Initialize, 4 GetBufferSize, 6 GetCurrentPadding,
// 10 Start, 11 Stop, 13 SetEventHandle, 14 GetService.
// IAudioRenderClient: 3 GetBuffer, 4 ReleaseBuffer.

Stream :: struct {
    enumerator: *Com;
    device:     *Com;
    client:     *Com;
    render:     *Com;
    event:      HANDLE;
    buffer_frames: u32;
}

open_stream :: (s: *Stream) -> bool {
    clsid := uid("BCDE0395-E52F-467C-8E3D-C4579291692E");   // MMDeviceEnumerator
    iid_enum := uid("A95664D2-9614-4F35-A746-DE8DB63617E6");
    iid_client := uid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
    iid_render := uid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2");
    if FAILED(CoCreateInstance_(*clsid, null, CLSCTX_ALL_, *iid_enum, xx *s.enumerator))  return false;
    get_default := method(s.enumerator, 4, #type (this: *Com, flow: s32, role: s32, device: **Com) -> HRESULT #c_call);
    if FAILED(get_default(s.enumerator, 0 /* eRender */, 1 /* eMultimedia */, *s.device))  return false;
    activate := method(s.device, 3, #type (this: *Com, iid: *GUID, cls_context: u32, params: *void, out: **Com) -> HRESULT #c_call);
    if FAILED(activate(s.device, *iid_client, CLSCTX_ALL_, null, *s.client))  return false;

    format: WAVEFORMATEX_;
    format.format_tag = 1;   // PCM
    format.channels = 2;
    format.samples_per_sec = AUDIO_RATE;
    format.bits_per_sample = 16;
    format.block_align = 4;
    format.avg_bytes_per_sec = AUDIO_RATE * 4;
    initialize := method(s.client, 3, #type (this: *Com, mode: s32, flags: u32, duration: s64, period: s64, format: *WAVEFORMATEX_, session: *GUID) -> HRESULT #c_call);
    flags: u32 = AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    if FAILED(initialize(s.client, AUDCLNT_SHAREMODE_SHARED, flags, 400_000 /* 40 ms in 100 ns */, 0, *format, null))  return false;
    get_size := method(s.client, 4, #type (this: *Com, frames: *u32) -> HRESULT #c_call);
    if FAILED(get_size(s.client, *s.buffer_frames))  return false;
    if !s.event  s.event = CreateEventW_(null, 0, 0, null);
    set_event := method(s.client, 13, #type (this: *Com, event: HANDLE) -> HRESULT #c_call);
    if FAILED(set_event(s.client, s.event))  return false;
    get_service := method(s.client, 14, #type (this: *Com, iid: *GUID, out: **Com) -> HRESULT #c_call);
    if FAILED(get_service(s.client, *iid_render, *s.render))  return false;
    start := method(s.client, 10, #type (this: *Com) -> HRESULT #c_call);
    return SUCCEEDED(start(s.client));
}

close_stream :: (s: *Stream) {
    if s.client {
        stop := method(s.client, 11, #type (this: *Com) -> HRESULT #c_call);
        stop(s.client);
    }
    com_release(*s.render);
    com_release(*s.client);
    com_release(*s.device);
    com_release(*s.enumerator);
}

// Fill what the device can take; false when the device is gone.
feed :: (s: *Stream) -> bool {
    a := *audio_out;
    padding: u32;
    get_padding := method(s.client, 6, #type (this: *Com, frames: *u32) -> HRESULT #c_call);
    if FAILED(get_padding(s.client, *padding))  return false;
    want := s.buffer_frames - padding;
    if !want  return true;
    data: *s16;
    get_buffer := method(s.render, 3, #type (this: *Com, frames: u32, data: **s16) -> HRESULT #c_call);
    if FAILED(get_buffer(s.render, want, *data))  return false;
    have := cast(s64) (a.write_pos - a.read_pos);
    if !a.primed && have >= AUDIO_TARGET { a.primed = true; a.fade_in = 0; }
    n: s64;
    for k: 0..cast(s64) want - 1 {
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
    release_buffer := method(s.render, 4, #type (this: *Com, frames: u32, flags: u32) -> HRESULT #c_call);
    release_buffer(s.render, want, ifx a.muted then cast(u32) 2 /* AUDCLNT_BUFFERFLAGS_SILENT */ else 0);
    return true;
}

audio_thread :: () {
    CoInitializeEx_(null, 0 /* COINIT_MULTITHREADED */);
    s: Stream;
    while audio_out.running {
        if !open_stream(*s) {
            close_stream(*s);
            // No device (or none usable): drop what the game queues, try again later.
            audio_out.read_pos = audio_out.write_pos;
            Sleep_(1000);
            continue;
        }
        audio_out.primed = false;   // a new device starts from silence
        audio_out.open = true;
        while audio_out.running {
            WaitForSingleObject(s.event, 200);
            if !feed(*s)  break;   // device lost: reopen on the current default
        }
        audio_out.open = false;
        close_stream(*s);
    }
}
