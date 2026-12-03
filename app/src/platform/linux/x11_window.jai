// The app window on X11 (and XWayland), for window_linux.jai: Xlib opened
// with dlopen (native/src/platform/linux/xlib.jai). No system frame (Motif
// hints); the caption and edges are handed to the window manager with
// _NET_WM_MOVERESIZE. Text through the input method (XIM, so ibus and
// fcitx work in Notepad), the CLIPBOARD selection, files dropped with XDND
// (version 5), the cursor theme through libXcursor, the scale from Xft.dpi
// (followed when the desktop changes it).

#scope_file

last_input_time: Time_X;   // the last key or button press (DESKTOP_STARTUP_ID)

display: *Display_X;
screen: s32;
root: Window_X;
window: Window_X;
visual: *void;
im: *void;
ic: *void;
keys_down: [256] bool;
mapped: bool;
cursors: [7] Cursor_X;
cursor_loaded: [7] bool;
clipboard_text: string;            // ours while we own the CLIPBOARD
in_clipboard_wait: bool;

A :: struct {
    WM_PROTOCOLS, WM_DELETE_WINDOW, NET_WM_PING, NET_WM_NAME, NET_WM_ICON_NAME, UTF8_STRING, NET_WM_PID,
    NET_WM_STATE, NET_WM_STATE_MAXIMIZED_VERT, NET_WM_STATE_MAXIMIZED_HORZ, NET_WM_STATE_HIDDEN,
    NET_WM_STATE_FULLSCREEN, NET_ACTIVE_WINDOW, NET_WM_MOVERESIZE, NET_WM_ICON, NET_WM_WINDOW_TYPE,
    NET_WM_WINDOW_TYPE_NORMAL, MOTIF_WM_HINTS, NET_STARTUP_INFO_BEGIN, NET_STARTUP_INFO,
    CLIPBOARD, TARGETS, TEXT, TEXT_PLAIN_UTF8, INCR, TOKI_SELECTION, RESOURCE_MANAGER,
    XdndAware, XdndEnter, XdndPosition, XdndStatus, XdndLeave, XdndDrop, XdndFinished,
    XdndSelection, XdndTypeList, XdndActionCopy, URI_LIST, TOKI_DND: Atom;
}
atoms: A;

// A selection the app asked for and is waiting on.
Selection_Wait :: struct {
    property: Atom;
    done: bool;
    incr: bool;
    data: [..] u8;
}
clip_wait: Selection_Wait;

// XDND: the drag over the window now.
Drag :: struct {
    source: Window_X;
    version: s64;
    accepts: bool;          // offers text/uri-list
    requested: bool;        // its data was asked for
    path: string;           // the first file (heap), once known
    dropped: bool;          // dropped before the data came: finish when it does
    x, y: float;
    time: Time_X;
}
drag: Drag;

ICON_PNG :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../../.build/gen/icon-48.png", #filepath));
    assert(ok, "Missing icon-48.png (built by app/build.jai)");
    return data;
};

libc_x :: #library,system "libc";
setlocale :: (category: s32, locale: *u8) -> *u8 #foreign libc_x;
LC_CTYPE :: 0;

#scope_export

