// Linux: the game's window and presenter without a disc (game_window_linux.jai,
// present_vulkan.jai, overlay_vulkan.jai). A synthetic frame (colour bars,
// 320x240) is shown through the real window, Vulkan swapchain and overlay,
// with a notification drawn by FreeType; then the window's picture is read
// back and checked: the bars letterboxed 4:3, the notification's pixels,
// fullscreen and back. Run it in a private session (tools/linux/session.sh),
// never on the desktop in use:
//
//   jai native/tests/window_test.jai && native/tests/window_test [OUT_DIR]

#load "../src/common.jai";

BARS :: u32.[0xFFFF_FFFF, 0xFFFF_FF00, 0xFF00_FFFF, 0xFF00_FF00, 0xFFFF_00FF, 0xFFFF_0000, 0xFF00_00FF, 0xFF00_0000];

// A saved PNG as 0xAARRGGBB words.
load_picture :: (path: string) -> s64, s64, [] u32, bool {
    data, ok := read_entire_file(path);
    if !ok  return 0, 0, .[], false;
    w, h, rgba, error := read_png(cast([] u8) data);
    if error.count  return 0, 0, .[], false;
    words := NewArray(w * h, u32);
    for i: 0..w * h - 1  words[i] = ((cast(u32) rgba[i * 4 + 3]) << 24) | ((cast(u32) rgba[i * 4]) << 16) | ((cast(u32) rgba[i * 4 + 1]) << 8) | (cast(u32) rgba[i * 4 + 2]);
    return w, h, words, true;
}

