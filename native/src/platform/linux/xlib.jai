// Xlib and its extensions, opened at run time (dynlib.jai): the parts the
// launcher's window and the game's use on X11 (and XWayland). Struct
// layouts are x86-64/arm64 LP64 Xlib's.

Display_X :: void;
Window_X  :: u64;
Atom      :: u64;
Time_X    :: u64;
Cursor_X  :: u64;
XID       :: u64;

// Event types.
X_KeyPress         :: 2;
X_KeyRelease       :: 3;
X_ButtonPress      :: 4;
X_ButtonRelease    :: 5;
X_MotionNotify     :: 6;
X_EnterNotify      :: 7;
X_LeaveNotify      :: 8;
X_FocusIn          :: 9;
X_FocusOut         :: 10;
X_Expose           :: 12;
X_VisibilityNotify :: 15;
X_DestroyNotify    :: 17;
X_UnmapNotify      :: 18;
X_MapNotify        :: 19;
X_ConfigureNotify  :: 22;
X_PropertyNotify   :: 28;
X_SelectionClear   :: 29;
X_SelectionRequest :: 30;
X_SelectionNotify  :: 31;
X_ClientMessage    :: 33;
X_GenericEvent     :: 35;

// Event masks.
X_KeyPressMask        :: 1 << 0;
X_KeyReleaseMask      :: 1 << 1;
X_ButtonPressMask     :: 1 << 2;
X_ButtonReleaseMask   :: 1 << 3;
X_EnterWindowMask     :: 1 << 4;
X_LeaveWindowMask     :: 1 << 5;
X_PointerMotionMask   :: 1 << 6;
X_ExposureMask        :: 1 << 15;
X_VisibilityChangeMask :: 1 << 16;
X_StructureNotifyMask :: 1 << 17;
X_FocusChangeMask     :: 1 << 21;
X_PropertyChangeMask  :: 1 << 22;

// Modifier state bits.
X_ShiftMask   :: 1 << 0;
X_LockMask    :: 1 << 1;
X_ControlMask :: 1 << 2;
X_Mod1Mask    :: 1 << 3;   // Alt
X_Mod4Mask    :: 1 << 6;   // Super

X_CWBackPixel   :: 1 << 1;
X_CWBorderPixel :: 1 << 3;
X_CWEventMask   :: 1 << 11;
X_CWColormap    :: 1 << 13;

X_PropModeReplace :: 0;
X_PropModeAppend  :: 2;
X_AnyPropertyType :: 0;
X_XA_ATOM     :: 4;
X_XA_CARDINAL :: 6;
X_XA_STRING   :: 31;
X_XA_WINDOW   :: 33;

X_VisibilityFullyObscured :: 2;
X_NotifyGrab   :: 1;
X_NotifyUngrab :: 2;

XEvent :: struct {
    type: s32;
    _: [188] u8;
}
#assert size_of(XEvent) == 192;

XAnyEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
}

XKeyEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
    root: Window_X;
    subwindow: Window_X;
    time: Time_X;
    x, y: s32;
    x_root, y_root: s32;
    state: u32;
    keycode: u32;     // the button in an XButtonEvent
    same_screen: s32;
}
XButtonEvent :: XKeyEvent;
XMotionEvent :: XKeyEvent;   // (is_hint, a char, where keycode is: unused)

XCrossingEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
    root: Window_X;
    subwindow: Window_X;
    time: Time_X;
    x, y: s32;
    x_root, y_root: s32;
    mode: s32;
    detail: s32;
    same_screen: s32;
    focus: s32;
    state: u32;
}

XFocusChangeEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
    mode: s32;
    detail: s32;
}

XVisibilityEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
    state: s32;
}

XConfigureEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    event: Window_X;
    window: Window_X;
    x, y: s32;
    width, height: s32;
    border_width: s32;
    above: Window_X;
    override_redirect: s32;
}

XPropertyEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
    atom: Atom;
    time: Time_X;
    state: s32;
}

XClientMessageEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    window: Window_X;
    message_type: Atom;
    format: s32;
    data: [5] s64;    // data.l (format 32: a long each)
}

XSelectionRequestEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    owner: Window_X;
    requestor: Window_X;
    selection: Atom;
    target: Atom;
    property: Atom;
    time: Time_X;
}

XSelectionEvent :: struct {
    type: s32;
    serial: u64;
    send_event: s32;
    display: *Display_X;
    requestor: Window_X;
    selection: Atom;
    target: Atom;
    property: Atom;
    time: Time_X;
}

XErrorEvent :: struct {
    type: s32;
    display: *Display_X;
    resourceid: XID;
    serial: u64;
    error_code: u8;
    request_code: u8;
    minor_code: u8;
}

XSetWindowAttributes :: struct {
    background_pixmap: XID;
    background_pixel: u64;
    border_pixmap: XID;
    border_pixel: u64;
    bit_gravity: s32;
    win_gravity: s32;
    backing_store: s32;
    backing_planes: u64;
    backing_pixel: u64;
    save_under: s32;
    event_mask: s64;
    do_not_propagate_mask: s64;
    override_redirect: s32;
    colormap: XID;
    cursor: Cursor_X;
}

XSizeHints :: struct {
    flags: s64;
    x, y: s32;
    width, height: s32;
    min_width, min_height: s32;
    max_width, max_height: s32;
    width_inc, height_inc: s32;
    min_aspect_x, min_aspect_y: s32;
    max_aspect_x, max_aspect_y: s32;
    base_width, base_height: s32;
    win_gravity: s32;
}
X_PPosition   :: 1 << 2;
X_PSize       :: 1 << 3;
X_PMinSize    :: 1 << 4;
X_PAspect     :: 1 << 7;
X_PWinGravity :: 1 << 9;

XClassHint :: struct { res_name: *u8; res_class: *u8; }

XVisualInfo :: struct {
    visual: *void;
    visualid: u64;
    screen: s32;
    depth: s32;
    class: s32;
    red_mask, green_mask, blue_mask: u64;
    colormap_size: s32;
    bits_per_rgb: s32;
}

XRRMonitorInfo :: struct {
    name: Atom;
    primary: s32;
    automatic: s32;
    noutput: s32;
    x, y: s32;
    width, height: s32;
    mwidth, mheight: s32;
    outputs: *u64;
}

XRRModeInfo :: struct {
    id: u64;
    width, height: u32;
    dotClock: u64;
    hSyncStart, hSyncEnd, hTotal, hSkew: u32;
    vSyncStart, vSyncEnd, vTotal: u32;
    name: *u8;
    nameLength: u32;
    modeFlags: u64;
}

XRRScreenResources :: struct {
    timestamp: Time_X;
    configTimestamp: Time_X;
    ncrtc: s32;
    crtcs: *u64;
    noutput: s32;
    outputs: *u64;
    nmode: s32;
    modes: *XRRModeInfo;
}

XRRCrtcInfo :: struct {
    timestamp: Time_X;
    x, y: s32;
    width, height: u32;
    mode: u64;
    rotation: u16;
    noutput: s32;
    outputs: *u64;
    rotations: u16;
    npossible: s32;
    possible: *u64;
}

X_RR_DoubleScan :: 0x20;
X_RR_Interlace  :: 0x10;

X_ErrorHandler :: #type (display: *Display_X, event: *XErrorEvent) -> s32 #c_call;

