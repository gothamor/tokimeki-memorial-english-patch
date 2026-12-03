// The game's window on X11 (and XWayland), for game_window_linux.jai: Xlib
// opened with dlopen (xlib.jai), the window manager's own frame. Keys by
// their evdev code (an X keycode less 8) and typed text through the input
// method (XIM: the Esc window's notes take Japanese input); fullscreen and
// maximized states through EWMH's _NET_WM_STATE; the screensaver held off
// while the window is shown (libXss); the scale from Xft.dpi.

gx_create :: (title: string) -> bool, string {
    ok, problem := xlib_load();
    if !ok  return false, problem;
    xlib.XInitThreads();
    setlocale_gx(LC_CTYPE_GX, "");
    xlib.XSetLocaleModifiers("");
    display = xlib.XOpenDisplay(null);
    if !display  return false, "Couldn't connect to the X server";
    xlib.XSetErrorHandler(x_error);
    screen = xlib.XDefaultScreen(display);
    root = xlib.XRootWindow(display, screen);
    visual := xlib.XDefaultVisual(display, screen);
    depth := xlib.XDefaultDepth(display, screen);
    intern_atoms();

    dpi := scale_dpi();
    mx, my, mw, mh := work_area_at_pointer();
    lw, lh := gw_first_size(mw * 96 / dpi, mh * 96 / dpi);
    w := cast(s64) lw * dpi / 96;
    h := cast(s64) lh * dpi / 96;
    x := mx + (mw - w) / 2;
    y := my + (mh - h) / 2;

    attributes: XSetWindowAttributes;
    attributes.background_pixel = 0;   // black until the first frame
    attributes.border_pixel = 0;
    attributes.event_mask = X_KeyPressMask | X_KeyReleaseMask | X_ButtonPressMask | X_ButtonReleaseMask | X_EnterWindowMask |
                            X_LeaveWindowMask | X_PointerMotionMask | X_VisibilityChangeMask |
                            X_StructureNotifyMask | X_FocusChangeMask | X_PropertyChangeMask;
    window = xlib.XCreateWindow(display, root, cast(s32) x, cast(s32) y, cast(u32) w, cast(u32) h, 0, depth, 1 /* InputOutput */, visual,
                                X_CWBackPixel | X_CWBorderPixel | X_CWEventMask, *attributes);
    if !window  return false, "Couldn't create the X11 window";
    xlib.XSelectInput(display, root, X_PropertyChangeMask);   // Xft.dpi changes (RESOURCE_MANAGER)

    xlib.XStoreName(display, window, temp_c_string(title));
    xlib.XChangeProperty(display, window, atoms.NET_WM_NAME, atoms.UTF8_STRING, 8, X_PropModeReplace, title.data, cast(s32) title.count);
    class := XClassHint.{"tokimeki-patcher", "TokimekiPatcher"};   // grouped with the launcher's .desktop entry
    xlib.XSetClassHint(display, window, *class);
    protocols := Atom.[atoms.WM_DELETE_WINDOW, atoms.NET_WM_PING];
    xlib.XSetWMProtocols(display, window, protocols.data, protocols.count);
    pid := cast(s64) getpid();
    xlib.XChangeProperty(display, window, atoms.NET_WM_PID, X_XA_CARDINAL, 32, X_PropModeReplace, *pid, 1);
    // Fullscreen, the compositor may hand the screen straight to the game.
    bypass: s64 = 1;
    xlib.XChangeProperty(display, window, atoms.NET_WM_BYPASS_COMPOSITOR, X_XA_CARDINAL, 32, X_PropModeReplace, *bypass, 1);
    hints: XSizeHints;
    hints.flags = 1 << 4;   // PMinSize
    hints.min_width = cast(s32) (320 * dpi / 96);
    hints.min_height = cast(s32) (240 * dpi / 96);
    xlib.XSetWMNormalHints(display, window, *hints);
    supported: s32;
    xlib.XkbSetDetectableAutoRepeat(display, 1, *supported);   // held keys repeat without key-ups

    // The input method (XIM): typed text, compose and Japanese input.
    if xlib.XSupportsLocale() {
        im = xlib.XOpenIM(display, null, null, null);
        if im  ic = xlib.XCreateIC(im, "inputStyle", 0x0008 | 0x0400 /* PreeditNothing | StatusNothing */,
                                   "clientWindow", window, "focusWindow", window, null);
    }

    game_window.x_display = display;
    game_window.x_window = window;
    game_window.x_visual = xlib.XVisualIDFromVisual(visual);
    gw_resized(cast(s32) w, cast(s32) h, dpi);
    return true, "";
}

