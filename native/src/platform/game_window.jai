// The game's window (Windows): a resizable window the presenter draws
// into, the keyboard as the first controller, and Raw Input from gamepads
// (input/input.jai). Runs on the main thread; the game runs on its own.
//
// Keys (Japanese convention, as the test harness: C = Circle confirms,
// X = Cross goes back): arrows D-pad, C Circle, X Cross, S Square,
// D Triangle, Enter Start, Backspace Select, Q L1, W R1, E L2, R R2.
// F11 or Alt+Enter: fullscreen. Esc: the settings page (render/overlay.jai;
// it pauses the game and takes the keys and the mouse while it's open).
// F4: the next TV (the CRT display), Shift+F4 its curvature, F5 its colour
// temperature; each shows a notification.

#scope_file
user32_game :: #system_library "user32";
GetDpiForWindow_ :: (hwnd: HWND) -> u32 #foreign user32_game "GetDpiForWindow";
SetProcessDpiAwarenessContext_ :: (value: *void) -> BOOL #foreign user32_game "SetProcessDpiAwarenessContext";
GetWindowLongPtrW :: (hwnd: HWND, index: s32) -> s64 #foreign user32_game;
SetForegroundWindow :: (hwnd: HWND) -> BOOL #foreign user32_game;
AllowSetForegroundWindow_ :: (pid: u32) -> BOOL #foreign user32_game "AllowSetForegroundWindow";
GetKeyState_ :: (vk: s32) -> s16 #foreign user32_game "GetKeyState";
#scope_export

// Ending: the game is in front, and Windows only lets the process in front
// hand the foreground on. Allowing it lets the launcher (which started the
// game) come back to the front by itself, without tricks.
game_allow_foreground :: () { AllowSetForegroundWindow_(0xFFFF_FFFF); }   // ASFW_ANY

Game_Window :: struct {
    hwnd:        HWND;
    width, height: s32;
    resized:     bool;
    fullscreen:  bool;
    saved_style: s64;
    saved_rect:  RECT;
}

game_window: Game_Window;

KEY_MAP :: struct { vk: u32; button: u16; }
KEYS :: KEY_MAP.[
    .{0x26, PAD_UP}, .{0x27, PAD_RIGHT}, .{0x28, PAD_DOWN}, .{0x25, PAD_LEFT},
    .{0x43 /* C */, PAD_CIRCLE}, .{0x58 /* X */, PAD_CROSS}, .{0x53 /* S */, PAD_SQUARE}, .{0x44 /* D */, PAD_TRIANGLE},
    .{0x0D /* Enter */, PAD_START}, .{0x08 /* Backspace */, PAD_SELECT},
    .{0x51 /* Q */, PAD_L1}, .{0x57 /* W */, PAD_R1}, .{0x45 /* E */, PAD_L2}, .{0x52 /* R */, PAD_R2},
];

game_window_create :: (title: string) -> bool {
    SetProcessDpiAwarenessContext_(cast(*void) -4);   // per-monitor aware v2
    instance := GetModuleHandleW(null);
    class_name := utf8_to_wide("TokimekiNativeWindow");
    wc: WNDCLASSEXW;
    wc.cbSize = size_of(WNDCLASSEXW);
    wc.lpfnWndProc = xx game_window_proc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(null, xx IDC_ARROW);
    wc.hbrBackground = GetStockObject(BLACK_BRUSH);
    wc.lpszClassName = class_name;
    if !RegisterClassExW(*wc)  return false;

    style: u32 = WS_OVERLAPPEDWINDOW;
    hwnd := CreateWindowExW(0, class_name, utf8_to_wide(title), style,
                            xx CW_USEDEFAULT, xx CW_USEDEFAULT, 100, 100, null, null, instance, null);
    if !hwnd  return false;
    game_window.hwnd = hwnd;

    // 4:3 at three times the PlayStation's height, fitted to the monitor.
    dpi := GetDpiForWindow_(hwnd);
    if !dpi  dpi = 96;
    ch := 720 * cast(s32) dpi / 96;
    cw := ch * 4 / 3;
    mi: MONITORINFO;
    mi.cbSize = size_of(MONITORINFO);
    GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), *mi);
    work := mi.rcWork;
    if ch > (work.bottom - work.top) * 9 / 10 { ch = (work.bottom - work.top) * 9 / 10; cw = ch * 4 / 3; }
    r := RECT.{0, 0, cw, ch};
    AdjustWindowRectEx(*r, style, 0, 0);
    w := r.right - r.left; h := r.bottom - r.top;
    x := work.left + (work.right - work.left - w) / 2;
    y := work.top + (work.bottom - work.top - h) / 2;
    SetWindowPos(hwnd, null, x, y, w, h, 0x0004 /* NOZORDER */);
    rc: RECT;
    GetClientRect(hwnd, *rc);
    game_window.width = rc.right - rc.left;
    game_window.height = rc.bottom - rc.top;
    // --hidden: never shown (nor brought to the front), so someone working on
    // the same desktop can't disturb a test; the harness posts its keys.
    if !runtime.screen.hidden { ShowWindow(hwnd, SW_SHOW); SetForegroundWindow(hwnd); }
    return true;
}