x11_window_create :: (title: string, logical_w: s32, logical_h: s32) -> bool, string {
    ok, problem := xlib_load();
    if !ok  return false, problem;
    xlib.XInitThreads();
    setlocale(LC_CTYPE, "");
    xlib.XSetLocaleModifiers("");
    display = xlib.XOpenDisplay(null);
    if !display  return false, "Couldn't connect to the X server";
    xlib.XSetErrorHandler(x_error);
    screen = xlib.XDefaultScreen(display);
    root = xlib.XRootWindow(display, screen);
    visual = xlib.XDefaultVisual(display, screen);
    depth := xlib.XDefaultDepth(display, screen);
    intern_atoms();

    dpi := scale_dpi();
    // Size for the monitor with the pointer (or the primary), centred in it.
    mx, my, mw, mh := monitor_rect_at_pointer();
    w := min(cast(s64) logical_w * dpi / 96, mw);
    h := min(cast(s64) logical_h * dpi / 96, mh);
    x := mx + (mw - w) / 2;
    y := my + (mh - h) / 2;

    attributes: XSetWindowAttributes;
    attributes.background_pixel = 0xFFEAF2;   // the backdrop colour until Vulkan draws
    attributes.border_pixel = 0;
    attributes.event_mask = X_KeyPressMask | X_KeyReleaseMask | X_ButtonPressMask | X_ButtonReleaseMask | X_EnterWindowMask |
                            X_LeaveWindowMask | X_PointerMotionMask | X_ExposureMask | X_VisibilityChangeMask |
                            X_StructureNotifyMask | X_FocusChangeMask | X_PropertyChangeMask;
    window = xlib.XCreateWindow(display, root, cast(s32) x, cast(s32) y, cast(u32) w, cast(u32) h, 0, depth, 1 /* InputOutput */, visual,
                                X_CWBackPixel | X_CWBorderPixel | X_CWEventMask, *attributes);
    if !window  return false, "Couldn't create the X11 window";
    xlib.XSelectInput(display, root, X_PropertyChangeMask);   // Xft.dpi changes (RESOURCE_MANAGER)

    set_title(title);
    class := XClassHint.{"tokimeki-patcher", "TokimekiPatcher"};   // the .desktop file's StartupWMClass
    xlib.XSetClassHint(display, window, *class);
    protocols := Atom.[atoms.WM_DELETE_WINDOW, atoms.NET_WM_PING];
    xlib.XSetWMProtocols(display, window, protocols.data, protocols.count);
    pid := cast(s64) getpid();
    xlib.XChangeProperty(display, window, atoms.NET_WM_PID, X_XA_CARDINAL, 32, X_PropModeReplace, *pid, 1);
    type := atoms.NET_WM_WINDOW_TYPE_NORMAL;
    xlib.XChangeProperty(display, window, atoms.NET_WM_WINDOW_TYPE, X_XA_ATOM, 32, X_PropModeReplace, *type, 1);
    // No frame of the window manager's: the app draws its own.
    motif := s64.[2 /* flags: decorations */, 0, 0 /* decorations: none */, 0, 0];
    xlib.XChangeProperty(display, window, atoms.MOTIF_WM_HINTS, atoms.MOTIF_WM_HINTS, 32, X_PropModeReplace, motif.data, 5);
    set_min_size(dpi);
    set_icon();
    version: s64 = 5;
    xlib.XChangeProperty(display, window, atoms.XdndAware, X_XA_ATOM, 32, X_PropModeReplace, *version, 1);
    supported: s32;
    xlib.XkbSetDetectableAutoRepeat(display, 1, *supported);   // held keys repeat without key-ups

    // The input method (XIM): typed text, compose and Japanese input.
    if xlib.XSupportsLocale() {
        im = xlib.XOpenIM(display, null, null, null);
        if im  ic = xlib.XCreateIC(im, "inputStyle", 0x0008 | 0x0400 /* PreeditNothing | StatusNothing */,
                                   "clientWindow", window, "focusWindow", window, null);
    }

    linux_window.x_display = display;
    linux_window.x_window = window;
    linux_window.x_visual = xlib.XVisualIDFromVisual(visual);
    linux_resized(w, h, dpi);
    return true, "";
}

x11_window_show :: () {
    if mapped  return;
    xlib.XMapRaised(display, window);
    xlib.XFlush(display);
    mapped = true;
    startup_complete();
    bring_to_front();
}

x11_window_hide :: () {
    xlib.XUnmapWindow(display, window);
    xlib.XFlush(display);
    mapped = false;
}

x11_bring_to_front :: () {
    if !window  return;
    send_wm_message(atoms.NET_ACTIVE_WINDOW, 1 /* an application */, 0, 0, 0, 0);
    xlib.XRaiseWindow(display, window);
    xlib.XFlush(display);
}

// A startup id for a program this one starts (DESKTOP_STARTUP_ID): its
// _TIME is the click that started it, so the window manager lets its
// window come to the front (focus-stealing prevention compares times).
x11_startup_id :: () -> string {
    return tprint("tokimeki-patcher-%-%_TIME%", getpid(), cast(u64) (seconds_since_init() * 1000), last_input_time);
}

x11_window_destroy :: () {
    if !display  return;
    if ic  xlib.XDestroyIC(ic);
    if im  xlib.XCloseIM(im);
    ic, im = null, null;
    if window  xlib.XDestroyWindow(display, window);
    window = 0;
    xlib.XFlush(display);
    // The display stays open: the Vulkan surface may still refer to it.
}

