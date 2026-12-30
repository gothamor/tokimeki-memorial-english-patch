// The app window on Windows: borderless with our own title bar (DWM keeps
// the shadow, snapping and the minimize/maximize animations), per-monitor
// DPI, drag and drop (IDropTarget), file and folder pickers (IFileOpenDialog)
// and a few shell helpers. A Linux or macOS port provides the same
// procedures and `Input` fields.

Key :: enum u8 { NONE; TAB; ENTER; SPACE; ESCAPE; LEFT; RIGHT; UP; DOWN; O; F5; BACKSPACE; DELETE; HOME; END; V; A; C; X; Z; F2; MENU; S; N; F4; F10; ALT; F1; F3; PAGE_UP; PAGE_DOWN; F; H; W; }

Input :: struct {
    mouse_x, mouse_y:   float;     // physical pixels, client area
    mouse_inside:       bool;
    mouse_down:         bool;
    mouse_pressed:      bool;      // this frame
    mouse_released:     bool;      // this frame
    right_pressed:      bool;      // the right button, this frame
    right_released:     bool;
    shift, ctrl, alt:   bool;
    alt_char:           u8;        // Alt+letter this frame (lower case): a menu's mnemonic
    alt_alone:          bool;      // Alt went down with no other key yet: its release activates the menu bar
    keys:               [16] Key;  // pressed this frame
    key_count:          s64;
    vk_pressed:         u32;       // the last key pressed this frame, as its Windows virtual-key code (any key)
    text:               [64] u8;   // typed this frame (UTF-8, from WM_CHAR)
    text_count:         s64;
    high_surrogate:     u32;       // the first half of a character outside the BMP
    wheel:              float;     // mouse wheel notches this frame, up positive

    drag_hover:         bool;      // a file is being dragged over the window
    drag_name:          string;    // its name (first file)
    drag_x, drag_y:     float;
    dropped:            string;    // full path of a file just dropped, "" if none

    closing:            bool;
    close_requested:    bool;      // the window's close button, Alt+F4: the app may ask first (app_request_close)
    focused:            bool = true;
}

input: Input;
window_handle: HWND;
window_dpi: u32 = 96;
window_w, window_h: s64;           // client size, physical pixels
window_minimized: bool;
window_maximized: bool;

// Set by the UI each frame: the draggable title bar height and the rects in
// it that are buttons (physical pixels).
chrome_caption_height: float;
chrome_buttons: [8] Rect;
chrome_button_count: s64;
Cursor_Kind :: enum u8 { ARROW; HAND; IBEAM; SIZE_WE; SIZE_NS; SIZE_NWSE; SIZE_NESW; }
chrome_cursor: Cursor_Kind;        // set by the UI each frame: the hand over clickable things, the I-beam over text, arrows on window edges

// Called whenever the window needs a frame right away (resize, paint).
window_frame_callback: () -> ();
// True while the window is being resized: frames are then presented at once
// instead of on the next vblank. A vsync'd present makes Windows wait two or
// three refreshes for the new size on every step, which made resizing crawl
// (27 ms per step at 144 Hz, 4 ms without).
window_live_resize: bool;
last_size_time: float64 = -10;

// Also true for a moment after any size change that didn't come through the
// sizing loop (snapping, other programs moving the window).
window_resizing :: () -> bool {
    return window_live_resize || seconds_since_init() - last_size_time < 0.25;
}
resize_buffers_ms, resize_frame_ms: float64;

ui_scale :: () -> float { return window_dpi / 96.0; }

#scope_file
user32x   :: #library,system "user32";
dwmapi    :: #library,system "dwmapi";
ole32     :: #library,system "ole32";
shell32x  :: #library,system "shell32";
kernel32w :: #library,system "kernel32";

PostMessageW :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> BOOL #foreign user32x;
SetTimer  :: (hwnd: HWND, id: u64, ms: u32, proc: *void) -> u64 #foreign user32x;
KillTimer :: (hwnd: HWND, id: u64) -> BOOL #foreign user32x;
IsZoomed  :: (hwnd: HWND) -> BOOL #foreign user32x;
IsIconic  :: (hwnd: HWND) -> BOOL #foreign user32x;
GetDpiForWindow :: (hwnd: HWND) -> u32 #foreign user32x;
GetSystemMetricsForDpi :: (index: s32, dpi: u32) -> s32 #foreign user32x;
SetProcessDpiAwarenessContext :: (value: *void) -> BOOL #foreign user32x;
TrackMouseEvent :: (tme: *TRACKMOUSEEVENT) -> BOOL #foreign user32x;
MsgWaitForMultipleObjectsEx :: (count: u32, handles: *HANDLE, ms: u32, wake_mask: u32, flags: u32) -> u32 #foreign user32x;
BeginPaint :: (hwnd: HWND, ps: *PAINTSTRUCT) -> HANDLE #foreign user32x;
EndPaint   :: (hwnd: HWND, ps: *PAINTSTRUCT) -> BOOL #foreign user32x;
GetWindowLongPtrW :: (hwnd: HWND, index: s32) -> s64 #foreign user32x;
DwmExtendFrameIntoClientArea :: (hwnd: HWND, margins: *MARGINS) -> HRESULT #foreign dwmapi;
DwmSetWindowAttribute :: (hwnd: HWND, attribute: u32, value: *void, size: u32) -> HRESULT #foreign dwmapi;
OleInitialize :: (reserved: *void) -> HRESULT #foreign ole32;
RegisterDragDrop :: (hwnd: HWND, target: *Drop_Target) -> HRESULT #foreign ole32;
RevokeDragDrop :: (hwnd: HWND) -> HRESULT #foreign ole32;
ReleaseStgMedium :: (medium: *STGMEDIUM) #foreign ole32;
CoCreateInstance :: (clsid: *GUID, outer: *void, class_context: u32, iid: *GUID, out: **void) -> HRESULT #foreign ole32;
CoTaskMemFree :: (p: *void) #foreign ole32;
SHCreateItemFromParsingName :: (path: *u16, bc: *void, iid: *GUID, out: **void) -> HRESULT #foreign shell32x;
SHGetKnownFolderPath :: (id: *GUID, flags: u32, token: HANDLE, path: **u16) -> HRESULT #foreign shell32x;
ShellExecuteW :: (hwnd: HWND, op: *u16, file: *u16, params: *u16, dir: *u16, show: s32) -> HANDLE #foreign shell32x;