main :: () {
    #if OS != .LINUX { print("window_test is for Linux\n"); exit(0); }
    failures := 0;
    expect :: (ok: bool, what: string) #expand {
        if !ok { failures += 1; print("FAIL: %\n", what); }
        else print("ok: %\n", what);
    }
    args := get_command_line_arguments();
    dir := ifx args.count > 1 then args[1] else tprint("/tmp/window_test_%", getpid());
    make_directory_if_it_does_not_exist(dir, recursive = true);

    screen_init();
    s := *runtime.screen;
    s.latest.pixels = NewArray(FRAME_MAX_W * FRAME_MAX_H, u32);
    s.latest.w, s.latest.h = 320, 240;
    for y: 0..239  for x: 0..319  s.latest.pixels[y * FRAME_MAX_W + x] = BARS[x / 40];
    s.latest.serial = 1;
    s.realtime = true;

    // "hidden": as tkn play --hidden: never shown, the loop doesn't block,
    // the window's picture still drawn offscreen.
    if args.count > 2 && args[2] == "hidden" {
        s.hidden = true;
        expect(game_window_create("window test"), "the hidden window was made");
        expect(present_init(game_window.hwnd), "the presenter started");
        start := seconds_since_init();
        turns := 0;
        while seconds_since_init() - start < 1 { game_window_pump(); present_frame(); sleep_milliseconds(8); turns += 1; }
        print("% turns in 1 s, % presents, % x %\n", turns, present_count, game_window.width, game_window.height);
        expect(present_count == 0 && turns > 30, "nothing presented, the loop ran");
        expect(save_window_picture(tprint("%/hidden.png", dir)), "the picture of the hidden window");
        print("WAITING\n");
        sleep_milliseconds(1500);   // (the driver looks for the window meanwhile)
        if failures { print("% FAILED\n", failures); exit(1); }
        print("all passed\n");
        exit(0);
    }

    expect(game_window_create("window test"), "the window opened");
    print("backend %, % x % at % dpi\n", game_window.backend, game_window.width, game_window.height, game_window.dpi);
    expect(present_init(game_window.hwnd), "the presenter started");
    input_init(game_window.hwnd);

    run :: (seconds: float64) -> frames: s64 #expand {
        start := seconds_since_init();
        n := 0;
        while seconds_since_init() - start < seconds {
            if !game_window_pump()  break;
            present_frame();
            n += 1;
            reset_temporary_storage();
        }
        return n;
    }
    run(0.5);
    before := present_count;
    run(1.0);
    print("% presents in 1 s\n", present_count - before);
    expect(present_count - before >= 30 && present_count - before <= 250, "the window presents at the display's pace");

    check_picture :: (name: string) -> bool #expand {
        path := tprint("%/%.png", dir, name);
        if !save_window_picture(path) { print("couldn't save %\n", path); return false; }
        w, h, pixels, ok := load_picture(path);
        if !ok { print("couldn't read %\n", path); return false; }
        // The 4:3 picture, centred.
        vw := w; vh := w * 3 / 4;
        if vh > h { vh = h; vw = h * 4 / 3; }
        x0 := (w - vw) / 2; y0 := (h - vh) / 2;
        good := true;
        for bar: 0..7 {
            x := x0 + (bar * 2 + 1) * vw / 16;
            y := y0 + vh * 3 / 4;   // under the notification
            p := pixels[y * w + x] | 0xFF00_0000;
            if p != BARS[bar] { print("% bar %: % at %,%, wanted %\n", name, bar, formatInt(p, base = 16), x, y, formatInt(BARS[bar], base = 16)); good = false; }
        }
        // Outside the picture: black bars (when the window isn't 4:3).
        if x0 > 2 && (pixels[(h / 2) * w + 1] & 0xFFFFFF) != 0 { print("% left of the picture isn't black\n", name); good = false; }
        if y0 > 2 && (pixels[1 * w + w / 2] & 0xFFFFFF) != 0 { print("% above the picture isn't black\n", name); good = false; }
        print("% %x%\n", path, w, h);
        return good;
    }
    expect(check_picture("window"), "the frame is shown 4:3 with point sampling");

    // A notification: the overlay's text from FreeType, over the bars.
    game_notify("Window test", "Notification text");
    run(0.5);
    ok := save_window_picture(tprint("%/notify.png", dir));
    expect(ok, "the picture with a notification was saved");
    if ok {
        w, h, plain, ok1 := load_picture(tprint("%/window.png", dir));
        w2, h2, with, ok2 := load_picture(tprint("%/notify.png", dir));
        changed := 0;
        seen: Table(u32, bool);
        if ok1 && ok2 && w == w2 && h == h2 {
            for y: 0..h / 5  for x: 0..w - 1 {
                a := plain[y * w + x]; b := with[y * w + x];
                if a != b { changed += 1; table_set(*seen, b, true); }
            }
        }
        print("% pixels changed at the top, % colours\n", changed, seen.count);
        expect(changed > 5000 && seen.count > 100, "the notification is drawn, its text antialiased");
    }

    // The CRT display: every TV through crt.hlsl's passes. Each picture is
    // lit across the 4:3 area (not black, not the plain bars).
    for name, i: CRT_PRESET_NAMES {
        if i == 0  continue;
        crt_set_preset(cast(Crt_Preset) i);
        run(0.3);
        path := tprint("%/crt_%.png", dir, name);
        if !save_window_picture(path) { expect(false, tprint("the % picture was saved", name)); continue; }
        w, h, pixels, ok := load_picture(path);
        _, _, plain, _ := load_picture(tprint("%/window.png", dir));
        lit, differ := 0, 0;
        y := h / 2;
        for x: 0..w - 1 {
            p := pixels[y * w + x];
            if ((p >> 16) & 0xFF) + ((p >> 8) & 0xFF) + (p & 0xFF) > 60  lit += 1;
            if plain.count == pixels.count && p != plain[y * w + x]  differ += 1;
        }
        print("% %: % of % lit in the middle row, % differ from the plain picture\n", name, path, lit, w, differ);
        expect(ok && lit > w / 2 && differ > w / 2, tprint("the % TV draws the picture", name));
    }

    // The beam simulator (forced, as with TOKI_BEAM_SHOTS; this display is
    // under 100 Hz): 2.4 refreshes a CRT frame, each lighting its band.
    crt_set_preset(.TRINITRON);
    run(0.3);
    count := save_beam_pictures(dir, 2.4);
    expect(count == 3, tprint("three refreshes drawn (%)", count));
    for k: 0..count - 1 {
        w, h, pixels, ok := load_picture(tprint("%/beam_%.png", dir, k));
        if !ok  continue;
        sums: [3] s64;
        for y: 0..h - 1  for x: 0..w - 1 {
            p := pixels[y * w + x];
            sums[min(y * 3 / h, 2)] += ((p >> 16) & 0xFF) + ((p >> 8) & 0xFF) + (p & 0xFF);
        }
        brightest := 0;
        for 1..2  if sums[it] > sums[brightest]  brightest = it;
        print("beam %: thirds % % %\n", k, sums[0] / (w * h / 3), sums[1] / (w * h / 3), sums[2] / (w * h / 3));
        expect(brightest == k, tprint("refresh % lights band %", k, k));
    }
    crt_set_preset(.OFF);

    // Frame pacing: the pacing thread measures the display's rate from the
    // clock (display_output_linux.jai).
    run(1.5);
    want := game_window_refresh_hz();
    print("pacing measured % Hz, the display %\n", pacing.hz, want);
    expect(want > 0 && pacing.hz > want * 0.99 && pacing.hz < want * 1.01, "the pacing thread follows the display's clock");

    // Fullscreen and back.
    before_w, before_h := game_window.width, game_window.height;
    toggle_fullscreen(save = false);
    run(1.0);
    print("fullscreen: % x %\n", game_window.width, game_window.height);
    // (A tiling compositor's window may already fill the output.)
    expect(game_window.fullscreen, "the compositor made the window fullscreen");
    expect(check_picture("fullscreen"), "the frame is letterboxed in fullscreen");
    toggle_fullscreen(save = false);
    run(1.0);
    print("back: % x %\n", game_window.width, game_window.height);
    expect(!game_window.fullscreen && game_window.width == before_w && game_window.height == before_h, "back to the window's size");

    // With "input": real events through the compositor for 20 s (a driver
    // sends them: docs/testing.md "Testing on Linux"): the Down key as the
    // D-pad, F11, Esc opening the "Paused" card and a click closing it, the
    // pointer moving.
    if args.count > 2 && args[2] == "input" {
        print("INPUT READY\n");
        down, opened, closed_again := false, false, false;
        toggles, moves := 0, 0;
        was_full := game_window.fullscreen;
        last_x := game_window.mouse_x;
        start := seconds_since_init();
        while seconds_since_init() - start < 20 {
            if !game_window_pump()  break;
            present_frame();
            if input_buttons() & PAD_DOWN  down = true;
            if game_window.fullscreen != was_full { was_full = game_window.fullscreen; toggles += 1; }
            if overlay_menu_open()  opened = true;
            else if opened  closed_again = true;
            if game_window.mouse_x != last_x { last_x = game_window.mouse_x; moves += 1; }
            reset_temporary_storage();
        }
        print("input: down %, fullscreen toggles %, card opened %, closed %, pointer moves %\n", down, toggles, opened, closed_again, moves);
        expect(down, "the Down key reached the game as the D-pad");
        expect(toggles >= 2, "F11 went fullscreen and back");
        expect(opened && closed_again, "Esc opened the card and a click closed it");
        expect(moves >= 2, "the pointer's moves arrived");
    }

    if failures { print("% FAILED\n", failures); exit(1); }
    print("all passed\n");
    exit(0);
}