x11_pump :: (wait: bool, timeout_ms: u32) {
    if !display  return;
    handled := false;
    while true {
        while xlib.XPending(display) {
            event: XEvent;
            xlib.XNextEvent(display, *event);
            if xlib.XFilterEvent(*event, 0)  continue;   // the input method's
            handle(*event);
            handled = true;
        }
        if handled || !wait  return;
        pfd := pollfd.{fd = xlib.XConnectionNumber(display), events = POLLIN};
        timeout := ifx timeout_ms == 0xFFFFFFFF then -1 else cast(s32) timeout_ms;
        if poll(*pfd, 1, timeout) <= 0  return;
        wait = false;   // something came: handle it, don't wait again
    }
}

x11_minimize :: () { xlib.XIconifyWindow(display, window, screen); xlib.XFlush(display); }

x11_toggle_maximize :: () {
    send_wm_message(atoms.NET_WM_STATE, 2 /* toggle */, cast(s64) atoms.NET_WM_STATE_MAXIMIZED_VERT, cast(s64) atoms.NET_WM_STATE_MAXIMIZED_HORZ, 1, 0);
}

x11_restore :: () {
    if !mapped  x11_window_show();
    xlib.XMapRaised(display, window);
    x11_bring_to_front();
}

x11_monitor_size :: () -> w: s64, h: s64, work_h: s64 {
    if !display  return 0, 0, 0;
    cx, cy: s32;
    child: Window_X;
    xlib.XTranslateCoordinates(display, window, root, cast(s32) (window_w / 2), cast(s32) (window_h / 2), *cx, *cy, *child);
    mx, my, mw, mh := monitor_rect_at(cx, cy);
    wx, wy, ww, wh := x_work_area(display, root);
    work := mh;
    if wh > 0 {
        top := max(my, wy);
        bottom := min(my + mh, wy + wh);
        if bottom > top  work = bottom - top;
    }
    return mw, mh, work;
}

x11_set_cursor :: (kind: Cursor_Kind) {
    if !window  return;
    i := cast(s64) kind;
    if !cursor_loaded[i] {
        cursor_loaded[i] = true;
        css, legacy := cursor_names(kind);
        if xcursor_loaded {
            cursors[i] = xcursor.XcursorLibraryLoadCursor(display, temp_c_string(css));
            if !cursors[i]  cursors[i] = xcursor.XcursorLibraryLoadCursor(display, temp_c_string(legacy));
        }
        if !cursors[i] {
            FONT_SHAPES :: u32.[68 /* left_ptr */, 60 /* hand2 */, 152 /* xterm */, 108 /* sb_h_double_arrow */, 116 /* sb_v_double_arrow */, 14 /* bottom_right_corner */, 12 /* bottom_left_corner */];
            cursors[i] = xlib.XCreateFontCursor(display, FONT_SHAPES[i]);
        }
    }
    xlib.XDefineCursor(display, window, cursors[i]);
    xlib.XFlush(display);
}

x11_clipboard_set :: (text: string) {
    if !display  return;
    free(clipboard_text);
    clipboard_text = copy_string(text);
    xlib.XSetSelectionOwner(display, atoms.CLIPBOARD, window, 0);
    xlib.XFlush(display);
}

x11_clipboard_get :: () -> string {
    if !display  return "";
    owner := xlib.XGetSelectionOwner(display, atoms.CLIPBOARD);
    if !owner  return "";
    if owner == window  return copy_string(clipboard_text);
    clip_wait = .{property = atoms.TOKI_SELECTION};
    xlib.XDeleteProperty(display, window, atoms.TOKI_SELECTION);
    xlib.XConvertSelection(display, atoms.CLIPBOARD, atoms.UTF8_STRING, atoms.TOKI_SELECTION, window, 0);
    xlib.XFlush(display);
    // Wait for the owner's answer (up to 2 s), handling other events meanwhile.
    in_clipboard_wait = true;
    defer in_clipboard_wait = false;
    start := seconds_since_init();
    while !clip_wait.done && seconds_since_init() - start < 2  x11_pump(true, 20);
    result := copy_string(cast(string) clip_wait.data);
    array_free(clip_wait.data);
    clip_wait = .{};
    return result;
}

#scope_file