MARGINS :: struct { left, right, top, bottom: s32; }
TRACKMOUSEEVENT :: struct { size: u32; flags: u32; hwnd: HWND; hover_time: u32; }
PAINTSTRUCT :: struct { hdc: HANDLE; erase: BOOL; paint: RECT; restore: BOOL; inc_update: BOOL; reserved: [32] u8; }
MINMAXINFO :: struct { reserved, max_size, max_position, min_track, max_track: POINT; }
NCCALCSIZE_PARAMS :: struct { rgrc: [3] RECT; pos: *void; }

TME_LEAVE :: 0x2;
WM_MOUSELEAVE_ :: 0x02A3;
WM_ACTIVATE_ :: 0x0006;
QS_ALLINPUT_ :: 0x04FF;
MWMO_INPUTAVAILABLE :: 0x4;
HTCLIENT_ :: 1; HTCAPTION_ :: 2;
HTLEFT_ :: 10; HTRIGHT_ :: 11; HTTOP_ :: 12; HTTOPLEFT_ :: 13; HTTOPRIGHT_ :: 14;
HTBOTTOM_ :: 15; HTBOTTOMLEFT_ :: 16; HTBOTTOMRIGHT_ :: 17;
SM_CXPADDEDBORDER :: 92;
SM_CYFRAME_ :: 33;
DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 :: cast(*void) -4;
TIMER_ID :: 1;

frame_cursors: [7] HCURSOR;   // by Cursor_Kind
in_size_move: bool;
saved_context: #Context;

#scope_export

window_create :: (title: string, logical_w: s32, logical_h: s32) -> bool {
    saved_context = context;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    OleInitialize(null);

    instance := GetModuleHandleW(null);
    ui_cursor_handle();   // loads the cursors
    frame_cursor_arrow := frame_cursors[0];
    class_name := utf8_to_wide("TokimekiPatcherWindow");
    wc: WNDCLASSEXW;
    wc.cbSize = size_of(WNDCLASSEXW);
    wc.style = 0x0008 /* CS_DBLCLKS */;
    wc.lpfnWndProc = xx window_proc;
    wc.hInstance = instance;
    wc.hIcon = LoadIconW(instance, cast(*u16) 2);   // the icon resource build.jai adds
    wc.hCursor = frame_cursor_arrow;
    // Until Direct3D is ready, Windows paints the window in the backdrop color.
    wc.hbrBackground = CreateSolidBrush(0xF2EAFF);   // 0x00BBGGRR: #FFEAF2
    wc.lpszClassName = class_name;
    if !RegisterClassExW(*wc)  return false;

    style: u32 = WS_POPUP | WS_THICKFRAME | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
    window_handle = CreateWindowExW(WS_EX_APPWINDOW, class_name, utf8_to_wide(title), style,
                                    xx CW_USEDEFAULT, xx CW_USEDEFAULT, 100, 100, null, null, instance, null);
    if !window_handle  return false;

    // Size and center for this monitor's DPI, before showing.
    window_dpi = GetDpiForWindow(window_handle);
    if window_dpi == 0  window_dpi = 96;
    w := cast(s32) (logical_w * ui_scale());
    h := cast(s32) (logical_h * ui_scale());
    mi: MONITORINFO;
    mi.cbSize = size_of(MONITORINFO);
    GetMonitorInfoW(MonitorFromWindow(window_handle, MONITOR_DEFAULTTONEAREST), *mi);
    work := mi.rcWork;
    w = min(w, work.right - work.left);
    h = min(h, work.bottom - work.top);
    x := work.left + (work.right - work.left - w) / 2;
    y := work.top + (work.bottom - work.top - h) / 2;
    SetWindowPos(window_handle, null, x, y, w, h, SWP_FRAMECHANGED | 0x0004 /* NOZORDER */);

    // Keep DWM's shadow and rounded corners although we draw the frame.
    margins := MARGINS.{0, 0, 0, 1};
    DwmExtendFrameIntoClientArea(window_handle, *margins);
    corner: u32 = 2;   // DWMWCP_ROUND (Windows 11; ignored before)
    DwmSetWindowAttribute(window_handle, 33, *corner, 4);

    rc: RECT;
    GetClientRect(window_handle, *rc);
    window_w = rc.right - rc.left;
    window_h = rc.bottom - rc.top;

    drop_target.vtable = *drop_target_vtable;
    RegisterDragDrop(window_handle, *drop_target);
    return true;
}

window_hide :: () { ShowWindow(window_handle, SW_HIDE); }

window_show :: () {
    ShowWindow(window_handle, SW_SHOWNORMAL);
    bring_to_front();
    input.focused = GetForegroundWindow() == window_handle;
}