gx_show :: () {
    xlib.XMapRaised(display, window);
    xlib.XFlush(display);
    startup_complete();
    send_wm_message(atoms.NET_ACTIVE_WINDOW, 1 /* an application */, 0, 0, 0, 0);
    if xss_loaded  xss.XScreenSaverSuspend(display, 1);   // no screensaver while playing
    xlib.XFlush(display);
}

gx_pump :: () {
    while xlib.XPending(display) {
        event: XEvent;
        xlib.XNextEvent(display, *event);
        if xlib.XFilterEvent(*event, 0)  continue;   // the input method's
        handle(*event);
    }
}

gx_set_fullscreen :: (on: bool) {
    send_wm_message(atoms.NET_WM_STATE, ifx on then 1 else 0 /* add, remove */, cast(s64) atoms.NET_WM_STATE_FULLSCREEN, 0, 1, 0);
}

gx_set_logical_size :: (w: s32, h: s32) {
    mx, my, mw, mh := work_area_at_window();
    dpi := game_window.dpi;
    pw := cast(s64) w * dpi / 96;
    ph := cast(s64) h * dpi / 96;
    if mh > 0 && ph > mh * 9 / 10 { pw = pw * (mh * 9 / 10) / ph; ph = mh * 9 / 10; }
    if mw > 0 && pw > mw * 95 / 100 { ph = ph * (mw * 95 / 100) / pw; pw = mw * 95 / 100; }
    // Kept centred where it is.
    r, child: Window_X;
    x, y: s32;
    xlib.XTranslateCoordinates(display, window, root, 0, 0, *x, *y, *child);
    cx := x + game_window.width / 2;
    cy := y + game_window.height / 2;
    nx := clamp(cx - pw / 2, mx, max(mx, mx + mw - pw));
    ny := clamp(cy - ph / 2, my, max(my, my + mh - ph));
    xlib.XMoveResizeWindow(display, window, cast(s32) nx, cast(s32) ny, cast(u32) pw, cast(u32) ph);
    xlib.XFlush(display);
}

// "" hides it; else a CSS cursor name from the cursor theme.
gx_set_cursor :: (name: string) {
    cursor: Cursor_X;
    if !name.count {
        if !blank_cursor {
            bits: [8] u8;
            pixmap := xlib.XCreateBitmapFromData(display, window, bits.data, 8, 8);
            black: [16] u8;   // an XColor (unused: the mask is empty)
            blank_cursor = xlib.XCreatePixmapCursor(display, pixmap, pixmap, black.data, black.data, 0, 0);
            xlib.XFreePixmap(display, pixmap);
        }
        cursor = blank_cursor;
    } else {
        found, c := table_find(*named_cursors, name);
        if !found {
            if xcursor_loaded  c = xcursor.XcursorLibraryLoadCursor(display, temp_c_string(name));
            if !c && xcursor_loaded && name == "default"  c = xcursor.XcursorLibraryLoadCursor(display, "left_ptr");
            if !c  c = xlib.XCreateFontCursor(display, ifx name == "text" then cast(u32) 152 /* xterm */ else ifx name == "pointer" then cast(u32) 60 /* hand2 */ else 68 /* left_ptr */);
            table_set(*named_cursors, copy_string(name), c);
        }
        cursor = c;
    }
    xlib.XDefineCursor(display, window, cursor);
    xlib.XFlush(display);
}

// The refresh rate of the monitor showing the window's centre (XRandR), 0
// if unknown.
gx_refresh_hz :: () -> float64 {
    if !display || !window  return 0;
    child: Window_X;
    x, y: s32;
    xlib.XTranslateCoordinates(display, window, root, game_window.width / 2, game_window.height / 2, *x, *y, *child);
    return x_refresh_rate_at(display, root, x, y);
}

#scope_file

display: *Display_X;
screen: s32;
root: Window_X;
window: Window_X;
im: *void;
ic: *void;
keys_down: [256] bool;
blank_cursor: Cursor_X;
named_cursors: Table(string, Cursor_X);

A :: struct {
    WM_PROTOCOLS, WM_DELETE_WINDOW, NET_WM_PING, NET_WM_NAME, UTF8_STRING, NET_WM_PID,
    NET_WM_STATE, NET_WM_STATE_MAXIMIZED_VERT, NET_WM_STATE_MAXIMIZED_HORZ, NET_WM_STATE_HIDDEN,
    NET_WM_STATE_FULLSCREEN, NET_ACTIVE_WINDOW, NET_WM_BYPASS_COMPOSITOR,
    NET_STARTUP_INFO_BEGIN, NET_STARTUP_INFO, RESOURCE_MANAGER: Atom;
}
atoms: A;