intern_atoms :: () {
    info := type_info(A);
    for info.members {
        name := it.name;
        if begins_with(name, "NET_")  name = tprint("_%", name);
        else if name == "MOTIF_WM_HINTS"  name = "_MOTIF_WM_HINTS";
        else if name == "TEXT_PLAIN_UTF8" name = "text/plain;charset=utf-8";
        else if name == "URI_LIST"        name = "text/uri-list";
        else if name == "TOKI_SELECTION"  name = "_TOKI_SELECTION";
        else if name == "TOKI_DND"        name = "_TOKI_DND";
        else if name == "NET_STARTUP_INFO_BEGIN" name = "_NET_STARTUP_INFO_BEGIN";
        (cast(*Atom) (cast(*u8) *atoms + it.offset_in_bytes)).* = x_atom(display, name);
    }
}

// The desktop's scale as a DPI: Xft.dpi (what XFCE, GNOME and KDE set),
// else GDK_SCALE, else 96.
scale_dpi :: () -> u32 {
    dpi := x_resource_dpi(display);
    if dpi  return dpi;
    gdk := getenv("GDK_SCALE");
    if gdk {
        scale := string_to_int(to_string(gdk));
        if scale >= 1 && scale <= 4  return cast(u32) (96 * scale);
    }
    return 96;
}

set_title :: (title: string) {
    xlib.XStoreName(display, window, temp_c_string(title));
    xlib.XChangeProperty(display, window, atoms.NET_WM_NAME, atoms.UTF8_STRING, 8, X_PropModeReplace, title.data, cast(s32) title.count);
    xlib.XChangeProperty(display, window, atoms.NET_WM_ICON_NAME, atoms.UTF8_STRING, 8, X_PropModeReplace, title.data, cast(s32) title.count);
}

set_min_size :: (dpi: u32) {
    hints: XSizeHints;
    hints.flags = X_PMinSize;
    hints.min_width = cast(s32) (720 * dpi / 96);
    hints.min_height = cast(s32) (640 * dpi / 96);
    xlib.XSetWMNormalHints(display, window, *hints);
}

// _NET_WM_ICON: the taskbar's and Alt+Tab's icon (ARGB, a long each).
set_icon :: () {
    w, h, rgba, error := read_png(cast([] u8) ICON_PNG);
    if error.count || !w  return;
    data := NewArray(2 + w * h, s64,, temp);
    data[0] = w;
    data[1] = h;
    for i: 0..w * h - 1 {
        p := rgba.data + i * 4;
        data[2 + i] = (cast(s64) p[3] << 24) | (cast(s64) p[0] << 16) | (cast(s64) p[1] << 8) | cast(s64) p[2];
    }
    xlib.XChangeProperty(display, window, atoms.NET_WM_ICON, X_XA_CARDINAL, 32, X_PropModeReplace, data.data, cast(s32) data.count);
}

// A message to the window manager about this window (EWMH).
send_wm_message :: (type: Atom, l0: s64, l1: s64, l2: s64, l3: s64, l4: s64) {
    event: XEvent;
    m := cast(*XClientMessageEvent) *event;
    m.type = X_ClientMessage;
    m.window = window;
    m.message_type = type;
    m.format = 32;
    m.data = .[l0, l1, l2, l3, l4];
    xlib.XSendEvent(display, root, 0, (1 << 20) | (1 << 19) /* SubstructureRedirect | SubstructureNotify */, *event);
    xlib.XFlush(display);
}

// Tells the launcher that started us (a desktop's menu) that the window is
// up: its busy cursor stops (startup notification, DESKTOP_STARTUP_ID).
startup_complete :: () {
    id_c := getenv("DESKTOP_STARTUP_ID");
    if !id_c || !id_c[0]  return;
    message := tprint("remove: ID=\"%\"", to_string(id_c));
    unsetenv("DESKTOP_STARTUP_ID");   // not for the programs this one starts
    // Sent in 20-byte pieces, the last one ending in a 0.
    bytes := cast([] u8) message;
    offset := 0;
    first := true;
    while offset <= bytes.count {
        event: XEvent;
        m := cast(*XClientMessageEvent) *event;
        m.type = X_ClientMessage;
        m.window = window;
        m.message_type = ifx first then atoms.NET_STARTUP_INFO_BEGIN else atoms.NET_STARTUP_INFO;
        m.format = 8;
        piece := cast(*u8) *m.data;
        for k: 0..19  piece[k] = ifx offset + k < bytes.count then bytes[offset + k] else 0;
        xlib.XSendEvent(display, root, 0, 1 << 22 /* PropertyChange */, *event);
        offset += 20;
        first = false;
    }
    xlib.XFlush(display);
}