// Started from a terminal, Windows often refuses to activate a new window:
// its foreground lock lets only the process that had the user's last input
// (the terminal window) change the foreground, and the app's parent is the
// shell behind it, so the window opened behind everything else. Ask, and if
// refused, share the foreground window's input queue for a moment, which
// makes the request count as coming from it. Done once, at launch.
bring_to_front :: () {
    if GetForegroundWindow() == window_handle  return;
    SetForegroundWindow(window_handle);
    fg := GetForegroundWindow();
    if fg == window_handle  return;
    // Never attach to a hung window's thread: activating would wait on it.
    if fg && !IsHungAppWindow(fg) {
        me := GetCurrentThreadId();
        other := GetWindowThreadProcessId(fg, null);
        if other && other != me && AttachThreadInput(me, other, 1) {
            BringWindowToTop(window_handle);
            SetForegroundWindow(window_handle);
            AttachThreadInput(me, other, 0);
        }
    }
    // Still refused: at least put it above the other windows.
    if GetForegroundWindow() != window_handle {
        flags := cast(u32) (SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        SetWindowPos(window_handle, HWND_TOPMOST, 0, 0, 0, 0, flags);
        SetWindowPos(window_handle, HWND_NOTOPMOST, 0, 0, 0, 0, flags);
    }
}

// Handles pending messages. When `wait` is set and nothing is animating,
// sleeps until there is input (0% CPU while idle).
window_pump :: (wait: bool, timeout_ms: u32 = 0xFFFFFFFF) {
    if wait  MsgWaitForMultipleObjectsEx(0, null, timeout_ms, QS_ALLINPUT_, MWMO_INPUTAVAILABLE);
    msg: MSG;
    while PeekMessageW(*msg, null, 0, 0, PM_REMOVE) {
        if msg.message == WM_QUIT { input.closing = true; break; }
        TranslateMessage(*msg);
        DispatchMessageW(*msg);
    }
}

// Clears the per-frame input edges; call after the UI used them.
input_end_frame :: () {
    input.mouse_pressed = false;
    input.mouse_released = false;
    input.right_pressed = false;
    input.right_released = false;
    input.key_count = 0;
    input.vk_pressed = 0;
    input.alt_char = 0;
    input.text_count = 0;
    input.wheel = 0;
    input.dropped = "";
}

// Minimizing is done between frames (window_apply_requests): done at once,
// the rest of the frame would run with a 0x0 window, and the UI laid out
// at that size (window positions, text wrapped at no width) stayed wrong
// when it came back.
window_minimize :: () { minimize_requested = true; }
minimize_requested: bool;

window_apply_requests :: () {
    if minimize_requested { minimize_requested = false; ShowWindow(window_handle, SW_MINIMIZE); }
}

// When the window loses the mouse or the keyboard (minimized, another
// window activated, capture taken), nothing may stay pressed.
window_release_input :: () {
    input.mouse_down = false;
    input.shift = false;
    input.ctrl = false;
}
window_toggle_maximize :: () { ShowWindow(window_handle, cast(s32) ifx IsZoomed(window_handle) then SW_RESTORE else SW_MAXIMIZE); }
window_close :: () { PostMessageW(window_handle, WM_CLOSE, 0, 0); }

#scope_file

push_key :: (k: Key) {
    if input.key_count < input.keys.count { input.keys[input.key_count] = k; input.key_count += 1; }
}

update_size :: () {
    rc: RECT;
    GetClientRect(window_handle, *rc);
    window_w = rc.right - rc.left;
    window_h = rc.bottom - rc.top;
    window_maximized = IsZoomed(window_handle) != 0;
    window_minimized = IsIconic(window_handle) != 0;
}

window_proc :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> s64 #c_call {
    push_context saved_context {
        handled, result := handle_message(hwnd, msg, wparam, lparam);
        if handled  return result;
        return DefWindowProcW(hwnd, msg, wparam, lparam);
    }
}

#scope_export
// Only the mouse and the keyboard into `input`, from another window: the
// game's, while its Esc window (game_menu.jai) is open.
input_handle_message :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> bool {
    INPUT_MESSAGES :: u32.[WM_MOUSEMOVE, WM_MOUSELEAVE_, WM_LBUTTONDOWN, WM_LBUTTONDBLCLK, WM_LBUTTONUP, 0x0204, 0x0205, 0x0206,
                           WM_MOUSEWHEEL, WM_KEYDOWN, 0x0104, 0x0105, 0x0106, WM_CHAR, 0x0215];
    if msg == 0x0008 /* WM_KILLFOCUS */ { window_release_input(); return true; }
    if !array_find(INPUT_MESSAGES, msg)  return false;
    handled := handle_message(hwnd, msg, wparam, lparam);
    return handled;
}

// The cursor the UI asked for this frame (the game's window sets it).
ui_cursor_handle :: () -> HCURSOR {
    if !frame_cursors[0]  for id, i: u32.[32512, 32649, 32513, 32644, 32645, 32642, 32643]  frame_cursors[i] = LoadCursorW(null, xx id);
    return frame_cursors[chrome_cursor];
}
#scope_file

