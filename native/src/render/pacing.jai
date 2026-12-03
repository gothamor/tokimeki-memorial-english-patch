// Frame pacing (docs/native-port.md "Frame pacing"): when the game's
// frames reach the screen.
//
// The console shows 59.826 frames a second (263 lines a frame); PC
// displays refresh at their own rate, so a game on its own clock has its
// frames shown for one refresh, sometimes two (at 60 Hz, a repeated frame
// every 6 seconds; at 144 Hz, two and three refreshes in turn): a judder
// on every scroll. Three ways (game.pacing, Control Panel ▸ Game ▸ Display):
//
//   Automatic  when the display's refresh is within 1% of a multiple of
//              59.826 Hz (59.94, 60, 120, 180, 240 Hz), the game follows
//              it: a game frame every N refreshes, ticked by this file's
//              thread on the monitor's vertical blank, and presented right
//              after it's made, so every frame stays on screen exactly N
//              refreshes. The game then runs at the display's rate (0.29%
//              fast at 60 Hz); the sound is resampled by that difference,
//              steered by its ring's level (wasapi.jai, audio_lock_step).
//              Otherwise the console's own clock, as below.
//   Variable   the console's own clock, and each frame presented as soon as
//   refresh    it's made and only then, so a G-SYNC or FreeSync display
//              refreshes at the game's own 59.826 Hz.
//   Console's  the console's own clock (pace_frame, display.jai), the
//   clock      newest frame presented every refresh: the old behaviour.
//
// The vertical blank is the monitor's (IDXGIOutput::WaitForVBlank), so it
// ticks with the window hidden or minimized, and while Windows holds the
// window thread in a drag. The presenter keeps one frame queued
// (SetMaximumFrameLatency(1)), not three: about two frames less latency.

pacing: struct {
    started:    bool;
    thread:     HANDLE;
    tick:       HANDLE;        // a semaphore: game frames that may start (locked); none are lost when the thread wakes late
    frame:      HANDLE;        // auto-reset: the game thread made a new frame
    lock:       Mutex;
    output:     *Display_Output;  // the window's monitor (the window thread swaps it)
    // The vblank thread's, read by the others.
    hz:         float64;       // the display's refresh, measured (0 until it's known)
    n:          s32;           // refreshes per game frame when they fit, else 0
    locked:     bool;          // the game follows the display now
    step:       float64;       // refreshes per game frame while locked (n, or the beam's fph)
    beam_fph:   float64;       // the CRT beam simulator is on: refreshes per CRT frame (else 0)
    vcount:     s64;           // the vertical blanks counted
    crt_frames: s64;           // game (CRT) frames started on the display's clock
    raster:     float64;       // how far the last blank is into the current one, 0..1
    refresh:    HANDLE;        // auto-reset: a vertical blank (the beam simulator presents each)
    ctx:        #Context;
    temp:       Temporary_Storage;
};

pacing_root_trace: Stack_Trace_Node;

// The window thread, once the presenter is up: start ticking on `output`'s
// vertical blank.
pacing_start :: (output: *Display_Output) {
    p := *pacing;
    if p.started  return;
    p.started = true;
    init(*p.lock);
    p.output = output;
    p.tick = CreateSemaphoreW_p(null, 0, 3, null);
    p.frame = CreateEventW_p(null, 0, 0, null);
    p.refresh = CreateEventW_p(null, 0, 0, null);
    p.ctx = runtime.main_ctx;
    p.temp.data = alloc(16 * 1024);
    p.temp.size = 16 * 1024;
    p.ctx.temporary_storage = *p.temp;
    p.ctx.stack_trace = *pacing_root_trace;   // never the window thread's nodes
    proc :: (param: *void) -> u32 #c_call {
        push_context pacing.ctx { pacing_thread(); }
        return 0;
    }
    p.thread = CreateThread(null, 0, cast(*void) proc, null, 0, null);
    SetThreadPriority_p(p.thread, 2 /* THREAD_PRIORITY_HIGHEST */);   // its wake is the frame's timing
}

// The window thread: the window may be on another monitor now.
pacing_set_output :: (output: *Display_Output) {
    p := *pacing;
    if !p.started || !output  return;
    lock(*p.lock);
    old := p.output;
    p.output = output;
    unlock(*p.lock);
    if old && old != output  display_output_release(old);
}

// The game thread, each frame (pace_frame): wait for the display's tick
// when the game follows it. False when it doesn't (the caller keeps the
// console's clock).
pacing_wait_tick :: () -> bool {
    p := *pacing;
    if !p.started || !p.locked  return false;
    WaitForSingleObject(p.tick, 200);
    return true;
}

// The game thread, after a pause: the ticks that came meanwhile are dropped
// (else the game would run them at once).
pacing_drain :: () {
    if !pacing.started  return;
    while WaitForSingleObject(pacing.tick, 0) == 0 {}
}