// The monitor (XRandR 1.5's monitors) holding a screen point, or the
// primary; the whole screen without XRandR.
monitor_rect_at :: (x: s32, y: s32) -> s64, s64, s64, s64 {
    if xrandr_loaded {
        count: s32;
        monitors := xrandr.XRRGetMonitors(display, root, 1, *count);
        if monitors {
            defer xrandr.XRRFreeMonitors(monitors);
            pick := -1;
            for i: 0..count - 1 {
                m := monitors[i];
                if x >= m.x && y >= m.y && x < m.x + m.width && y < m.y + m.height { pick = i; break; }
            }
            if pick < 0  for i: 0..count - 1  if monitors[i].primary { pick = i; break; }
            if pick < 0 && count > 0  pick = 0;
            if pick >= 0 {
                m := monitors[pick];
                return m.x, m.y, m.width, m.height;
            }
        }
    }
    return 0, 0, xlib.XDisplayWidth(display, screen), xlib.XDisplayHeight(display, screen);
}

monitor_rect_at_pointer :: () -> s64, s64, s64, s64 {
    r, c: Window_X;
    rx, ry, wx, wy: s32;
    mask: u32;
    xlib.XQueryPointer(display, root, *r, *c, *rx, *ry, *wx, *wy, *mask);
    x, y, w, h := monitor_rect_at(rx, ry);
    // Leave room for the panels: the work area when it's within the monitor.
    ax, ay, aw, ah := x_work_area(display, root);
    if aw > 0 && ax >= x && ay >= y && ax + aw <= x + w && ay + ah <= y + h  return ax, ay, aw, ah;
    return x, y, w, h;
}

x_error :: (d: *Display_X, e: *XErrorEvent) -> s32 #c_call {
    // Errors are asynchronous and mostly harmless here (a cursor theme
    // without a name, a window gone): ignored, as GTK does by default.
    return 0;
}

set_modifiers :: (state: u32) {
    input.shift = (state & X_ShiftMask) != 0;
    input.ctrl  = (state & X_ControlMask) != 0;
    input.alt   = (state & X_Mod1Mask) != 0;
}

handle :: (event: *XEvent) {
    if event.type == {
      case X_KeyPress;      last_input_time = (cast(*XKeyEvent) event).time; key_press(cast(*XKeyEvent) event);
      case X_KeyRelease;    key_release(cast(*XKeyEvent) event);

      case X_ButtonPress;
        b := cast(*XButtonEvent) event;
        last_input_time = b.time;
        set_modifiers(b.state);
        if b.keycode == 4 { input.wheel += 1; return; }
        if b.keycode == 5 { input.wheel -= 1; return; }
        if b.keycode > 5  return;   // horizontal wheel, extra buttons
        hit := linux_button_down(b.keycode, cast(float) b.x, cast(float) b.y, seconds_since_init());
        if hit != .CLIENT  start_move_resize(hit, b);

      case X_ButtonRelease;
        b := cast(*XButtonEvent) event;
        if b.keycode >= 4  return;
        linux_button_up(b.keycode, cast(float) b.x, cast(float) b.y);

      case X_MotionNotify;
        m := cast(*XMotionEvent) event;
        set_modifiers(m.state);
        linux_mouse_move(cast(float) m.x, cast(float) m.y);

      case X_EnterNotify;
        c := cast(*XCrossingEvent) event;
        linux_mouse_move(cast(float) c.x, cast(float) c.y);

      case X_LeaveNotify;
        c := cast(*XCrossingEvent) event;
        if c.mode == X_NotifyGrab  return;   // the window manager took the pointer (a move): not gone
        linux_mouse_leave();

      case X_FocusIn;
        f := cast(*XFocusChangeEvent) event;
        if f.mode == X_NotifyGrab || f.mode == X_NotifyUngrab  return;
        if ic  xlib.XSetICFocus(ic);
        linux_focus(true);
        frame_now();

      case X_FocusOut;
        f := cast(*XFocusChangeEvent) event;
        if f.mode == X_NotifyGrab || f.mode == X_NotifyUngrab  return;
        if ic  xlib.XUnsetICFocus(ic);
        for * keys_down  it.* = false;
        linux_focus(false);
        frame_now();

      case X_Expose;
        if (cast(*XAnyEvent) event).window == window && !in_clipboard_wait  frame_now();

      case X_VisibilityNotify;
        v := cast(*XVisibilityEvent) event;
        linux_window.occluded = v.state == X_VisibilityFullyObscured;

      case X_ConfigureNotify;
        c := cast(*XConfigureEvent) event;
        if c.window != window  return;
        if c.width != window_w || c.height != window_h {
            linux_resized(c.width, c.height, window_dpi);
            if !in_clipboard_wait  frame_now();
        }

      case X_MapNotify;
        if (cast(*XAnyEvent) event).window == window { window_minimized = false; linux_window.occluded = false; }
      case X_UnmapNotify;
        if (cast(*XAnyEvent) event).window == window  window_minimized = true;

      case X_PropertyNotify;
        p := cast(*XPropertyEvent) event;
        if p.window == root {
            if p.atom == atoms.RESOURCE_MANAGER {
                dpi := scale_dpi();
                if dpi != window_dpi {
                    set_min_size(dpi);
                    linux_resized(window_w, window_h, dpi);
                }
            }
            return;
        }
        if p.atom == atoms.NET_WM_STATE  read_wm_state();
        else if clip_wait.incr && p.atom == clip_wait.property && p.state == 0 /* NewValue */  read_incr_piece();

      case X_ClientMessage;
        client_message(cast(*XClientMessageEvent) event);

      case X_SelectionRequest;
        selection_request(cast(*XSelectionRequestEvent) event);

      case X_SelectionClear;
        // Another program owns the clipboard now.

      case X_SelectionNotify;
        s := cast(*XSelectionEvent) event;
        if s.selection == atoms.XdndSelection  drag_data(s);
        else if s.selection == atoms.CLIPBOARD && clip_wait.property  clipboard_data(s);
    }
}