handle_message :: (hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> bool, s64 {
    lx :: (lp: LPARAM) -> float { return cast(float) cast(s16) (lp & 0xFFFF); }
    ly :: (lp: LPARAM) -> float { return cast(float) cast(s16) ((lp >> 16) & 0xFFFF); }

    if msg == {
      case WM_NCCALCSIZE;
        if wparam {
            // No system frame. When maximized, Windows makes the window larger
            // than the monitor by the frame size; pull the client area in.
            if IsZoomed(hwnd) {
                params := cast(*NCCALCSIZE_PARAMS) lparam;
                dpi := GetDpiForWindow(hwnd);
                fx := GetSystemMetricsForDpi(SM_CXFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                fy := GetSystemMetricsForDpi(SM_CYFRAME_, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                params.rgrc[0].left += fx;  params.rgrc[0].right -= fx;
                params.rgrc[0].top += fy;   params.rgrc[0].bottom -= fy;
            }
            return true, 0;
        }

      case WM_NCHITTEST;
        pt := POINT.{xx cast(s16) (lparam & 0xFFFF), xx cast(s16) ((lparam >> 16) & 0xFFFF)};
        ScreenToClient(hwnd, *pt);
        x := cast(float) pt.x;
        y := cast(float) pt.y;
        if !IsZoomed(hwnd) {
            edge := 6 * ui_scale();
            left := x < edge; right := x >= window_w - edge;
            top := y < edge;  bottom := y >= window_h - edge;
            if top && left      return true, HTTOPLEFT_;
            if top && right     return true, HTTOPRIGHT_;
            if bottom && left   return true, HTBOTTOMLEFT_;
            if bottom && right  return true, HTBOTTOMRIGHT_;
            if left             return true, HTLEFT_;
            if right            return true, HTRIGHT_;
            if top              return true, HTTOP_;
            if bottom           return true, HTBOTTOM_;
        }
        if y < chrome_caption_height {
            for i: 0..chrome_button_count - 1  if contains(chrome_buttons[i], x, y)  return true, HTCLIENT_;
            return true, HTCAPTION_;
        }
        return true, HTCLIENT_;

      case WM_NCACTIVATE;
        // Stops the default frame from being drawn over ours on focus change.
        input.focused = wparam != 0;
        if !wparam  window_release_input();
        if window_frame_callback  window_frame_callback();
        return true, 1;

      case WM_GETMINMAXINFO;
        info := cast(*MINMAXINFO) lparam;
        info.min_track.x = xx (720 * ui_scale());
        info.min_track.y = xx (640 * ui_scale());
        return true, 0;

      case WM_DPICHANGED;
        window_dpi = cast(u32) (wparam & 0xFFFF);
        r := cast(*RECT) lparam;
        SetWindowPos(hwnd, null, r.left, r.top, r.right - r.left, r.bottom - r.top, 0x0004 | 0x0010 /* NOZORDER|NOACTIVATE */);
        return true, 0;

      case 0x0215;   // WM_CAPTURECHANGED: another window took the mouse
        if cast(HWND) lparam != hwnd  input.mouse_down = false;
        return true, 0;

      case WM_ACTIVATE_;
        // A file picker (owned by this window, run on a worker) is open:
        // activating the window brings it to the front instead, as a modal
        // dialog's owner does.
        if (wparam & 0xFFFF) != 0 {
            popup := GetLastActivePopup(hwnd);
            if popup && popup != hwnd && IsWindowVisible(popup)  SetForegroundWindow(popup);
        }
        return false, 0;

      case WM_SIZE;
        last_size_time = seconds_since_init();
        update_size();
        if window_minimized { window_release_input(); input.mouse_inside = false; }
        renderer_resize(window_w, window_h);
        if !window_minimized && window_frame_callback {
            window_live_resize = true;
            window_frame_callback();
            window_live_resize = in_size_move;
        }
        return true, 0;

      case WM_PAINT;
        ps: PAINTSTRUCT;
        BeginPaint(hwnd, *ps);
        EndPaint(hwnd, *ps);
        if window_frame_callback  window_frame_callback();
        return true, 0;

      case WM_ERASEBKGND;
        if window_frame_callback  return true, 1;   // Direct3D draws everything

      case WM_ENTERSIZEMOVE;
        // Windows runs its own message loop while moving or sizing; keep animating.
        in_size_move = true;
        window_live_resize = true;
        SetTimer(hwnd, TIMER_ID, 8, null);
        return true, 0;

      case WM_EXITSIZEMOVE;
        in_size_move = false;
        window_live_resize = false;
        KillTimer(hwnd, TIMER_ID);
        return true, 0;

      case WM_TIMER;
        if window_frame_callback  window_frame_callback();
        return true, 0;

      case WM_SETCURSOR;
        if (lparam & 0xFFFF) == HTCLIENT_ {
            SetCursor(frame_cursors[chrome_cursor]);
            return true, 1;
        }

      case WM_MOUSEMOVE;
        if !input.mouse_inside {
            tme := TRACKMOUSEEVENT.{size_of(TRACKMOUSEEVENT), TME_LEAVE, hwnd, 0};
            TrackMouseEvent(*tme);
        }
        input.mouse_inside = true;
        input.mouse_x = lx(lparam);
        input.mouse_y = ly(lparam);
        return true, 0;

      case WM_MOUSELEAVE_;
        input.mouse_inside = false;
        input.mouse_x = -10000;
        input.mouse_y = -10000;
        return true, 0;

      case WM_LBUTTONDOWN; #through;
      case WM_LBUTTONDBLCLK;
        SetCapture(hwnd);
        input.mouse_inside = true;
        input.mouse_down = true;
        input.mouse_pressed = true;
        input.mouse_x = lx(lparam);
        input.mouse_y = ly(lparam);
        return true, 0;

      case 0x0204; #through;   // WM_RBUTTONDOWN
      case 0x0206;              // WM_RBUTTONDBLCLK
        input.mouse_inside = true;
        input.right_pressed = true;
        input.mouse_x = lx(lparam);
        input.mouse_y = ly(lparam);
        return true, 0;

      case 0x0205;              // WM_RBUTTONUP
        input.mouse_inside = true;
        input.right_released = true;
        input.mouse_x = lx(lparam);
        input.mouse_y = ly(lparam);
        return true, 0;

      case 0x007B;              // WM_CONTEXTMENU: from the keyboard (the menu key, Shift+F10)
        if lparam == -1 || (lparam & 0xFFFFFFFF) == 0xFFFFFFFF  push_key(.MENU);
        return true, 0;

      case WM_LBUTTONUP;
        ReleaseCapture();
        input.mouse_inside = true;
        input.mouse_down = false;
        input.mouse_released = true;
        input.mouse_x = lx(lparam);
        input.mouse_y = ly(lparam);
        return true, 0;

      case 0x0104;   // WM_SYSKEYDOWN: with Alt held (or F10)
        input.ctrl = GetKeyState(VK_CONTROL) < 0;
        input.shift = GetKeyState(0x10) < 0;
        input.alt = (lparam & (1 << 29)) != 0;
        if wparam == 0x12 { input.alt_alone = (lparam & (1 << 30)) == 0 || input.alt_alone; return true, 0; }   // Alt itself
        input.alt_alone = false;
        if wparam == 0x73 { push_key(.F4); return true, 0; }     // Alt+F4: the app decides (app_frame)
        if wparam == 0x79 { push_key(.F10); return true, 0; }    // F10: the menu bar
        return false, 0;

      case 0x0105;   // WM_SYSKEYUP
        if wparam == 0x12 {
            if input.alt_alone  push_key(.ALT);   // Alt pressed and released alone: the menu bar
            input.alt_alone = false;
            input.alt = false;
            return true, 0;
        }
        return false, 0;

      case 0x0106;   // WM_SYSCHAR: Alt+letter, a menu's mnemonic (no beep)
        c := cast(u32) wparam;
        if c >= #char "A" && c <= #char "Z"  c += 32;
        if c < 128  input.alt_char = xx c;
        return true, 0;

      case WM_KEYDOWN;
        if !(lparam & (1 << 30))  input.vk_pressed = cast(u32) wparam;
        input.ctrl = GetKeyState(VK_CONTROL) < 0;
        input.shift = GetKeyState(0x10) < 0;
        input.alt = false;
        input.alt_alone = false;
        if wparam == {
          case 0x70;      push_key(.F1);
          case 0x72;      push_key(.F3);
          case 0x73;      push_key(.F4);
          case 0x21;      push_key(.PAGE_UP);
          case 0x22;      push_key(.PAGE_DOWN);
          case 0x46;      push_key(.F);
          case 0x48;      push_key(.H);
          case 0x57;      push_key(.W);
          case VK_TAB;    push_key(.TAB);
          case VK_RETURN; push_key(.ENTER);
          case VK_SPACE;  push_key(.SPACE);
          case VK_ESCAPE; push_key(.ESCAPE);
          case VK_LEFT;   push_key(.LEFT);
          case 0x27;      push_key(.RIGHT);
          case 0x26;      push_key(.UP);
          case 0x28;      push_key(.DOWN);
          case 0x4F;      push_key(.O);
          case 0x74;      push_key(.F5);
          case 0x08;      push_key(.BACKSPACE);
          case 0x2E;      push_key(.DELETE);
          case 0x24;      push_key(.HOME);
          case 0x23;      push_key(.END);
          case 0x56;      push_key(.V);
          case 0x41;      push_key(.A);
          case 0x43;      push_key(.C);
          case 0x58;      push_key(.X);
          case 0x5A;      push_key(.Z);
          case 0x71;      push_key(.F2);
          case 0x53;      push_key(.S);
          case 0x4E;      push_key(.N);
        }
        return true, 0;

      case WM_CHAR;
        // Typed text (the UI reads it only while a text field has the keyboard).
        c := cast(u32) wparam;
        if c >= 0xD800 && c < 0xDC00 { input.high_surrogate = c; return true, 0; }
        if c >= 0xDC00 && c < 0xE000 {
            if !input.high_surrogate  return true, 0;
            c = 0x10000 + ((input.high_surrogate - 0xD800) << 10) + (c - 0xDC00);
            input.high_surrogate = 0;
        }
        if c < 32 || c == 127  return true, 0;   // control characters come as keys
        buf: [4] u8;
        n := 0;
        if c < 0x80        { buf[0] = xx c; n = 1; }
        else if c < 0x800  { buf[0] = xx (0xC0 | (c >> 6)); buf[1] = xx (0x80 | (c & 0x3F)); n = 2; }
        else if c < 0x10000 { buf[0] = xx (0xE0 | (c >> 12)); buf[1] = xx (0x80 | ((c >> 6) & 0x3F)); buf[2] = xx (0x80 | (c & 0x3F)); n = 3; }
        else { buf[0] = xx (0xF0 | (c >> 18)); buf[1] = xx (0x80 | ((c >> 12) & 0x3F)); buf[2] = xx (0x80 | ((c >> 6) & 0x3F)); buf[3] = xx (0x80 | (c & 0x3F)); n = 4; }
        if input.text_count + n <= input.text.count {
            for 0..n - 1  input.text[input.text_count + it] = buf[it];
            input.text_count += n;
        }
        return true, 0;

      case WM_MOUSEWHEEL;
        input.wheel += cast(float) (cast,no_check(s16) (wparam >> 16)) / 120.0;
        return true, 0;

      case WM_CLOSE;
        input.close_requested = true;   // the app may ask first (unsaved notes)
        return true, 0;

      case WM_DESTROY;
        RevokeDragDrop(hwnd);
        PostQuitMessage(0);
        return true, 0;
    }
    return false, 0;
}

// --- Drag and drop: a minimal IDropTarget ---

Drop_Target :: struct {
    vtable: *Drop_Target_VTable;
}

Drop_Target_VTable :: struct {
    QueryInterface: #type (this: *Drop_Target, iid: *GUID, out: **void) -> HRESULT #c_call;
    AddRef:         #type (this: *Drop_Target) -> u32 #c_call;
    Release:        #type (this: *Drop_Target) -> u32 #c_call;
    DragEnter:      #type (this: *Drop_Target, data: *void, keys: u32, point: u64, effect: *u32) -> HRESULT #c_call;
    DragOver:       #type (this: *Drop_Target, keys: u32, point: u64, effect: *u32) -> HRESULT #c_call;
    DragLeave:      #type (this: *Drop_Target) -> HRESULT #c_call;
    Drop:           #type (this: *Drop_Target, data: *void, keys: u32, point: u64, effect: *u32) -> HRESULT #c_call;
}

FORMATETC :: struct { format: u16; target: *void; aspect: u32; index: s32; tymed: u32; }
STGMEDIUM :: struct { tymed: u32; handle: *void; release: *void; }

DROPEFFECT_NONE : u32 : 0;
DROPEFFECT_COPY : u32 : 1;
E_NOINTERFACE_ :: cast(HRESULT) 0x80004002;

// The handlers only record state: the main loop draws (DragOver arrives at
// mouse rate from the drag source; drawing there, waiting for vsync each
// time, would slow down the drag itself).
drop_target: Drop_Target;
drop_target_vtable := Drop_Target_VTable.{
    QueryInterface = (this: *Drop_Target, iid: *GUID, out: **void) -> HRESULT #c_call {
        // IUnknown {00000000-0000-0000-C000-000000000046} or IDropTarget {00000122-0000-0000-C000-000000000046}
        if (iid.Data1 == 0 || iid.Data1 == 0x122) && iid.Data2 == 0 && iid.Data3 == 0 && iid.Data4[0] == 0xC0 {
            out.* = this;
            return 0;
        }
        out.* = null;
        return E_NOINTERFACE_;
    },
    AddRef  = (this: *Drop_Target) -> u32 #c_call { return 1; },   // static object
    Release = (this: *Drop_Target) -> u32 #c_call { return 1; },
    DragEnter = (this: *Drop_Target, data: *void, keys: u32, point: u64, effect: *u32) -> HRESULT #c_call {
        push_context saved_context {
            path := dropped_file_path(data);
            input.drag_hover = path.count > 0;
            free(input.drag_name);
            input.drag_name = copy_string(path_name(path));
            set_drag_point(point);
            effect.* = ifx path.count then DROPEFFECT_COPY else DROPEFFECT_NONE;
        }
        return 0;
    },
    DragOver = (this: *Drop_Target, keys: u32, point: u64, effect: *u32) -> HRESULT #c_call {
        push_context saved_context {
            set_drag_point(point);
            effect.* = ifx input.drag_hover then DROPEFFECT_COPY else DROPEFFECT_NONE;
        }
        return 0;
    },
    DragLeave = (this: *Drop_Target) -> HRESULT #c_call {
        push_context saved_context {
            input.drag_hover = false;
        }
        return 0;
    },
    Drop = (this: *Drop_Target, data: *void, keys: u32, point: u64, effect: *u32) -> HRESULT #c_call {
        push_context saved_context {
            path := dropped_file_path(data);
            input.drag_hover = false;
            if path.count {
                input.dropped = copy_string(path);
                effect.* = DROPEFFECT_COPY;
            } else effect.* = DROPEFFECT_NONE;
            SetForegroundWindow(window_handle);
        }
        return 0;
    },
};