// The game's frame rate while locked (0 otherwise).
pacing_lock_rate :: () -> float64 {
    p := *pacing;
    if !p.started || !p.locked || p.step <= 0  return 0;
    return p.hz / p.step;
}

// The game thread made a frame (capture_display).
pacing_frame_made :: () { if pacing.started  SetEvent_p(pacing.frame); }

// The window thread, before presenting: wait for the game's next frame
// when that's what decides the timing (locked: up to 60% of a refresh, so
// a refresh without a new frame still presents; variable refresh: up to
// 25 ms). True when a new frame came.
pacing_wait_frame :: () -> bool {
    p := *pacing;
    if !p.started  return false;
    if p.locked && p.hz > 0  return WaitForSingleObject(p.frame, cast(u32) (600 / p.hz) + 1) == 0;
    if game_settings.pacing == .VRR  return WaitForSingleObject(p.frame, 25) == 0;
    return false;
}

// The beam simulator (beam.hlsl) runs: wait for the next vertical blank,
// and say which it was.
pacing_wait_refresh :: () -> s64 {
    WaitForSingleObject(pacing.refresh, 50);
    return pacing.vcount;
}

// The beam simulator can run: on, and a display of 100 Hz or more.
beam_wanted :: () -> bool { return pacing.started && pacing.beam_fph > 0; }

// In words, for the Display tab ("59.94 Hz: the game follows it").
pacing_status :: () -> string {
    p := *pacing;
    if !p.started || p.hz <= 0  return "";
    whole := cast(s64) (p.hz + 0.5);
    hz := ifx abs_f64(p.hz - whole) < 0.05 then tprint("%", whole) else tprint("%", formatFloat(p.hz, trailing_width = 2, zero_removal = .NO));
    if p.beam_fph > 0  return tprint("This display runs at % Hz: the beam simulator draws each frame over % refreshes.", hz, formatFloat(p.beam_fph, trailing_width = 2, zero_removal = .NO));
    if p.locked  return tprint("This display runs at % Hz: the game follows it, a frame every % refresh%.", hz, p.n, ifx p.n == 1 then "" else "es");
    if game_settings.pacing == .VRR  return tprint("This display runs at % Hz; the game keeps the console's 59.83 frames a second.", hz);
    if p.n > 0  return tprint("This display runs at % Hz, which the game could follow (Automatic).", hz);
    return tprint("This display runs at % Hz, not a multiple of the console's 59.83: the game keeps its own clock.", hz);
}

#scope_file

pacing_thread :: () {
    p := *pacing;
    freq, last: s64;
    QueryPerformanceFrequency_p(*freq);
    period: float64;       // seconds per refresh, smoothed
    samples := 0;
    count: s64;            // refreshes counted
    phase: float64;        // refreshes into the current game (CRT) frame
    window_at, window_count: s64;
    reported_hz: float64;
    reported_locked := false;
    stats_on := env("TOKI_FRAME_STATS") == "1";
    stats_at, stats_count, released: s64;
    while true {
        lock(*p.lock);
        output := p.output;
        if output  display_output_keep(output);
        unlock(*p.lock);
        ok := output && display_output_wait_blank(output);
        if output  display_output_release(output);
        if !ok { sleep_milliseconds(16); last = 0; continue; }
        now: s64;
        QueryPerformanceCounter_p(*now);
        // The refresh rate, from the time between blanks (a blank the
        // thread slept through counts as the refreshes it covered; a wake
        // that's only late isn't one: the next one comes early).
        k: s64 = 1;
        if last {
            dt := cast(float64) (now - last) / freq;
            // WaitForVBlank sometimes returns again within the same blank.
            if period > 0 && dt < period * 0.5  continue;
            if period > 0 && dt > period * 1.6  k = max(1, cast(s64) (dt / period + 0.5));
            if samples < 60 && dt > 0.002 && dt < 0.05 { period = (period * samples + dt) / (samples + 1); samples += 1; }
        }
        last = now;
        count += k;
        if samples < 60  continue;
        // The rate itself from blanks counted over 8 seconds of the clock
        // (one wake's lateness doesn't move it); the first guess until then.
        if !window_at { window_at = now; window_count = count; }
        if now - window_at >= 8 * freq {
            period = (cast(float64) (now - window_at) / freq) / cast(float64) (count - window_count);
            window_at = now; window_count = count;
        }
        p.hz = 1 / period;
        n := cast(s32) (p.hz / NTSC_FRAME_RATE + 0.5);
        fits := n >= 1 && abs_f64(p.hz / n / NTSC_FRAME_RATE - 1) < 0.01;
        p.n = ifx fits then n else 0;
        // The beam simulator (game.beam, 100 Hz and more) paces the game
        // itself: a CRT frame every fph refreshes, a whole number when the
        // display fits (n), else the display's rate over the console's.
        beam_on := game_settings.beam && runtime.screen.realtime && p.hz >= 100;
        step := cast(float64) n;
        if beam_on && !(fits && n >= 2)  step = p.hz / NTSC_FRAME_RATE;
        p.beam_fph = ifx beam_on then step else 0;
        locked := (fits && game_settings.pacing == .AUTO && runtime.screen.realtime) || beam_on;
        p.step = step;
        p.locked = locked;
        // A game frame starts on each blank where the CRT frame changes:
        // `phase` counts refreshes into the CRT frame (a step that moves a
        // little as the rate is measured never jumps it).
        phase += cast(float64) k;
        frames: s64 = 0;
        while phase >= step - 0.0001 { phase -= step; frames += 1; }
        if phase < 0  phase = 0;
        p.crt_frames += frames;
        p.raster = phase / step;
        if locked && frames > 0 {
            ReleaseSemaphore_p(p.tick, cast(s32) min(frames, 2), null);
            released += frames;
        }
        // TOKI_FRAME_STATS=1: blanks counted and frames released every 5 s.
        if stats_on {
            if !stats_at { stats_at = now; stats_count = count; released = 0; }
            if now - stats_at >= 5 * freq {
                print("[blanks] % in % s, % frames released\n", count - stats_count, formatFloat(cast(float64) (now - stats_at) / freq, trailing_width = 3), released);
                stats_at = now; stats_count = count; released = 0;
            }
        }
        p.vcount = count;
        SetEvent_p(p.refresh);
        if abs_f64(p.hz - reported_hz) > 0.5 || locked != reported_locked {
            print("[pacing] display % Hz: %\n", formatFloat(p.hz, trailing_width = 3),
                  ifx locked then tprint("the game follows it, a frame every % refresh(es)%", formatFloat(step, trailing_width = 3), ifx beam_on then " (the beam simulator)" else "") else "the game keeps the console's clock");
            reported_hz = p.hz;
            reported_locked = locked;
        }
        reset_temporary_storage();
    }
}