libc_gx :: #library,system "libc";
setlocale_gx :: (category: s32, locale: *u8) -> *u8 #foreign libc_gx "setlocale";
LC_CTYPE_GX :: 0;

intern_atoms :: () {
    info := type_info(A);
    for info.members {
        name := it.name;
        if begins_with(name, "NET_")  name = tprint("_%", name);
        (cast(*Atom) (cast(*u8) *atoms + it.offset_in_bytes)).* = x_atom(display, name);
    }
}

// Xft.dpi (what XFCE, GNOME and KDE set), else GDK_SCALE, else 96.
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

x_error :: (d: *Display_X, e: *XErrorEvent) -> s32 #c_call {
    return 0;   // asynchronous and harmless here (a cursor name the theme lacks)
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

// The launcher (or a desktop menu) that started us stops its busy cursor:
// startup notification's "remove" for DESKTOP_STARTUP_ID.
startup_complete :: () {
    id_c := getenv("DESKTOP_STARTUP_ID");
    if !id_c || !id_c[0]  return;
    message := tprint("remove: ID=\"%\"", to_string(id_c));
    unsetenv("DESKTOP_STARTUP_ID");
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

// The monitor (XRandR 1.5) holding a screen point, or the primary; the
// whole screen without XRandR.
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

// The monitor's work area (without the panels, when they're on it).
work_area_of :: (x: s32, y: s32) -> s64, s64, s64, s64 {
    mx, my, mw, mh := monitor_rect_at(x, y);
    ax, ay, aw, ah := x_work_area(display, root);
    if aw > 0 && ax >= mx && ay >= my && ax + aw <= mx + mw && ay + ah <= my + mh  return ax, ay, aw, ah;
    return mx, my, mw, mh;
}

work_area_at_pointer :: () -> s64, s64, s64, s64 {
    r, c: Window_X;
    rx, ry, wx, wy: s32;
    mask: u32;
    xlib.XQueryPointer(display, root, *r, *c, *rx, *ry, *wx, *wy, *mask);
    ax, ay, aw, ah := work_area_of(rx, ry);
    return ax, ay, aw, ah;
}

work_area_at_window :: () -> s64, s64, s64, s64 {
    child: Window_X;
    x, y: s32;
    xlib.XTranslateCoordinates(display, window, root, game_window.width / 2, game_window.height / 2, *x, *y, *child);
    ax, ay, aw, ah := work_area_of(x, y);
    return ax, ay, aw, ah;
}

set_modifiers :: (state: u32) {
    gw_set_modifiers((state & X_ShiftMask) != 0, (state & X_ControlMask) != 0, (state & X_Mod1Mask) != 0);
}

handle :: (event: *XEvent) {
    if event.type == {
      case X_KeyPress;   key_press(cast(*XKeyEvent) event);
      case X_KeyRelease; key_release(cast(*XKeyEvent) event);

      case X_ButtonPress;
        b := cast(*XButtonEvent) event;
        set_modifiers(b.state);
        if b.keycode == 4 { gw_wheel(1); return; }
        if b.keycode == 5 { gw_wheel(-1); return; }
        if b.keycode > 3  return;   // the horizontal wheel, extra buttons
        gw_mouse_button(cast(u8) b.keycode, true, b.x, b.y);

      case X_ButtonRelease;
        b := cast(*XButtonEvent) event;
        if b.keycode > 3  return;
        gw_mouse_button(cast(u8) b.keycode, false, b.x, b.y);

      case X_MotionNotify;
        m := cast(*XMotionEvent) event;
        set_modifiers(m.state);
        gw_mouse_move(m.x, m.y);

      case X_EnterNotify;
        c := cast(*XCrossingEvent) event;
        gw_mouse_move(c.x, c.y);

      case X_LeaveNotify;
        c := cast(*XCrossingEvent) event;
        if c.mode == X_NotifyGrab  return;
        gw_mouse_leave();

      case X_FocusIn;
        f := cast(*XFocusChangeEvent) event;
        if f.mode == X_NotifyGrab || f.mode == X_NotifyUngrab  return;
        if ic  xlib.XSetICFocus(ic);
        gw_focus(true);

      case X_FocusOut;
        f := cast(*XFocusChangeEvent) event;
        if f.mode == X_NotifyGrab || f.mode == X_NotifyUngrab  return;
        if ic  xlib.XUnsetICFocus(ic);
        for * keys_down  it.* = false;
        gw_focus(false);

      case X_VisibilityNotify;
        v := cast(*XVisibilityEvent) event;
        game_window.occluded = v.state == X_VisibilityFullyObscured;

      case X_ConfigureNotify;
        c := cast(*XConfigureEvent) event;
        if c.window == window  gw_resized(c.width, c.height, game_window.dpi);

      case X_MapNotify;
        if (cast(*XAnyEvent) event).window == window  game_window.occluded = false;
      case X_UnmapNotify;
        if (cast(*XAnyEvent) event).window == window  game_window.occluded = true;

      case X_PropertyNotify;
        p := cast(*XPropertyEvent) event;
        if p.window == root {
            if p.atom == atoms.RESOURCE_MANAGER {
                dpi := scale_dpi();
                if dpi != game_window.dpi  gw_resized(game_window.width, game_window.height, dpi);
            }
        } else if p.atom == atoms.NET_WM_STATE {
            read_wm_state();
        }

      case X_ClientMessage;
        m := cast(*XClientMessageEvent) event;
        if m.message_type != atoms.WM_PROTOCOLS  return;
        protocol := cast(Atom) m.data[0];
        if protocol == atoms.WM_DELETE_WINDOW  gw_close_requested();
        else if protocol == atoms.NET_WM_PING {
            // The window manager asks whether we're alive: answered to the root.
            reply := event.*;
            r := cast(*XClientMessageEvent) *reply;
            r.window = root;
            xlib.XSendEvent(display, root, 0, (1 << 20) | (1 << 19), *reply);
            xlib.XFlush(display);
        }
    }
}

read_wm_state :: () {
    actual: Atom; format: s32; count, after: u64; data: *u8;
    if xlib.XGetWindowProperty(display, window, atoms.NET_WM_STATE, 0, 64, 0, X_XA_ATOM, *actual, *format, *count, *after, *data) != 0  return;
    defer if data  xlib.XFree(data);
    vert, horz, hidden, full := false, false, false, false;
    states := cast(*Atom) data;
    for i: 0..cast(s64) count - 1 {
        if states[i] == atoms.NET_WM_STATE_MAXIMIZED_VERT  vert = true;
        if states[i] == atoms.NET_WM_STATE_MAXIMIZED_HORZ  horz = true;
        if states[i] == atoms.NET_WM_STATE_HIDDEN      hidden = true;
        if states[i] == atoms.NET_WM_STATE_FULLSCREEN  full = true;
    }
    game_window.maximized = vert && horz;
    game_window.occluded = hidden;
    gw_fullscreen_changed(full);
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
    if k.keycode == 0 { gw_text(text); return; }   // the input method's composed text
    code := k.keycode & 0xFF;
    repeat := keys_down[code];
    keys_down[code] = true;
    base := cast(u32) xlib.XLookupKeysym(k, 0);
    if base == 0xFE03 /* ISO_Level3_Shift: AltGr */  return;
    position := evdev_to_vk(code - 8);
    // The key's own modifier (the state is from before the press).
    if position == 0x10  gw_set_modifiers(true, (k.state & X_ControlMask) != 0, (k.state & X_Mod1Mask) != 0);
    if position == 0x11  gw_set_modifiers((k.state & X_ShiftMask) != 0, true, (k.state & X_Mod1Mask) != 0);
    if position == 0x12  gw_set_modifiers((k.state & X_ShiftMask) != 0, (k.state & X_ControlMask) != 0, true);
    if control_text(text)  text = "";
    gw_key_down(position, layout_vk(position, base), repeat, text);
}

key_release :: (k: *XKeyEvent) {
    set_modifiers(k.state);
    code := k.keycode & 0xFF;
    keys_down[code] = false;
    base := cast(u32) xlib.XLookupKeysym(k, 0);
    position := evdev_to_vk(code - 8);
    gw_key_up(position, layout_vk(position, base));
}

// Letters as the layout types them (Ctrl+Z is Z on an AZERTY keyboard).
layout_vk :: (position: u32, keysym: u32) -> u32 {
    if keysym >= #char "a" && keysym <= #char "z"  return keysym - 32;
    if keysym >= #char "A" && keysym <= #char "Z"  return keysym;
    return position;
}

// Backspace, Tab, Enter, Esc and Delete type control characters: they're keys, not text.
control_text :: (text: string) -> bool { return text.count == 1 && (text[0] < 0x20 || text[0] == 0x7F); }