SetForegroundWindow :: (hwnd: HWND) -> BOOL #foreign user32x;
GetLastActivePopup  :: (hwnd: HWND) -> HWND #foreign user32x;
IsWindowVisible     :: (hwnd: HWND) -> BOOL #foreign user32x;
BringWindowToTop    :: (hwnd: HWND) -> BOOL #foreign user32x;
IsHungAppWindow     :: (hwnd: HWND) -> BOOL #foreign user32x;
AttachThreadInput   :: (attach: u32, attach_to: u32, on: BOOL) -> BOOL #foreign user32x;
GetWindowThreadProcessId :: (hwnd: HWND, pid: *u32) -> u32 #foreign user32x;

set_drag_point :: (point: u64) {
    pt := POINT.{cast(s32) (point & 0xFFFF_FFFF), cast(s32) (point >> 32)};
    ScreenToClient(window_handle, *pt);
    input.drag_x = xx pt.x;
    input.drag_y = xx pt.y;
}

// The first file in a drag's data object, "" if there is none.
dropped_file_path :: (data: *void) -> string {
    if !data  return "";
    vt := (cast(**void) data).*;
    GetData :: #type (this: *void, format: *FORMATETC, medium: *STGMEDIUM) -> HRESULT #c_call;
    get_data := cast(GetData) (cast(**void) vt)[3];
    format := FORMATETC.{CF_HDROP, null, 1 /* DVASPECT_CONTENT */, -1, 1 /* TYMED_HGLOBAL */};
    medium: STGMEDIUM;
    if get_data(data, *format, *medium) < 0  return "";
    defer ReleaseStgMedium(*medium);
    hdrop := cast(HDROP) medium.handle;
    if DragQueryFileW(hdrop, 0xFFFF_FFFF, null, 0) == 0  return "";
    length := DragQueryFileW(hdrop, 0, null, 0);
    buffer := cast(*u16) talloc((length + 1) * size_of(u16));
    DragQueryFileW(hdrop, 0, buffer, length + 1);
    return wide_to_utf8(buffer, cast(s32) length,, allocator = temp);
}