// Handle pending messages; returns false when the window is closed.
game_window_pump :: () -> bool {
    msg: MSG;
    while PeekMessageW(*msg, null, 0, 0, PM_REMOVE) {
        if msg.message == WM_QUIT  return false;
        TranslateMessage(*msg);
        DispatchMessageW(*msg);
    }
    return !runtime.screen.quit;
}

toggle_fullscreen :: () {
    w := *game_window;
    if !w.fullscreen {
        w.saved_style = GetWindowLongPtrW(w.hwnd, GWL_STYLE);
        GetWindowRect(w.hwnd, *w.saved_rect);
        mi: MONITORINFO;
        mi.cbSize = size_of(MONITORINFO);
        GetMonitorInfoW(MonitorFromWindow(w.hwnd, MONITOR_DEFAULTTONEAREST), *mi);
        SetWindowLongPtrW(w.hwnd, GWL_STYLE, cast(s64) (WS_POPUP | WS_VISIBLE));
        m := mi.rcMonitor;
        SetWindowPos(w.hwnd, null, m.left, m.top, m.right - m.left, m.bottom - m.top, 0x0020 /* FRAMECHANGED */ | 0x0004);
        w.fullscreen = true;
    } else {
        SetWindowLongPtrW(w.hwnd, GWL_STYLE, w.saved_style);
        r := w.saved_rect;
        SetWindowPos(w.hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top, 0x0020 | 0x0004);
        w.fullscreen = false;
    }
}

game_window_proc :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> s64 #c_call {
    push_context runtime.main_ctx {
        if msg == {
          case WM_CLOSE;
            runtime.screen.quit = true;
            return 0;
          case WM_SIZE;
            game_window.width = cast(s32) (lparam & 0xFFFF);
            game_window.height = cast(s32) ((lparam >> 16) & 0xFFFF);
            game_window.resized = true;
            return 0;
          case WM_KEYDOWN; #through;
          case WM_SYSKEYDOWN;
            vk := cast(u32) wparam;
            alt := (lparam & (1 << 29)) != 0;
            if vk == 0x7A /* F11 */ || (alt && vk == 0x0D) { if !(lparam & (1 << 30))  toggle_fullscreen(); return 0; }
            repeat := (lparam & (1 << 30)) != 0;
            if vk == 0x74 /* F5 */ { if !repeat  present_next_white(); return 0; }
            if vk == 0x73 /* F4 */ && !alt {   // Alt+F4 still closes the window
                if !(lparam & (1 << 30)) {
                    if GetKeyState_(0x10 /* Shift */) < 0  present_toggle_curvature();
                    else present_next_crt();
                }
                return 0;
            }
            if vk == 0x79 /* F10 */ {   // a screenshot into --screenshots DIR (the harness's drive.ps1 "shot:")
                if !(lparam & (1 << 30)) && runtime.screenshot_dir {
                    runtime.screenshot_count += 1;
                    lock(*runtime.screen.lock);
                    name := tprint("shot_%.png", formatInt(runtime.screenshot_count, minimum_digits = 4));
                    save_screenshot(tprint("%/%", runtime.screenshot_dir, name));
                    unlock(*runtime.screen.lock);
                    game_notify("Screenshot", name);
                }
                return 0;
            }
            if overlay_key(vk, repeat)  return 0;   // Esc, and every key while the settings page is open
            for KEYS  if it.vk == vk { controllers.keyboard |= it.button; controllers.keyboard_tapped |= it.button; }
            if msg == WM_KEYDOWN  return 0;
          case WM_KEYUP; #through;
          case WM_SYSKEYUP;
            vk := cast(u32) wparam;
            for KEYS  if it.vk == vk  controllers.keyboard &= ~it.button;
            if msg == WM_KEYUP  return 0;
          case WM_KILLFOCUS;
            input_release_all();
          case 0x0200;   // WM_MOUSEMOVE
            overlay_mouse_move(cast(s16) (lparam & 0xFFFF), cast(s16) ((lparam >> 16) & 0xFFFF));
          case 0x0201;   // WM_LBUTTONDOWN
            if overlay_click(cast(s16) (lparam & 0xFFFF), cast(s16) ((lparam >> 16) & 0xFFFF))  return 0;
          case 0x00FF;   // WM_INPUT
            input_raw(lparam);
          case 0x00FE;   // WM_INPUT_DEVICE_CHANGE
            input_device_change(wparam, lparam);
            return 0;
        }
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}