frame_now :: () {
    if window_frame_callback && !window_minimized  window_frame_callback();
}

key_press :: (k: *XKeyEvent) {
    set_modifiers(k.state);
    buffer: [128] u8;
    keysym: u64;
    count: s32;
    if ic {
        status: s32;
        count = xlib.Xutf8LookupString(ic, k, buffer.data, buffer.count - 1, *keysym, *status);
        if status != 2 /* XLookupChars */ && status != 4 /* XLookupBoth */  count = 0;
        if status == 1 /* XLookupNone */ || status == -1 /* overflow */  keysym = 0;
    } else {
        latin1: [64] u8;
        n := xlib.XLookupString(k, latin1.data, latin1.count, *keysym, null);
        for i: 0..n - 1 {   // Latin-1 to UTF-8
            c := latin1[i];
            if c < 0x80 { buffer[count] = c; count += 1; }
            else { buffer[count] = 0xC0 | (c >> 6); buffer[count + 1] = 0x80 | (c & 0x3F); count += 2; }
        }
    }
    text := string.{count, buffer.data};
    if k.keycode == 0 { linux_add_text(text); return; }   // the input method's composed text
    code := k.keycode & 0xFF;
    repeat := keys_down[code];
    keys_down[code] = true;
    base := xlib.XLookupKeysym(k, 0);
    if base == 0xFE03 /* ISO_Level3_Shift: AltGr */  return;
    vk := linux_vk(code - 8, cast(u32) base);
    // The key's own modifier (the state is from before the press).
    if vk == 0x10  input.shift = true;
    if vk == 0x11  input.ctrl = true;
    if vk == 0x12  input.alt = true;
    linux_key_down(vk, repeat, text);
}

key_release :: (k: *XKeyEvent) {
    set_modifiers(k.state);
    code := k.keycode & 0xFF;
    keys_down[code] = false;
    base := xlib.XLookupKeysym(k, 0);
    if base == 0xFE03  return;
    vk := linux_vk(code - 8, cast(u32) base);
    if vk == 0x10  input.shift = false;
    if vk == 0x11  input.ctrl = false;
    if vk == 0x12  input.alt = false;
    linux_key_up(vk);
}