Xlib :: struct {
    XInitThreads:        () -> s32 #c_call;
    XOpenDisplay:        (name: *u8) -> *Display_X #c_call;
    XCloseDisplay:       (d: *Display_X) -> s32 #c_call;
    XDefaultScreen:      (d: *Display_X) -> s32 #c_call;
    XRootWindow:         (d: *Display_X, screen: s32) -> Window_X #c_call;
    XDefaultVisual:      (d: *Display_X, screen: s32) -> *void #c_call;
    XDefaultDepth:       (d: *Display_X, screen: s32) -> s32 #c_call;
    XVisualIDFromVisual: (visual: *void) -> u64 #c_call;
    XDisplayWidth:       (d: *Display_X, screen: s32) -> s32 #c_call;
    XDisplayHeight:      (d: *Display_X, screen: s32) -> s32 #c_call;
    XCreateWindow:       (d: *Display_X, parent: Window_X, x: s32, y: s32, w: u32, h: u32, border: u32, depth: s32, class: u32, visual: *void, mask: u64, attributes: *XSetWindowAttributes) -> Window_X #c_call;
    XDestroyWindow:      (d: *Display_X, w: Window_X) -> s32 #c_call;
    XMapWindow:          (d: *Display_X, w: Window_X) -> s32 #c_call;
    XMapRaised:          (d: *Display_X, w: Window_X) -> s32 #c_call;
    XUnmapWindow:        (d: *Display_X, w: Window_X) -> s32 #c_call;
    XIconifyWindow:      (d: *Display_X, w: Window_X, screen: s32) -> s32 #c_call;
    XRaiseWindow:        (d: *Display_X, w: Window_X) -> s32 #c_call;
    XMoveWindow:         (d: *Display_X, w: Window_X, x: s32, y: s32) -> s32 #c_call;
    XResizeWindow:       (d: *Display_X, w: Window_X, width: u32, height: u32) -> s32 #c_call;
    XMoveResizeWindow:   (d: *Display_X, w: Window_X, x: s32, y: s32, width: u32, height: u32) -> s32 #c_call;
    XSetInputFocus:      (d: *Display_X, w: Window_X, revert: s32, time: Time_X) -> s32 #c_call;
    XStoreName:          (d: *Display_X, w: Window_X, name: *u8) -> s32 #c_call;
    XSetClassHint:       (d: *Display_X, w: Window_X, hint: *XClassHint) -> s32 #c_call;
    XSetWMNormalHints:   (d: *Display_X, w: Window_X, hints: *XSizeHints) -> void #c_call;
    XSetWMProtocols:     (d: *Display_X, w: Window_X, protocols: *Atom, count: s32) -> s32 #c_call;
    XInternAtom:         (d: *Display_X, name: *u8, only_if_exists: s32) -> Atom #c_call;
    XGetAtomName:        (d: *Display_X, atom: Atom) -> *u8 #c_call;
    XChangeProperty:     (d: *Display_X, w: Window_X, property: Atom, type: Atom, format: s32, mode: s32, data: *void, count: s32) -> s32 #c_call;
    XDeleteProperty:     (d: *Display_X, w: Window_X, property: Atom) -> s32 #c_call;
    XGetWindowProperty:  (d: *Display_X, w: Window_X, property: Atom, offset: s64, length: s64, delete: s32, type: Atom,
                          actual_type: *Atom, actual_format: *s32, count: *u64, bytes_after: *u64, data: **u8) -> s32 #c_call;
    XFree:               (data: *void) -> s32 #c_call;
    XSelectInput:        (d: *Display_X, w: Window_X, mask: s64) -> s32 #c_call;
    XPending:            (d: *Display_X) -> s32 #c_call;
    XNextEvent:          (d: *Display_X, event: *XEvent) -> s32 #c_call;
    XFlush:              (d: *Display_X) -> s32 #c_call;
    XSync:               (d: *Display_X, discard: s32) -> s32 #c_call;
    XConnectionNumber:   (d: *Display_X) -> s32 #c_call;
    XSendEvent:          (d: *Display_X, w: Window_X, propagate: s32, mask: s64, event: *XEvent) -> s32 #c_call;
    XTranslateCoordinates: (d: *Display_X, src: Window_X, dest: Window_X, x: s32, y: s32, dx: *s32, dy: *s32, child: *Window_X) -> s32 #c_call;
    XQueryPointer:       (d: *Display_X, w: Window_X, root: *Window_X, child: *Window_X, root_x: *s32, root_y: *s32, x: *s32, y: *s32, mask: *u32) -> s32 #c_call;
    XUngrabPointer:      (d: *Display_X, time: Time_X) -> s32 #c_call;
    XSetSelectionOwner:  (d: *Display_X, selection: Atom, owner: Window_X, time: Time_X) -> s32 #c_call;
    XGetSelectionOwner:  (d: *Display_X, selection: Atom) -> Window_X #c_call;
    XConvertSelection:   (d: *Display_X, selection: Atom, target: Atom, property: Atom, requestor: Window_X, time: Time_X) -> s32 #c_call;
    XDefineCursor:       (d: *Display_X, w: Window_X, cursor: Cursor_X) -> s32 #c_call;
    XUndefineCursor:     (d: *Display_X, w: Window_X) -> s32 #c_call;
    XCreateFontCursor:   (d: *Display_X, shape: u32) -> Cursor_X #c_call;
    XFreeCursor:         (d: *Display_X, cursor: Cursor_X) -> s32 #c_call;
    XCreateBitmapFromData: (d: *Display_X, w: Window_X, data: *u8, width: u32, height: u32) -> XID #c_call;
    XCreatePixmapCursor: (d: *Display_X, source: XID, mask: XID, fg: *void, bg: *void, x: u32, y: u32) -> Cursor_X #c_call;
    XFreePixmap:         (d: *Display_X, pixmap: XID) -> s32 #c_call;
    XWarpPointer:        (d: *Display_X, src: Window_X, dest: Window_X, sx: s32, sy: s32, sw: u32, sh: u32, dx: s32, dy: s32) -> s32 #c_call;
    XResourceManagerString: (d: *Display_X) -> *u8 #c_call;
    XSetErrorHandler:    (handler: X_ErrorHandler) -> X_ErrorHandler #c_call;
    XLookupString:       (event: *XKeyEvent, buffer: *u8, size: s32, keysym: *u64, status: *void) -> s32 #c_call;
    XLookupKeysym:       (event: *XKeyEvent, index: s32) -> u64 #c_call;
    XFilterEvent:        (event: *XEvent, w: Window_X) -> s32 #c_call;
    XSetLocaleModifiers: (modifiers: *u8) -> *u8 #c_call;
    XSupportsLocale:     () -> s32 #c_call;
    XOpenIM:             (d: *Display_X, db: *void, name: *u8, class: *u8) -> *void #c_call;
    XCloseIM:            (im: *void) -> s32 #c_call;
    // Variadic in C: (im, XNInputStyle, style, XNClientWindow, w, XNFocusWindow, w, NULL),
    // integers and pointers only, so a fixed signature calls it the same way.
    XCreateIC:           (im: *void, n1: *u8, style: u64, n2: *u8, client: Window_X, n3: *u8, focus: Window_X, end: *void) -> *void #c_call;
    XDestroyIC:          (ic: *void) -> void #c_call;
    XSetICFocus:         (ic: *void) -> void #c_call;
    XUnsetICFocus:       (ic: *void) -> void #c_call;
    Xutf8LookupString:   (ic: *void, event: *XKeyEvent, buffer: *u8, size: s32, keysym: *u64, status: *s32) -> s32 #c_call;
    XkbSetDetectableAutoRepeat: (d: *Display_X, detectable: s32, supported: *s32) -> s32 #c_call;
    XMatchVisualInfo:    (d: *Display_X, screen: s32, depth: s32, class: s32, info: *XVisualInfo) -> s32 #c_call;
    XCreateColormap:     (d: *Display_X, w: Window_X, visual: *void, alloc: s32) -> XID #c_call;
}
xlib: Xlib;

