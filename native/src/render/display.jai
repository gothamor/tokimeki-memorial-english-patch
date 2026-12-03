// The game thread's side of the screen: at each vertical blank the display
// area of VRAM (PutDispEnv) becomes a BGRA image handed to the presenter
// on the main thread, the game is paced to the console's frame rate, and
// the controller state goes into the pad buffers the game gave InitPad.

FRAME_MAX_W :: 1024;
FRAME_MAX_H :: 512;
NTSC_FRAME_RATE :: 59.826;   // 263 lines, non-interlaced (psx-spx "GPU Timings")

Frame_Image :: struct {
    w, h:    s32;
    pixels:  [] u32;     // BGRA, FRAME_MAX_W per row
    serial:  u64;        // increments with each new frame
}

Screen_State :: struct {
    lock:       Mutex;
    latest:     Frame_Image;     // written by the game thread under the lock
    realtime:   bool;            // pace to the console's frame rate (a window is open)
    fast_until: u32;             // tkn play --fast-until: no pacing before this frame
    log_input:  bool;            // tkn play --log-input: print button changes
    hidden:     bool;            // tkn play --hidden: the window is never shown (tests on a shared desktop)
    last_buttons: u16;
    next_tick:  s64;             // QueryPerformanceCounter time of the next frame
    timer:      HANDLE;
    quit:       bool;
    menu_open:  bool;            // the settings page is open (main thread): the game waits between frames
    paused:     bool;            // the game thread is waiting for it to close
    // Fast-forward (the game thread's, read by the presenter and the sound):
    // 0 off, N times as fast, -1 as fast as it goes.
    fast:       s32;
    // Locked to the display (Frame pacing): the game's frame rate then, 0
    // while the game keeps its own clock.
    lock_rate:  float64;
    ff_latched: bool;            // switched on by a press (game.ff_toggle)
    ff_was_held: bool;
}


screen_init :: () {
    s := *runtime.screen;
    init(*s.lock);
    s.latest.pixels = NewArray(FRAME_MAX_W * FRAME_MAX_H, u32);
}

// The display area as BGRA (15-bit pixels, or 24-bit for movies).
capture_display :: () {
    g := gpu();
    s := *runtime.screen;
    // The TV shows the video mode's width and height, which libgpu's
    // PutDispEnv picks from the display rectangle (widths up to 280: 256,
    // 352: 320, 400: 368, 560: 512, else 640; heights over 256: 480), not
    // the rectangle itself: the opening movie's 288x192 is shown as 320x240
    // with the picture inside it.
    dw := cast(s64) g.disp.w; dh := cast(s64) g.disp.h;
    w: s64 = ifx dw <= 0 then 320 else ifx dw <= 280 then 256 else ifx dw <= 352 then 320 else ifx dw <= 400 then 368 else ifx dw <= 560 then 512 else 640;
    h: s64 = ifx dh > 256 then 480 else 240;
    lock(*s.lock);
    defer unlock(*s.lock);
    f := *s.latest;
    f.w = cast(s32) w; f.h = cast(s32) h;
    if !g.display_on {
        for y: 0..h - 1  memset(f.pixels.data + y * FRAME_MAX_W, 0, w * 4);
    } else if g.rgb24 {
        for y: 0..h - 1 {
            row := cast(*u8) vram_at(g.disp.x, g.disp.y + y);
            line := f.pixels.data + y * FRAME_MAX_W;
            for x: 0..w - 1 {
                // 24-bit pixels run on across the row's halfwords.
                p := cast(*u8) vram_at(g.disp.x + (x * 3) / 2, g.disp.y + y) + ((x * 3) & 1);
                r := cast(u32) p[0]; gg := cast(u32) p[1]; b := cast(u32) p[2];
                line[x] = 0xFF00_0000 | (r << 16) | (gg << 8) | b;
            }
        }
    } else {
        for y: 0..h - 1 {
            line := f.pixels.data + y * FRAME_MAX_W;
            for x: 0..w - 1 {
                c := cast(u32) vram_at(g.disp.x + x, g.disp.y + y).*;
                r := c & 0x1F; gg := (c >> 5) & 0x1F; b := (c >> 10) & 0x1F;
                r = (r << 3) | (r >> 2); gg = (gg << 3) | (gg >> 2); b = (b << 3) | (b >> 2);
                line[x] = 0xFF00_0000 | (r << 16) | (gg << 8) | b;
            }
        }
    }
    f.serial += 1;
    pacing_frame_made();
}