#scope_export

// --- File and folder pickers ---

// Returns the chosen path, "" if cancelled.
pick_file :: (title: string, start_folder: string, pick_folder := false, cards := false, translations := false) -> string {
    CLSID_FileOpenDialog :: "dc1c5a9c-e88a-4dde-a5a1-60f82a20aef7";
    IID_IFileOpenDialog  :: "d57c7288-d4ad-4768-be02-9d969532d960";
    IID_IShellItem       :: "43826d1e-e718-42ee-bc55-a1e261c37bfe";
    clsid := uid(CLSID_FileOpenDialog);
    iid := uid(IID_IFileOpenDialog);
    dialog: *void;
    if CoCreateInstance(*clsid, null, 1 /* CLSCTX_INPROC_SERVER */, *iid, *dialog) < 0  return "";
    vt := (cast(**void) dialog).*;
    call :: (vt: *void, index: s64, $T: Type) -> T #expand { return cast(T) (cast(**void) vt)[index]; }
    Release :: #type (this: *void) -> u32 #c_call;
    defer (call(vt, 2, Release))(dialog);

    SetOptions :: #type (this: *void, options: u32) -> HRESULT #c_call;
    GetOptions :: #type (this: *void, options: *u32) -> HRESULT #c_call;
    options: u32;
    (call(vt, 10, GetOptions))(dialog, *options);
    options |= 0x40 /* FORCEFILESYSTEM */ | 0x800 /* PATHMUSTEXIST */;
    if pick_folder  options |= 0x20 /* PICKFOLDERS */;
    else            options |= 0x1000 /* FILEMUSTEXIST */;
    (call(vt, 9, SetOptions))(dialog, options);

    Filter :: struct { name: *u16; spec: *u16; }
    SetFileTypes :: #type (this: *void, count: u32, specs: *Filter) -> HRESULT #c_call;
    if translations {
        filters := Filter.[
            .{utf8_to_wide("Translation (*.tkp)",, allocator = temp), utf8_to_wide("*.tkp",, allocator = temp)},
        ];
        (call(vt, 4, SetFileTypes))(dialog, filters.count, filters.data);
    } else if cards {
        filters := Filter.[
            .{utf8_to_wide("Memory card (*.mcd, *.mcr, *.gme)",, allocator = temp), utf8_to_wide("*.mcd;*.mcr;*.gme",, allocator = temp)},
            .{utf8_to_wide("All files",, allocator = temp), utf8_to_wide("*.*",, allocator = temp)},
        ];
        (call(vt, 4, SetFileTypes))(dialog, filters.count, filters.data);
    } else if !pick_folder {
        filters := Filter.[
            .{utf8_to_wide("PlayStation disc image (*.cue, *.bin)",, allocator = temp), utf8_to_wide("*.cue;*.bin",, allocator = temp)},
            .{utf8_to_wide("All files",, allocator = temp), utf8_to_wide("*.*",, allocator = temp)},
        ];
        (call(vt, 4, SetFileTypes))(dialog, filters.count, filters.data);
    }
    SetTitle :: #type (this: *void, title: *u16) -> HRESULT #c_call;
    (call(vt, 17, SetTitle))(dialog, utf8_to_wide(title,, allocator = temp));

    if start_folder.count && os_path_kind(start_folder) == .DIRECTORY {
        item_iid := uid(IID_IShellItem);
        folder: *void;
        if SHCreateItemFromParsingName(utf8_to_wide(start_folder,, allocator = temp), null, *item_iid, *folder) >= 0 {
            SetFolder :: #type (this: *void, item: *void) -> HRESULT #c_call;
            (call(vt, 12, SetFolder))(dialog, folder);
            (call((cast(**void) folder).*, 2, Release))(folder);
        }
    }

    Show :: #type (this: *void, owner: HWND) -> HRESULT #c_call;
    if (call(vt, 3, Show))(dialog, window_handle) < 0  return "";   // cancelled

    GetResult :: #type (this: *void, item: **void) -> HRESULT #c_call;
    item: *void;
    if (call(vt, 20, GetResult))(dialog, *item) < 0 || !item  return "";
    item_vt := (cast(**void) item).*;
    defer (call(item_vt, 2, Release))(item);
    GetDisplayName :: #type (this: *void, sigdn: u32, name: **u16) -> HRESULT #c_call;
    wide: *u16;
    if (call(item_vt, 5, GetDisplayName))(item, 0x80058000 /* SIGDN_FILESYSPATH */, *wide) < 0  return "";
    defer CoTaskMemFree(wide);
    return wide_to_utf8(wide);
}