Xcursor_Lib :: struct {
    XcursorLibraryLoadCursor: (d: *Display_X, name: *u8) -> Cursor_X #c_call;
    XcursorGetDefaultSize:    (d: *Display_X) -> s32 #c_call;
}
xcursor: Xcursor_Lib;
xcursor_loaded: bool;

Xrandr_Lib :: struct {
    XRRGetMonitors:      (d: *Display_X, w: Window_X, active: s32, count: *s32) -> *XRRMonitorInfo #c_call;
    XRRFreeMonitors:     (monitors: *XRRMonitorInfo) -> void #c_call;
    XRRGetScreenResourcesCurrent: (d: *Display_X, w: Window_X) -> *XRRScreenResources #c_call;
    XRRFreeScreenResources: (r: *XRRScreenResources) -> void #c_call;
    XRRGetCrtcInfo:      (d: *Display_X, r: *XRRScreenResources, crtc: u64) -> *XRRCrtcInfo #c_call;
    XRRFreeCrtcInfo:     (info: *XRRCrtcInfo) -> void #c_call;
}
xrandr: Xrandr_Lib;
xrandr_loaded: bool;

Xss_Lib :: struct {
    XScreenSaverSuspend: (d: *Display_X, suspend: s32) -> void #c_call;
}
xss: Xss_Lib;
xss_loaded: bool;

