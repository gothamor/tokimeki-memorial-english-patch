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
}

// Digital pad buttons, as the pad reports them (active low in the buffer).
PAD_SELECT :: 0x0001; PAD_L3 :: 0x0002; PAD_R3 :: 0x0004; PAD_START :: 0x0008;
PAD_UP :: 0x0010; PAD_RIGHT :: 0x0020; PAD_DOWN :: 0x0040; PAD_LEFT :: 0x0080;
PAD_L2 :: 0x0100; PAD_R2 :: 0x0200; PAD_L1 :: 0x0400; PAD_R1 :: 0x0800;
PAD_TRIANGLE :: 0x1000; PAD_CIRCLE :: 0x2000; PAD_CROSS :: 0x4000; PAD_SQUARE :: 0x8000;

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
        print("[frames] % frames, work avg % ms, max % ms, late %\n", st.frames,
              formatFloat(st.work_sum / st.frames, trailing_width = 2), formatFloat(st.work_max, trailing_width = 1), st.late);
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
    freq: s64;
    QueryPerformanceFrequency_(*freq);
    period := cast(s64) (cast(float64) freq / NTSC_FRAME_RATE);
    now: s64;
    QueryPerformanceCounter_(*now);
    if !s.next_tick || now - s.next_tick > period * 4  s.next_tick = now;   // first frame, or far behind: resync
    s.next_tick += period;
    remaining := s.next_tick - now;
    frame_stats(now, freq, remaining);
    if remaining <= 0  return;
    // Sleep for most of it, then spin the last half millisecond.
    if !s.timer  s.timer = CreateWaitableTimerExW(null, null, 0x2 /* HIGH_RESOLUTION */, 0x1F0003 /* TIMER_ALL_ACCESS */);
    spin := freq / 2000;
    if remaining > spin && s.timer {
        due: s64 = -((remaining - spin) * 10_000_000 / freq);   // relative, in 100 ns units
        SetWaitableTimer(s.timer, *due, 0, null, null, 0);
        WaitForSingleObject(s.timer, 0xFFFF_FFFF);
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
    p1 := guest_ptr(b.pad_buffers[0].addr, 4);
    if p1 {
        p1[0] = 0x00; p1[1] = 0x41;
        p1[2] = cast(u8) (~buttons & 0xFF);
        p1[3] = cast(u8) ((~buttons >> 8) & 0xFF);
    }
    p2 := guest_ptr(b.pad_buffers[1].addr, 2);
    if p2 { p2[0] = 0xFF; p2[1] = 0xFF; }
}

#scope_file
kernel32_screen :: #system_library "kernel32";
CreateWaitableTimerExW :: (attributes: *void, name: *u16, flags: u32, access: u32) -> HANDLE #foreign kernel32_screen;
SetWaitableTimer :: (timer: HANDLE, due: *s64, period: s32, routine: *void, arg: *void, resume: s32) -> s32 #foreign kernel32_screen;
QueryPerformanceCounter_   :: (count: *s64) -> s32 #foreign kernel32_screen "QueryPerformanceCounter";
QueryPerformanceFrequency_ :: (freq: *s64) -> s32 #foreign kernel32_screen "QueryPerformanceFrequency";