// --- Shell helpers ---

// Shell calls run on their own thread: they can wait on Explorer (an earlier
// version blocked for 20 s), and on the UI thread that froze the app. Each request gets a thread with its own COM apartment; finished ones
// are cleaned up on the next request.

// Opens Explorer on the folder holding `path`, with it selected.
show_in_explorer :: (path: string) { start_shell_request(.SHOW_IN_EXPLORER, path); }

open_url :: (url: string) { start_shell_request(.OPEN_URL, url); }

// Opens a folder in Explorer, creating it first if needed.
open_folder :: (path: string) { start_shell_request(.OPEN_FOLDER, path); }

// A file picker already open (it's owned by the window): brings it forward.
window_focus_popup :: () {
    popup := GetLastActivePopup(window_handle);
    if popup && popup != window_handle && IsWindowVisible(popup)  SetForegroundWindow(popup);
}

window_restore :: () {
    if IsIconic(window_handle)  ShowWindow(window_handle, SW_RESTORE);
    bring_to_front();
}

// True while any shell request is still running (for tests).
shell_requests_pending :: () -> bool {
    for shell_requests  if !it.done  return true;
    return false;
}

// A worker thread that uses COM (the file dialog) calls these around it.
com_thread_begin :: () { CoInitializeEx(null, 0x2 /* APARTMENTTHREADED */ | 0x4 /* DISABLE_OLE1DDE */); }
com_thread_end   :: () { CoUninitialize(); }