// TOKI_FRAME_STATS=1: every 5 s, how long the game's frames took (from one
// pace to the next, without the wait) and how many missed their tick. For
// comparing builds (the launcher's debug build ran the game choppily).
frame_stats_state: struct {
    checked, on: bool;
    last, start: s64;
    frames, late: s64;
    work_sum, work_max: float64;
};

frame_stats :: (now: s64, freq: s64, remaining: s64) {
    st := *frame_stats_state;
    if !st.checked { st.checked = true; st.on = env("TOKI_FRAME_STATS") == "1"; }
    if !st.on  return;
    if st.last {
        work := cast(float64) (now - st.last) * 1000 / freq;   // since the end of the last wait
        st.work_sum += work;
        st.work_max = max(st.work_max, work);
        st.frames += 1;
        if remaining <= 0  st.late += 1;
    } else st.start = now;
    if now - st.start >= 5 * freq && st.frames {
        print("[frames] % frames, work avg % ms, max % ms, late %, sound queued %\n", st.frames,
              formatFloat(st.work_sum / st.frames, trailing_width = 2), formatFloat(st.work_max, trailing_width = 1), st.late, audio_out_queued());
        st.frames = 0; st.late = 0; st.work_sum = 0; st.work_max = 0; st.start = now;
    }
    // The next frame's work starts when this wait ends: at the tick.
    st.last = ifx remaining > 0 then runtime.screen.next_tick else now;
}

// Wait for the next frame time (when a window shows the game).
pace_frame :: () {
    s := *runtime.screen;
    if s.fast_until && runtime.libetc.vblanks == s.fast_until  print("[ready] frame %, now at normal speed\n", s.fast_until);
    if !s.realtime || runtime.libetc.vblanks < s.fast_until  return;
    if s.fast < 0 { s.next_tick = 0; s.lock_rate = 0; return; }   // fast-forward, as fast as it goes
    freq: s64;
    QueryPerformanceFrequency_(*freq);
    // Following the display (render/pacing.jai): its vertical blank ticks
    // the frame, and the sound adjusts to the rate (audio_lock_step).
    if s.fast == 0 && pacing.locked {
        before, after: s64;
        QueryPerformanceCounter_(*before);
        frame_stats(before, freq, 1);
        pacing_wait_tick();
        QueryPerformanceCounter_(*after);
        frame_stats_state.last = after;   // the next frame's work starts at the tick
        s.lock_rate = pacing_lock_rate();
        s.next_tick = after;
        return;
    }
    s.lock_rate = 0;
    // The console's frame rate, nudged to keep the sound ring at its level
    // (audio/wasapi.jai, audio_pace_factor: at most 0.5%); fast-forward
    // divides it (the sound follows the game then, audio_out_frame).
    period := cast(s64) (cast(float64) freq / NTSC_FRAME_RATE * audio_pace_factor());
    if s.fast > 0  period = cast(s64) (cast(float64) freq / NTSC_FRAME_RATE / s.fast);
    now: s64;
    QueryPerformanceCounter_(*now);
    if !s.next_tick || now - s.next_tick > period * 4  s.next_tick = now;   // first frame, or far behind: resync
    s.next_tick += period;
    remaining := s.next_tick - now;
    frame_stats(now, freq, remaining);
    if remaining <= 0  return;
    // Sleep for most of it, then spin the last half millisecond.
    spin := freq / 2000;
    #if OS == .WINDOWS {
        if !s.timer  s.timer = CreateWaitableTimerExW(null, null, 0x2 /* HIGH_RESOLUTION */, 0x1F0003 /* TIMER_ALL_ACCESS */);
        if remaining > spin && s.timer {
            due: s64 = -((remaining - spin) * 10_000_000 / freq);   // relative, in 100 ns units
            SetWaitableTimer(s.timer, *due, 0, null, null, 0);
            WaitForSingleObject(s.timer, 0xFFFF_FFFF);
        }
    } else {
        if remaining > spin {
            wait := cast(s64) ((cast(float64) (remaining - spin) / freq) * 1_000_000_000);
            usleep(cast(u32) (wait / 1000));
        }
    }
    while true {
        QueryPerformanceCounter_(*now);
        if now >= s.next_tick  break;
    }
}

// The BIOS pad buffers (InitPad): status 0, ID 0x41 (digital pad), the
// buttons active low; port 2 has nothing plugged in.
// Scripted presses (tkn run --press FRAME:BUTTON[+BUTTON][*HOLD]): each
// holds its buttons for HOLD frames (default 6).
Scripted_Press :: struct { frame: u32; buttons: u16; hold: u32 = 6; }