abs_f64 :: (x: float64) -> float64 { return ifx x < 0 then -x else x; }

// The monitor whose vertical blanks the thread waits for.
#if OS == .WINDOWS {
    Display_Output :: IDXGIOutput;
    display_output_keep       :: (o: *Display_Output) { IUnknown_AddRef(o); }
    display_output_release    :: (o: *Display_Output) { IUnknown_Release(o); }
    display_output_wait_blank :: (o: *Display_Output) -> bool { return SUCCEEDED(IDXGIOutput_WaitForVBlank(o)); }
} else {
    // macOS: not yet (NEXT_STEPS.md, macOS M4: CVDisplayLink's callbacks);
    // pacing_start isn't called there, so the game keeps the console's clock.
    Display_Output :: void;
    display_output_keep       :: (o: *Display_Output) {}
    display_output_release    :: (o: *Display_Output) {}
    display_output_wait_blank :: (o: *Display_Output) -> bool { return false; }
}

#if OS == .WINDOWS {
    kernel32_pacing :: #system_library "kernel32";
    CreateEventW_p :: (attributes: *void, manual_reset: s32, initial: s32, name: *u16) -> HANDLE #foreign kernel32_pacing "CreateEventW";
    SetEvent_p :: (event: HANDLE) -> s32 #foreign kernel32_pacing "SetEvent";
    CreateSemaphoreW_p :: (attributes: *void, initial: s32, maximum: s32, name: *u16) -> HANDLE #foreign kernel32_pacing "CreateSemaphoreW";
    ReleaseSemaphore_p :: (semaphore: HANDLE, count: s32, previous: *s32) -> s32 #foreign kernel32_pacing "ReleaseSemaphore";
    SetThreadPriority_p :: (thread: HANDLE, priority: s32) -> s32 #foreign kernel32_pacing "SetThreadPriority";
    QueryPerformanceCounter_p   :: (count: *s64) -> s32 #foreign kernel32_pacing "QueryPerformanceCounter";
    QueryPerformanceFrequency_p :: (freq: *s64) -> s32 #foreign kernel32_pacing "QueryPerformanceFrequency";
} else {   // platform/win32_posix.jai
    CreateEventW_p      :: CreateEventW;
    SetEvent_p          :: SetEvent;
    CreateSemaphoreW_p  :: CreateSemaphoreW;
    ReleaseSemaphore_p  :: ReleaseSemaphore;
    SetThreadPriority_p :: SetThreadPriority;
    QueryPerformanceCounter_p   :: QueryPerformanceCounter;
    QueryPerformanceFrequency_p :: QueryPerformanceFrequency;
}