// The caption or an edge: the window manager moves or resizes the window
// (_NET_WM_MOVERESIZE), following the mouse until the button is released.
start_move_resize :: (hit: Linux_Hit, b: *XButtonEvent) {
    direction: s64 = 8;   // _NET_WM_MOVERESIZE_MOVE
    if hit == {
      case .NW; direction = 0;
      case .N;  direction = 1;
      case .NE; direction = 2;
      case .E;  direction = 3;
      case .SE; direction = 4;
      case .S;  direction = 5;
      case .SW; direction = 6;
      case .W;  direction = 7;
    }
    if direction != 8  window_live_resize = true;
    xlib.XUngrabPointer(display, 0);
    send_wm_message(atoms.NET_WM_MOVERESIZE, b.x_root, b.y_root, direction, 1 /* button */, 1 /* an application */);
}

read_wm_state :: () {
    actual: Atom; format: s32; count, after: u64; data: *u8;
    if xlib.XGetWindowProperty(display, window, atoms.NET_WM_STATE, 0, 64, 0, X_XA_ATOM, *actual, *format, *count, *after, *data) != 0  return;
    defer if data  xlib.XFree(data);
    vert, horz, hidden := false, false, false;
    states := cast(*Atom) data;
    for i: 0..cast(s64) count - 1 {
        if states[i] == atoms.NET_WM_STATE_MAXIMIZED_VERT  vert = true;
        if states[i] == atoms.NET_WM_STATE_MAXIMIZED_HORZ  horz = true;
        if states[i] == atoms.NET_WM_STATE_HIDDEN  hidden = true;
    }
    window_maximized = vert && horz;
    window_minimized = hidden;
    window_live_resize = false;
}

client_message :: (m: *XClientMessageEvent) {
    if m.message_type == atoms.WM_PROTOCOLS {
        protocol := cast(Atom) m.data[0];
        if protocol == atoms.WM_DELETE_WINDOW  input.close_requested = true;
        else if protocol == atoms.NET_WM_PING {
            reply: XEvent;
            r := cast(*XClientMessageEvent) *reply;
            r.* = m.*;
            r.window = root;
            xlib.XSendEvent(display, root, 0, (1 << 20) | (1 << 19), *reply);
        }
        return;
    }
    if m.message_type == atoms.XdndEnter {
        free(drag.path);
        drag = .{source = cast(Window_X) m.data[0], version = m.data[1] >> 24};
        if m.data[1] & 1 {   // more than three types: the full list is a property
            actual: Atom; format: s32; count, after: u64; data: *u8;
            if xlib.XGetWindowProperty(display, drag.source, atoms.XdndTypeList, 0, 256, 0, X_XA_ATOM, *actual, *format, *count, *after, *data) == 0 && data {
                types := cast(*Atom) data;
                for i: 0..cast(s64) count - 1  if types[i] == atoms.URI_LIST  drag.accepts = true;
                xlib.XFree(data);
            }
        } else {
            for i: 2..4  if cast(Atom) m.data[i] == atoms.URI_LIST  drag.accepts = true;
        }
        return;
    }
    if m.message_type == atoms.XdndPosition {
        rx := cast(s32) ((m.data[2] >> 16) & 0xFFFF);
        ry := cast(s32) (m.data[2] & 0xFFFF);
        wx, wy: s32;
        child: Window_X;
        xlib.XTranslateCoordinates(display, root, window, rx, ry, *wx, *wy, *child);
        drag.x, drag.y = cast(float) wx, cast(float) wy;
        drag.time = cast(Time_X) m.data[3];
        if drag.accepts && !drag.requested {
            drag.requested = true;
            xlib.XConvertSelection(display, atoms.XdndSelection, atoms.URI_LIST, atoms.TOKI_DND, window, drag.time);
        }
        linux_drag(drag.path, drag.x, drag.y);
        send_dnd(atoms.XdndStatus, ifx drag.accepts then 3 else 2 /* accept, keep sending positions */, 0, 0,
                 ifx drag.accepts then cast(s64) atoms.XdndActionCopy else 0);
        return;
    }
    if m.message_type == atoms.XdndLeave {
        linux_drag("", 0, 0);
        free(drag.path);
        drag = .{};
        return;
    }
    if m.message_type == atoms.XdndDrop {
        if !drag.accepts { send_dnd(atoms.XdndFinished, 0, 0, 0, 0); return; }
        if drag.path.count  finish_drop();
        else {
            drag.dropped = true;
            if !drag.requested {
                drag.requested = true;
                xlib.XConvertSelection(display, atoms.XdndSelection, atoms.URI_LIST, atoms.TOKI_DND, window, cast(Time_X) m.data[2]);
            }
        }
        return;
    }
}