xlib_loaded: bool;

// Opens libX11 (and the optional extensions). False if X11 isn't there.
xlib_load :: () -> bool, string {
    if xlib_loaded  return true, "";
    ok, problem := dl_load(*xlib, "libX11.so.6", "libX11.so");
    if !ok  return false, problem;
    xlib_loaded = true;
    xcursor_loaded = dl_load(*xcursor, "libXcursor.so.1", "libXcursor.so");
    xrandr_loaded = dl_load(*xrandr, "libXrandr.so.2", "libXrandr.so");
    xss_loaded = dl_load(*xss, "libXss.so.1", "libXss.so");
    return true, "";
}

x_atom :: (d: *Display_X, name: string) -> Atom {
    return xlib.XInternAtom(d, temp_c_string(name), 0);
}

// The refresh rate (Hz) of the monitor at a screen point, 0 if unknown
// (XRandR's mode of the CRTC that shows it).
x_refresh_rate_at :: (d: *Display_X, root: Window_X, x: s32, y: s32) -> float64 {
    if !xrandr_loaded  return 0;
    res := xrandr.XRRGetScreenResourcesCurrent(d, root);
    if !res  return 0;
    defer xrandr.XRRFreeScreenResources(res);
    best: float64 = 0;
    for c: 0..res.ncrtc - 1 {
        crtc := xrandr.XRRGetCrtcInfo(d, res, res.crtcs[c]);
        if !crtc  continue;
        defer xrandr.XRRFreeCrtcInfo(crtc);
        if !crtc.mode  continue;
        inside := x >= crtc.x && y >= crtc.y && x < crtc.x + cast(s32) crtc.width && y < crtc.y + cast(s32) crtc.height;
        for m: 0..res.nmode - 1 {
            mode := *res.modes[m];
            if mode.id != crtc.mode || !mode.hTotal || !mode.vTotal  continue;
            v := cast(float64) mode.vTotal;
            if mode.modeFlags & X_RR_DoubleScan  v *= 2;
            if mode.modeFlags & X_RR_Interlace   v /= 2;
            rate := cast(float64) mode.dotClock / (cast(float64) mode.hTotal * v);
            if inside  return rate;
            if best == 0  best = rate;
        }
    }
    return best;
}

// The resources' Xft.dpi (the desktop's font DPI, its scale), 0 if unset.
x_resource_dpi :: (d: *Display_X) -> u32 {
    text := xlib.XResourceManagerString(d);
    if !text  return 0;
    s := to_string(text);
    for line: split(s, "\n",, temp) {
        if !begins_with(line, "Xft.dpi:")  continue;
        value := trim(slice(line, 8, line.count - 8));
        dpi := cast(s64) string_to_float(value);
        if dpi >= 48 && dpi <= 480  return cast(u32) dpi;
    }
    return 0;
}

// The _NET_WORKAREA of the current desktop (x, y, w, h), 0s if unset.
x_work_area :: (d: *Display_X, root: Window_X) -> s64, s64, s64, s64 {
    actual: Atom; format: s32; count, after: u64; data: *u8;
    if xlib.XGetWindowProperty(d, root, x_atom(d, "_NET_WORKAREA"), 0, 4, 0, X_XA_CARDINAL, *actual, *format, *count, *after, *data) != 0 || !data  return 0, 0, 0, 0;
    defer xlib.XFree(data);
    if count < 4 || format != 32  return 0, 0, 0, 0;
    v := cast(*s64) data;   // format 32 is an array of longs
    return v[0], v[1], v[2], v[3];
}