parse_presses :: (text: string) -> [..] Scripted_Press, ok: bool {
    out: [..] Scripted_Press;
    names :: struct { name: string; bit: u16; }.[
        .{"up", PAD_UP}, .{"down", PAD_DOWN}, .{"left", PAD_LEFT}, .{"right", PAD_RIGHT},
        .{"circle", PAD_CIRCLE}, .{"cross", PAD_CROSS}, .{"square", PAD_SQUARE}, .{"triangle", PAD_TRIANGLE},
        .{"start", PAD_START}, .{"select", PAD_SELECT}, .{"l1", PAD_L1}, .{"r1", PAD_R1}, .{"l2", PAD_L2}, .{"r2", PAD_R2},
    ];
    for item: split(text, ",") {
        colon := find_index_from_left(item, #char ":");
        if colon <= 0  return out, false;
        p: Scripted_Press;
        p.frame = cast(u32) string_to_int(slice(item, 0, colon));
        rest := slice(item, colon + 1, item.count - colon - 1);
        star := find_index_from_left(rest, #char "*");
        if star >= 0 {
            p.hold = cast(u32) string_to_int(slice(rest, star + 1, rest.count - star - 1));
            rest = slice(rest, 0, star);
        }
        for b: split(rest, "+") {
            found := false;
            for names  if it.name == b { p.buttons |= it.bit; found = true; }
            if !found  return out, false;
        }
        array_add(*out, p);
    }
    return out, true;
}

update_pads :: () {
    b := *runtime.bios;
    if !b.pad_started  return;
    buttons := ifx runtime.screen.realtime then input_buttons() else cast(u16) 0;
    if runtime.screen.realtime  fast_forward_update(fast_forward_input(buttons));
    buttons &= 0xFFFF ^ (PAD_L3 | PAD_R3);   // the stick clicks aren't on the PlayStation's digital pad
    for runtime.presses {
        if runtime.libetc.vblanks >= it.frame && runtime.libetc.vblanks < it.frame + it.hold  buttons |= it.buttons;
    }
    if runtime.screen.log_input && buttons != runtime.screen.last_buttons {   // tkn play --log-input
        runtime.screen.last_buttons = buttons;
        print("[input] frame %:", runtime.libetc.vblanks);
        NAMES :: string.["select", "l3", "r3", "start", "up", "right", "down", "left", "l2", "r2", "l1", "r1", "triangle", "circle", "cross", "square"];
        for NAMES  if buttons & (1 << it_index)  print(" %", it);
        if !buttons  print(" (none)");
        print("\n");
    }
    p1 := guest_ptr(b.pad_buffers[0].addr, 6);
    if p1 && game_window.mouse_mode && runtime.screen.realtime {
        mouse_report(p1);
    } else if p1 {
        p1[0] = 0x00; p1[1] = 0x41;
        p1[2] = cast(u8) (~buttons & 0xFF);
        p1[3] = cast(u8) ((~buttons >> 8) & 0xFF);
    }
    p2 := guest_ptr(b.pad_buffers[1].addr, 2);
    if p2 { p2[0] = 0xFF; p2[1] = 0xFF; }
}

// The keys and gamepad that fast-forward, held now (the window procedure
// keeps the keys).
fast_forward_input :: (pads: u16) -> bool {
    vk := game_settings.hotkeys[Hotkey.FAST_FORWARD];
    if vk && vk < 256 && controllers.keys_down[vk]  return true;
    bit := PAD_FF_BITS[min(game_settings.pad_ff, PAD_FF_BITS.count - 1)];
    return bit && (pads & bit) != 0;
}

// Fast-forward from what's held now: while held, or switched on and off by
// presses (game.ff_toggle). Its speed is the setting's (0: as fast as the
// PC goes).
fast_forward_update :: (held: bool) {
    s := *runtime.screen;
    on: bool;
    if game_settings.ff_toggle {
        if held && !s.ff_was_held  s.ff_latched = !s.ff_latched;
        on = s.ff_latched;
    } else {
        on = held;
        s.ff_latched = false;
    }
    s.ff_was_held = held;
    speed: s32 = 0;
    if on  speed = ifx game_settings.ff_speed > 0 then game_settings.ff_speed else -1;
    if speed != s.fast  print("[fast] % at frame %\n", ifx speed > 0 then tprint("%x", speed) else ifx speed < 0 then "max" else "off", runtime.libetc.vblanks);
    s.fast = speed;
}

// The first port as a PlayStation Mouse (type 0x12: buttons, then X and
// Y movement as signed bytes). The game keeps its pointer at
// MOUSE_POINTER_X/Y, -150..140 and -100..100 around the middle of its
// 320x240 screen, moving it by each report's movement times its mouse
// speed (an Options setting) divided by 3 (0x80042CB0, game-internals
// §6c). The movement sent is what brings that pointer under the PC's
// pointer, read back every frame, so the two stay together whatever the
// speed and the window.
MOUSE_PORT_KIND  :: 0x800E71F4;   // u8: 0 while the game reads a mouse (1 a pad, 0xFF nothing)
MOUSE_SPEED      :: 0x800E71EF;   // u8
MOUSE_POINTER_X  :: 0x800E71FA;   // s16
MOUSE_POINTER_Y  :: 0x800E71FC;   // s16

mouse_report :: (p: *u8) {
    p[0] = 0x00; p[1] = 0x12; p[2] = 0xFF;
    p[3] = ~game_window.mouse_buttons;
    dx, dy: s32;
    kind := guest_ptr(MOUSE_PORT_KIND, 1);
    speed_p := guest_ptr(MOUSE_SPEED, 1);
    px := cast(*s16) guest_ptr(MOUSE_POINTER_X, 2);
    py := cast(*s16) guest_ptr(MOUSE_POINTER_Y, 2);
    if kind && kind.* == 0 && speed_p && px && py && game_window.width > 0 && game_window.height > 0 {
        fx, fy := pointer_in_picture(game_window.mouse_x, game_window.mouse_y);
        target_x := clamp(cast(s32) (fx * 320 + 0.5) - 160, -150, 140);
        target_y := clamp(cast(s32) (fy * 240 + 0.5) - 120, -100, 100);
        speed := cast(s32) speed_p.*;
        dx = mouse_step(target_x - cast(s32) px.*, speed);
        dy = mouse_step(target_y - cast(s32) py.*, speed);
    }
    p[4] = cast,no_check(u8) dx;
    p[5] = cast,no_check(u8) dy;
}

// A point of the window (client pixels) in the game's picture, 0..1 across
// and down: the picture is 4:3 and letterboxed as the presenter shows it,
// and through a TV as the CRT display draws it (crt_d3d11.jai: a PVM's
// whole lines, crt.hlsl's warp of a curved tube, then its overscan).
pointer_in_picture :: (x: s32, y: s32) -> float, float {
    ww := cast(float) game_window.width; wh := cast(float) game_window.height;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    look := *crt_looks[cast(s64) crt_preset];
    tv := crt_preset != .OFF;
    lines := cast(float) max(runtime.screen.latest.h, 240);
    if tv && look.whole_lines && vh >= 2 * lines { vh = cast(float) (cast(s64) (vh / lines)) * lines; vw = vh * 4 / 3; }
    u := (cast(float) x - (ww - vw) / 2) / vw;
    v := (cast(float) y - (wh - vh) / 2) / vh;
    if tv {
        if crt_curvature && !look.flat {
            cx := u * 2 - 1; cy := v * 2 - 1;
            u = cx * (1 + cy * cy * look.curvature[0]) * 0.5 + 0.5;
            v = cy * (1 + cx * cx * look.curvature[1]) * 0.5 + 0.5;
        }
        u = 0.5 + (u - 0.5) * (1 - look.overscan);
        v = 0.5 + (v - 0.5) * (1 - look.overscan);
    }
    return u, v;
}

// The report's movement that moves the game's pointer closest to `want`
// (it moves by movement * speed / 3, rounded toward zero).
mouse_step :: (want: s32, speed: s32) -> s32 {
    if !want || speed <= 0  return 0;
    guess := want * 3 / speed;
    best: s32 = 0; best_error := iabs(want);
    for m: guess - 1..guess + 1 {
        c := clamp(m, -128, 127);
        error := iabs(want - c * speed / 3);
        if error < best_error { best = c; best_error = error; }
    }
    return best;
}

#scope_file
#if OS == .WINDOWS {
    kernel32_screen :: #system_library "kernel32";
    CreateWaitableTimerExW :: (attributes: *void, name: *u16, flags: u32, access: u32) -> HANDLE #foreign kernel32_screen;
    SetWaitableTimer :: (timer: HANDLE, due: *s64, period: s32, routine: *void, arg: *void, resume: s32) -> s32 #foreign kernel32_screen;
    QueryPerformanceCounter_   :: (count: *s64) -> s32 #foreign kernel32_screen "QueryPerformanceCounter";
    QueryPerformanceFrequency_ :: (freq: *s64) -> s32 #foreign kernel32_screen "QueryPerformanceFrequency";
} else {
    QueryPerformanceCounter_   :: QueryPerformanceCounter;     // platform/win32_posix.jai
    QueryPerformanceFrequency_ :: QueryPerformanceFrequency;
}