send_dnd :: (type: Atom, l1: s64, l2: s64, l3: s64, l4: s64) {
    event: XEvent;
    m := cast(*XClientMessageEvent) *event;
    m.type = X_ClientMessage;
    m.window = drag.source;
    m.message_type = type;
    m.format = 32;
    m.data = .[cast(s64) window, l1, l2, l3, l4];
    xlib.XSendEvent(display, drag.source, 0, 0, *event);
    xlib.XFlush(display);
}

finish_drop :: () {
    linux_drop(drag.path);
    send_dnd(atoms.XdndFinished, ifx drag.path.count then 1 else 0, ifx drag.path.count then cast(s64) atoms.XdndActionCopy else 0, 0, 0);
    free(drag.path);
    drag = .{};
}

drag_data :: (s: *XSelectionEvent) {
    if s.property {
        bytes := read_property(s.property, true);
        free(drag.path);
        drag.path = copy_string(first_file_of_uri_list(cast(string) bytes));
    }
    if drag.dropped  finish_drop();
    else linux_drag(drag.path, drag.x, drag.y);
}

clipboard_data :: (s: *XSelectionEvent) {
    if !s.property { clip_wait.done = true; return; }   // refused (no text)
    actual: Atom; format: s32; count, after: u64; data: *u8;
    xlib.XGetWindowProperty(display, window, s.property, 0, 0, 0, X_AnyPropertyType, *actual, *format, *count, *after, *data);
    if data  xlib.XFree(data);
    if actual == atoms.INCR {
        // Too big for one property: it comes in pieces (read_incr_piece).
        clip_wait.incr = true;
        xlib.XDeleteProperty(display, window, s.property);
        xlib.XFlush(display);
        return;
    }
    bytes := read_property(s.property, true);
    array_add(*clip_wait.data, ..bytes);
    clip_wait.done = true;
}

read_incr_piece :: () {
    bytes := read_property(clip_wait.property, true);
    if !bytes.count { clip_wait.done = true; return; }
    array_add(*clip_wait.data, ..bytes);
}

// A property of our window, read whole (temporary storage), and deleted.
read_property :: (property: Atom, delete: bool) -> [] u8 {
    actual: Atom; format: s32; count, after: u64; data: *u8;
    if xlib.XGetWindowProperty(display, window, property, 0, 0x7FFF_FFFF, cast(s32) delete, X_AnyPropertyType, *actual, *format, *count, *after, *data) != 0 || !data  return .[];
    defer xlib.XFree(data);
    size := cast(s64) count * ifx format == 32 then size_of(s64) else ifx format == 16 then 2 else 1;
    out := NewArray(size, u8,, temp);
    memcpy(out.data, data, size);
    return out;
}

// Another program asks for the text we copied.
selection_request :: (r: *XSelectionRequestEvent) {
    reply: XEvent;
    s := cast(*XSelectionEvent) *reply;
    s.type = X_SelectionNotify;
    s.requestor = r.requestor;
    s.selection = r.selection;
    s.target = r.target;
    s.time = r.time;
    s.property = 0;
    property := ifx r.property then r.property else r.target;   // (old clients give none)
    if r.selection == atoms.CLIPBOARD {
        if r.target == atoms.TARGETS {
            targets := Atom.[atoms.TARGETS, atoms.UTF8_STRING, atoms.TEXT_PLAIN_UTF8, atoms.TEXT, X_XA_STRING];
            xlib.XChangeProperty(display, r.requestor, property, X_XA_ATOM, 32, X_PropModeReplace, targets.data, targets.count);
            s.property = property;
        } else if r.target == atoms.UTF8_STRING || r.target == atoms.TEXT_PLAIN_UTF8 || r.target == atoms.TEXT || r.target == X_XA_STRING {
            type := ifx r.target == atoms.TEXT then atoms.UTF8_STRING else r.target;
            xlib.XChangeProperty(display, r.requestor, property, type, 8, X_PropModeReplace, clipboard_text.data, cast(s32) clipboard_text.count);
            s.property = property;
        }
    }
    xlib.XSendEvent(display, r.requestor, 0, 0, *reply);
    xlib.XFlush(display);
}