#scope_file
Shell_Request :: struct {
    kind:   enum u8 { SHOW_IN_EXPLORER; OPEN_URL; OPEN_FOLDER; };
    target: string;
    thread: Thread;
    done:   bool;
}

shell_requests: [..] *Shell_Request;

CoInitializeEx :: (reserved: *void, flags: u32) -> HRESULT #foreign ole32;
CoUninitialize :: () #foreign ole32;

start_shell_request :: (kind: type_of(Shell_Request.kind), target: string) {
    // Clean up finished requests first.
    i := 0;
    while i < shell_requests.count {
        r := shell_requests[i];
        if r.done && thread_is_done(*r.thread, 0) {
            thread_deinit(*r.thread);
            free(r.target);
            free(r);
            array_unordered_remove_by_index(*shell_requests, i);
            continue;
        }
        i += 1;
    }
    r := New(Shell_Request);
    r.kind = kind;
    r.target = copy_string(target);
    array_add(*shell_requests, r);
    proc :: (thread: *Thread) -> s64 {
        r := cast(*Shell_Request) thread.data;
        CoInitializeEx(null, 0x0 /* MULTITHREADED: no message pump needed */ | 0x4 /* DISABLE_OLE1DDE */);
        if r.kind == .SHOW_IN_EXPLORER {
            // `explorer /select,"file"` rather than SHOpenFolderAndSelectItems:
            // on the dev box that API never opened a window and gave up after
            // a 20 s timeout, while this opens it in under a second.
            params := tprint("/select,\"%\"", r.target);
            ShellExecuteW(null, utf8_to_wide("open",, allocator = temp), utf8_to_wide("explorer.exe",, allocator = temp),
                          utf8_to_wide(params,, allocator = temp), null, SW_SHOW);
        } else {
            if r.kind == .OPEN_FOLDER  make_directory_if_it_does_not_exist(r.target, recursive = true);
            ShellExecuteW(null, utf8_to_wide("open",, allocator = temp), utf8_to_wide(r.target,, allocator = temp), null, null, SW_SHOW);
        }
        CoUninitialize();
        r.done = true;
        return 0;
    }
    thread_init(*r.thread, proc);
    r.thread.data = r;
    thread_start(*r.thread);
}

#scope_export
Known_Folder :: enum { DOWNLOADS; DESKTOP; DOCUMENTS; APPDATA; }

known_folder :: (which: Known_Folder) -> string {
    id: GUID;
    if which == {
      case .DOWNLOADS; id = uid("374DE290-123F-4565-9164-39C4925E467B");
      case .DESKTOP;   id = uid("B4BFCC3A-DB2C-424C-B029-7FE99A87C641");
      case .DOCUMENTS; id = uid("FDD39AD0-238F-46AF-ADB4-6C85480369C7");
      case .APPDATA;   id = uid("3EB685DB-65F9-4CF6-A03A-E3EF65729F3D");
    }
    wide: *u16;
    if SHGetKnownFolderPath(*id, 0, null, *wide) < 0  return "";
    defer CoTaskMemFree(wide);
    return wide_to_utf8(wide);
}

// The window gone (before quitting).
window_destroy :: () { DestroyWindow(window_handle); }

// A message box of the system's (before or without the window).
Message_Kind :: enum u8 { ERROR; INFO; QUESTION; }
os_message_box :: (title: string, text: string, kind: Message_Kind) -> yes: bool {
    flags := cast(u32) (MB_OK | MB_ICONINFORMATION);
    if kind == .ERROR     flags = cast(u32) (MB_OK | MB_ICONERROR);
    if kind == .QUESTION  flags = cast(u32) (MB_YESNO | MB_ICONQUESTION);
    return MessageBoxW(null, utf8_to_wide(text,, allocator = temp), utf8_to_wide(title,, allocator = temp), flags) == IDYES;
}

// The monitor the window is on, in physical pixels, and the height of its
// work area (without the taskbar). 0s if unknown.
monitor_size :: () -> w: s64, h: s64, work_h: s64 {
    mi: MONITORINFO;
    mi.cbSize = size_of(MONITORINFO);
    if !GetMonitorInfoW(MonitorFromWindow(window_handle, MONITOR_DEFAULTTONEAREST), *mi)  return 0, 0, 0;
    return mi.rcMonitor.right - mi.rcMonitor.left, mi.rcMonitor.bottom - mi.rcMonitor.top, mi.rcWork.bottom - mi.rcWork.top;
}
