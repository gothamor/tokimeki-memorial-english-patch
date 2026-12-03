// The game's window on Wayland, for game_window_linux.jai: an xdg_toplevel
// with the compositor's own frame when it offers one (xdg-decoration: KDE,
// sway, Hyprland...), else libdecor's (GNOME, weston: libdecor-0 opened
// with dlopen; without it the window has no frame, and F11 still works).
// The scale follows the output: wp_fractional_scale_v1 with wp_viewporter
// when the compositor has them, else the integer buffer scale. Keys through
// xkbcommon (repeat done here: Wayland doesn't repeat keys), cursors by
// wp_cursor_shape_v1 or the cursor theme, the screensaver held off with
// idle-inhibit while the window is shown, and the launcher's activation
// token (XDG_ACTIVATION_TOKEN) to come to the front when it starts us.
//
// Presenting waits for the compositor's frame callback (gwl_can_present):
// Mesa's FIFO present would otherwise block while the window is hidden.

gwl_create :: (title: string) -> bool, string {
    ok, problem := wayland_load();
    if !ok  return false, problem;
    saved_context = context;
    display = wl.wl_display_connect(null);
    if !display  return false, "Couldn't connect to the Wayland compositor";
    registry = wl_display_get_registry(display);
    listen(registry, .REGISTRY);
    wl.wl_display_roundtrip(display);
    if !compositor || !wm_base  return false, "The compositor has no xdg-shell";
    xkb_context = xkb.xkb_context_new(0);
    if xkb.xkb_compose_table_new_from_locale {
        locale := getenv("LC_ALL");
        if !locale || !locale[0]  locale = getenv("LC_CTYPE");
        if !locale || !locale[0]  locale = getenv("LANG");
        if !locale || !locale[0]  locale = "C";
        table := xkb.xkb_compose_table_new_from_locale(xkb_context, locale, 0);
        if table  compose_state = xkb.xkb_compose_state_new(table, 0);
    }
    wl.wl_display_roundtrip(display);   // the seat's capabilities, the outputs' modes and scales

    surface = wl_compositor_create_surface(compositor);
    listen(surface, .SURFACE);
    if fractional_manager && viewporter {
        viewport = wp_viewporter_get_viewport(viewporter, surface);
        fractional = wp_fractional_scale_manager_v1_get_fractional_scale(fractional_manager, surface);
        listen(fractional, .FRACTIONAL);
    }
    for outputs  buffer_scale = max(buffer_scale, it.scale);
    // The first size, from the largest output's logical size.
    ow, oh: s64;
    for outputs  if it.w * it.h > ow * oh { ow = it.w / max(it.scale, 1); oh = it.h / max(it.scale, 1); }
    fw, fh := gw_first_size(ow, oh - 32);
    logical_w, logical_h = fw, fh;

    use_libdecor := !decoration_manager && env("TOKI_LIBDECOR") != "0" && libdecor_load();
    if use_libdecor {
        decor_iface.error = cast(*void) decor_error;
        frame_iface.configure = cast(*void) decor_configure;
        frame_iface.close = cast(*void) decor_close;
        frame_iface.commit = cast(*void) decor_commit;
        frame_iface.dismiss_popup = cast(*void) decor_dismiss_popup;
        decor = libdecor.libdecor_new(display, *decor_iface);
        if decor  frame = libdecor.libdecor_decorate(decor, surface, *frame_iface, null);
        if !frame { print("libdecor didn't start; the window has no frame\n"); use_libdecor = false; }
    }
    if use_libdecor {
        libdecor.libdecor_frame_set_title(frame, temp_c_string(title));
        libdecor.libdecor_frame_set_app_id(frame, "tokimeki-patcher");
        libdecor.libdecor_frame_set_min_content_size(frame, 320, 240);
        libdecor.libdecor_frame_map(frame);
    } else {
        xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
        listen(xdg_surface, .XDG_SURFACE);
        toplevel = xdg_surface_get_toplevel(xdg_surface);
        listen(toplevel, .TOPLEVEL);
        xdg_toplevel_set_title(toplevel, temp_c_string(title));
        xdg_toplevel_set_app_id(toplevel, "tokimeki-patcher");   // grouped with the launcher's .desktop entry
        xdg_toplevel_set_min_size(toplevel, 320, 240);
        if decoration_manager {
            decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(decoration_manager, toplevel);
            zxdg_toplevel_decoration_v1_set_mode(decoration, ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
        }
        wl_surface_commit(surface);
    }
    start := seconds_since_init();
    while !configured && seconds_since_init() - start < 2 {
        if use_libdecor { if libdecor.libdecor_dispatch(decor, 100) < 0  return false, "The compositor closed the connection"; }
        else if wl.wl_display_dispatch(display) < 0  return false, "The compositor closed the connection";
    }
    if !configured  return false, "The compositor didn't configure the window";
    game_window.wl_display = display;
    game_window.wl_surface = surface;
    apply_size();
    return true, "";
}

gwl_show :: () {
    shown = true;
    // Started by a launcher that handed us an activation token: use it.
    token := getenv("XDG_ACTIVATION_TOKEN");
    if token && token[0] && activation {
        xdg_activation_v1_activate(activation, token, surface);
        unsetenv("XDG_ACTIVATION_TOKEN");
    }
    if idle_manager && !inhibitor  inhibitor = zwp_idle_inhibit_manager_v1_create_inhibitor(idle_manager, surface);   // no screensaver while playing
    wl.wl_display_flush(display);
}

gwl_pump :: () {
    if !display  return;
    // While the last frame hasn't been shown, wait for the compositor a
    // little (a hidden window's frame never comes: the loop mustn't spin).
    timeout: s32 = ifx frame_callback && shown then cast(s32) 8 else 0;
    if repeat_key {
        due := cast(s32) max(cast(float64) 0, (repeat_next - seconds_since_init()) * 1000);
        if due < timeout  timeout = due;
    }
    while wl.wl_display_prepare_read(display) != 0  wl.wl_display_dispatch_pending(display);
    wl.wl_display_flush(display);
    pfd := pollfd.{fd = wl.wl_display_get_fd(display), events = POLLIN};
    if poll(*pfd, 1, timeout) > 0 && (pfd.revents & POLLIN)  wl.wl_display_read_events(display);
    else wl.wl_display_cancel_read(display);
    wl.wl_display_dispatch_pending(display);
    if decor  libdecor.libdecor_dispatch(decor, 0);
    run_key_repeat();
    if frame_callback && seconds_since_init() - frame_requested_at > 0.1  game_window.occluded = true;
    if wl.wl_display_get_error(display) != 0 && !runtime.screen.quit {
        print("The Wayland connection failed\n");
        gw_close_requested();
    }
}

gwl_set_fullscreen :: (on: bool) {
    if frame {
        if on  libdecor.libdecor_frame_set_fullscreen(frame, null);
        else   libdecor.libdecor_frame_unset_fullscreen(frame);
    } else if toplevel {
        if on  xdg_toplevel_set_fullscreen(toplevel, null);
        else   xdg_toplevel_unset_fullscreen(toplevel);
    }
    wl.wl_display_flush(display);
}

// The compositor decides; this asks, through the next configure's size
// being ours (a floating window takes it).
gwl_set_logical_size :: (w: s32, h: s32) {
    logical_w, logical_h = w, h;
    if frame {
        state := libdecor.libdecor_state_new(w, h);
        libdecor.libdecor_frame_commit(frame, state, null);
        libdecor.libdecor_state_free(state);
    }
    apply_size();
}

// "" hides it; else a CSS cursor name.
gwl_set_cursor :: (name: string) {
    cursor_name = name;
    apply_cursor();
}

// The refresh rate of the window's output, 0 if unknown: the compositor's
// own figure from the last presentation, else the mode of the output the
// window is on (the largest one before it's on any).
gwl_refresh_hz :: () -> float64 {
    if presented_refresh_ns > 0  return 1_000_000_000.0 / presented_refresh_ns;
    mhz: s32;
    for outputs  if it.entered  mhz = max(mhz, it.refresh_mhz);
    if !mhz  for outputs  mhz = max(mhz, it.refresh_mhz);
    return mhz / 1000.0;
}

// Before a present: false while the last one's frame callback hasn't come
// back (the window is hidden, minimized or on no output).
gwl_can_present :: () -> bool { return !frame_callback; }

// The surface state that goes with this present (it commits the surface):
// the next frame callback, and the viewport's size or buffer scale.
gwl_presenting :: () {
    if !surface  return;
    if !frame_callback {
        frame_callback = wl_surface_frame(surface);
        listen(frame_callback, .CALLBACK);
        frame_requested_at = seconds_since_init();
    }
    if presentation {   // when it's shown: the display clock's phase (display_output_linux.jai)
        feedback := wp_presentation_feedback(presentation, surface);
        listen(feedback, .FEEDBACK);
    }
    if viewport && scale120 {
        wp_viewport_set_destination(viewport, cast(s32) logical_w, cast(s32) logical_h);
        wl_surface_set_buffer_scale(surface, 1);
    } else {
        wl_surface_set_buffer_scale(surface, buffer_scale);
    }
}

#scope_file

display: *void;
registry: *void;
compositor: *void;
shm: *void;
seat: *void;
wm_base: *void;
decoration_manager: *void;
viewporter: *void;
fractional_manager: *void;
cursor_shape_manager: *void;
activation: *void;
idle_manager: *void;
presentation: *void;
presentation_clock: u32 = 1;   // CLOCK_MONOTONIC unless the compositor says otherwise
presented_refresh_ns: s64;
surface: *void;
xdg_surface: *void;
toplevel: *void;
decoration: *void;
viewport: *void;
fractional: *void;
inhibitor: *void;
pointer: *void;
keyboard: *void;
cursor_shape_device: *void;
cursor_surface: *void;
cursor_theme: *void;
cursor_theme_scale: s64;
cursor_name := "default";

saved_context: #Context;

configured: bool;
shown: bool;
logical_w, logical_h: s64 = 960, 720;   // surface size (logical pixels)
scale120: u32;            // fractional scale (120ths), 0 if none
buffer_scale: s32 = 1;    // integer scale (preferred, or the outputs')
pending: struct { w, h: s64; maximized, fullscreen, suspended: bool; };

pointer_serial: u32;      // the pointer's enter serial (set_cursor)
pointer_on_us: bool;      // over the game's surface (not libdecor's frame)
pointer_x, pointer_y: float;
wheel_value120: s32;
wheel_discrete: s32;
wheel_smooth: float;

xkb_context: *void;
xkb_keymap: *void;
xkb_state: *void;
compose_state: *void;
repeat_rate: s32 = 25;
repeat_delay: s32 = 600;
repeat_key: u32;
repeat_next: float64;
shift, ctrl, alt: bool;

frame_callback: *void;
frame_requested_at: float64;

Output :: struct { proxy: *void; scale: s32 = 1; w, h: s32; refresh_mhz: s32; entered: bool; }
outputs: [..] Output;

Kind :: enum u8 { REGISTRY; WM_BASE; SURFACE; XDG_SURFACE; TOPLEVEL; FRACTIONAL; SEAT; POINTER; KEYBOARD; OUTPUT; CALLBACK; PRESENTATION; FEEDBACK; }
kinds: [#run type_info(Kind).values.count] Kind;

listen :: (proxy: *void, kind: Kind) {
    kinds[kind] = kind;
    wl.wl_proxy_add_dispatcher(proxy, dispatch, *kinds[kind], null);
}

// libdecor (GNOME and weston have no server-side frames).
Libdecor_Interface :: struct { error: *void; reserved: [10] *void; }
Libdecor_Frame_Interface :: struct { configure: *void; close: *void; commit: *void; dismiss_popup: *void; reserved: [10] *void; }
LIBDECOR_WINDOW_STATE_MAXIMIZED  :: 1 << 1;
LIBDECOR_WINDOW_STATE_FULLSCREEN :: 1 << 2;
LIBDECOR_WINDOW_STATE_SUSPENDED  :: 1 << 7;

Libdecor :: struct {
    libdecor_new:        (display: *void, iface: *Libdecor_Interface) -> *void #c_call;
    libdecor_dispatch:   (ctx: *void, timeout: s32) -> s32 #c_call;
    libdecor_decorate:   (ctx: *void, surface: *void, iface: *Libdecor_Frame_Interface, user: *void) -> *void #c_call;
    libdecor_frame_set_title: (frame: *void, title: *u8) #c_call;
    libdecor_frame_set_app_id: (frame: *void, id: *u8) #c_call;
    libdecor_frame_set_min_content_size: (frame: *void, w: s32, h: s32) #c_call;
    libdecor_frame_map:  (frame: *void) #c_call;
    libdecor_frame_set_fullscreen: (frame: *void, output: *void) #c_call;
    libdecor_frame_unset_fullscreen: (frame: *void) #c_call;
    libdecor_frame_commit: (frame: *void, state: *void, configuration: *void) #c_call;
    libdecor_configuration_get_content_size: (configuration: *void, frame: *void, w: *s32, h: *s32) -> bool #c_call;
    libdecor_configuration_get_window_state: (configuration: *void, state: *u32) -> bool #c_call;
    libdecor_state_new:  (w: s32, h: s32) -> *void #c_call;
    libdecor_state_free: (state: *void) #c_call;
}
libdecor: Libdecor;
decor: *void;
frame: *void;
decor_iface: Libdecor_Interface;
frame_iface: Libdecor_Frame_Interface;

libdecor_load :: () -> bool {
    ok := dl_load(*libdecor, "libdecor-0.so.0", "libdecor-0.so");
    return ok;
}

decor_error :: (ctx: *void, error: s32, message: *u8) #c_call {
    push_context saved_context { print("libdecor: %\n", c_string(message)); }
}

decor_configure :: (f: *void, configuration: *void, user: *void) #c_call {
    push_context saved_context {
        w, h: s32;
        if !libdecor.libdecor_configuration_get_content_size(configuration, f, *w, *h) { w = cast(s32) logical_w; h = cast(s32) logical_h; }
        state: u32;
        libdecor.libdecor_configuration_get_window_state(configuration, *state);
        if w > 0 && h > 0 { logical_w, logical_h = w, h; }
        s := libdecor.libdecor_state_new(cast(s32) logical_w, cast(s32) logical_h);
        libdecor.libdecor_frame_commit(f, s, configuration);
        libdecor.libdecor_state_free(s);
        configured = true;
        game_window.maximized = (state & LIBDECOR_WINDOW_STATE_MAXIMIZED) != 0;
        game_window.occluded = (state & LIBDECOR_WINDOW_STATE_SUSPENDED) != 0;
        apply_size();
        gw_fullscreen_changed((state & LIBDECOR_WINDOW_STATE_FULLSCREEN) != 0);
    }
}

decor_close :: (f: *void, user: *void) #c_call { push_context saved_context { gw_close_requested(); } }
decor_commit :: (f: *void, user: *void) #c_call { push_context saved_context { if surface  wl_surface_commit(surface); } }
decor_dismiss_popup :: (f: *void, seat_name: *u8, user: *void) #c_call {}

scale :: () -> float64 {
    if viewport && scale120  return scale120 / 120.0;
    return cast(float64) buffer_scale;
}

// The window's pixels and DPI from its logical size and the scale.
apply_size :: () {
    s := scale();
    w := cast(s32) (logical_w * s + 0.5);
    h := cast(s32) (logical_h * s + 0.5);
    gw_resized(w, h, cast(u32) (96 * s + 0.5));
}

bind :: (name: u32, iface: *wl_interface, offered: u32, wanted: u32) -> *void {
    return wl_registry_bind(registry, name, iface, min(offered, wanted));
}

c_string :: (p: *u8) -> string { return ifx p then to_string(p) else ""; }

dispatch :: (impl: *void, target: *void, opcode: u32, message: *wl_message, args: *wl_argument) -> s32 #c_call {
    push_context saved_context {
        kind := (cast(*Kind) impl).*;
        if kind == {
          case .REGISTRY;    on_registry(opcode, args);
          case .WM_BASE;     if opcode == XDG_WM_BASE_EVENT_PING  xdg_wm_base_pong(wm_base, args[0].u);
          case .SURFACE;     on_surface(opcode, args);
          case .XDG_SURFACE;
            if opcode == XDG_SURFACE_EVENT_CONFIGURE {
                xdg_surface_ack_configure(xdg_surface, args[0].u);
                configured = true;
                if pending.w > 0 && pending.h > 0 { logical_w, logical_h = pending.w, pending.h; }
                game_window.maximized = pending.maximized;
                game_window.occluded = pending.suspended;
                apply_size();
                gw_fullscreen_changed(pending.fullscreen);
            }
          case .TOPLEVEL;    on_toplevel(opcode, args);
          case .FRACTIONAL;
            if opcode == WP_FRACTIONAL_SCALE_V1_EVENT_PREFERRED_SCALE { scale120 = args[0].u; apply_size(); }
          case .SEAT;        on_seat(opcode, args);
          case .POINTER;     on_pointer(opcode, args);
          case .KEYBOARD;    on_keyboard(opcode, args);
          case .OUTPUT;      on_output(target, opcode, args);
          case .CALLBACK;
            if target == frame_callback { frame_callback = null; game_window.occluded = false; }
            wl.wl_proxy_destroy(target);
          case .PRESENTATION;
            if opcode == WP_PRESENTATION_EVENT_CLOCK_ID  presentation_clock = args[0].u;
          case .FEEDBACK;
            if opcode == WP_PRESENTATION_FEEDBACK_EVENT_PRESENTED {
                // tv_sec_hi, tv_sec_lo, tv_nsec, refresh (ns), seq_hi, seq_lo, flags
                sec := (cast(s64) args[0].u << 32) | cast(s64) args[1].u;
                ns := sec * 1_000_000_000 + cast(s64) args[2].u;
                refresh := cast(s64) args[3].u;
                if refresh > 0  presented_refresh_ns = refresh;
                if presentation_clock != 1 {   // the compositor's clock (weston: MONOTONIC_RAW) to ours
                    t1, t2: timespec;
                    clock_gettime(cast(clockid_t) presentation_clock, *t1);
                    clock_gettime(.CLOCK_MONOTONIC, *t2);
                    ns += (t2.tv_sec - t1.tv_sec) * 1_000_000_000 + (t2.tv_nsec - t1.tv_nsec);
                }
                display_output_presented(ns, refresh);
            }
            if opcode != WP_PRESENTATION_FEEDBACK_EVENT_SYNC_OUTPUT  wl.wl_proxy_destroy(target);
        }
    }
    return 0;
}

on_registry :: (opcode: u32, args: *wl_argument) {
    if opcode != WL_REGISTRY_EVENT_GLOBAL  return;
    name := args[0].u;
    iface := c_string(args[1].s);
    version := args[2].u;
    if iface == {
      case "wl_compositor";  compositor = bind(name, *wl_compositor_interface, version, 6);
      case "wl_shm";         shm = bind(name, *wl_shm_interface, version, 1);
      case "wl_seat";
        if seat  return;
        seat = bind(name, *wl_seat_interface, version, 8);
        listen(seat, .SEAT);
      case "xdg_wm_base";
        wm_base = bind(name, *xdg_wm_base_interface, version, 5);
        listen(wm_base, .WM_BASE);
      case "wl_output";
        o := array_add(*outputs);
        o.* = .{};
        o.proxy = bind(name, *wl_output_interface, version, 4);
        listen(o.proxy, .OUTPUT);
      case "zxdg_decoration_manager_v1"; decoration_manager = bind(name, *zxdg_decoration_manager_v1_interface, version, 1);
      case "wp_viewporter";  viewporter = bind(name, *wp_viewporter_interface, version, 1);
      case "wp_fractional_scale_manager_v1"; fractional_manager = bind(name, *wp_fractional_scale_manager_v1_interface, version, 1);
      case "wp_cursor_shape_manager_v1"; cursor_shape_manager = bind(name, *wp_cursor_shape_manager_v1_interface, version, 1);
      case "xdg_activation_v1"; activation = bind(name, *xdg_activation_v1_interface, version, 1);
      case "zwp_idle_inhibit_manager_v1"; idle_manager = bind(name, *zwp_idle_inhibit_manager_v1_interface, version, 1);
      case "wp_presentation";
        presentation = bind(name, *wp_presentation_interface, version, 1);
        listen(presentation, .PRESENTATION);
    }
}

on_surface :: (opcode: u32, args: *wl_argument) {
    if opcode == WL_SURFACE_EVENT_ENTER || opcode == WL_SURFACE_EVENT_LEAVE {
        for * outputs  if it.proxy == args[0].o  it.entered = opcode == WL_SURFACE_EVENT_ENTER;
        if wl.wl_proxy_get_version(surface) < 6 {
            s: s32 = 1;
            for outputs  if it.entered  s = max(s, it.scale);
            if s != buffer_scale { buffer_scale = s; apply_size(); }
        }
    } else if opcode == WL_SURFACE_EVENT_PREFERRED_BUFFER_SCALE {
        s := max(args[0].i, 1);
        if s != buffer_scale { buffer_scale = s; apply_size(); }
    }
}

on_toplevel :: (opcode: u32, args: *wl_argument) {
    if opcode == XDG_TOPLEVEL_EVENT_CONFIGURE {
        pending.w, pending.h = args[0].i, args[1].i;
        pending.maximized, pending.fullscreen, pending.suspended = false, false, false;
        for wl_array_view(args[2].a, u32) {
            if it == {
              case XDG_TOPLEVEL_STATE_MAXIMIZED;  pending.maximized = true;
              case XDG_TOPLEVEL_STATE_FULLSCREEN; pending.fullscreen = true;
              case XDG_TOPLEVEL_STATE_SUSPENDED;  pending.suspended = true;
            }
        }
    } else if opcode == XDG_TOPLEVEL_EVENT_CLOSE {
        gw_close_requested();
    }
}

on_seat :: (opcode: u32, args: *wl_argument) {
    if opcode != WL_SEAT_EVENT_CAPABILITIES  return;
    caps := args[0].u;
    if (caps & WL_SEAT_CAPABILITY_POINTER) && !pointer {
        pointer = wl_seat_get_pointer(seat);
        listen(pointer, .POINTER);
        if cursor_shape_manager  cursor_shape_device = wp_cursor_shape_manager_v1_get_pointer(cursor_shape_manager, pointer);
    }
    if (caps & WL_SEAT_CAPABILITY_KEYBOARD) && !keyboard {
        keyboard = wl_seat_get_keyboard(seat);
        listen(keyboard, .KEYBOARD);
    }
}

BTN_LEFT   :: 0x110;
BTN_RIGHT  :: 0x111;
BTN_MIDDLE :: 0x112;

on_pointer :: (opcode: u32, args: *wl_argument) {
    s := cast(float) scale();
    if opcode == {
      case WL_POINTER_EVENT_ENTER;
        pointer_on_us = args[1].o == surface;   // (libdecor's frame is ours too)
        if !pointer_on_us  return;
        pointer_serial = args[0].u;
        pointer_x, pointer_y = wl_fixed_to_float(args[2].f) * s, wl_fixed_to_float(args[3].f) * s;
        gw_mouse_move(cast(s32) pointer_x, cast(s32) pointer_y);
        apply_cursor();   // the compositor forgets it on enter
      case WL_POINTER_EVENT_LEAVE;
        if !pointer_on_us  return;
        pointer_on_us = false;
        gw_mouse_leave();
      case WL_POINTER_EVENT_MOTION;
        if !pointer_on_us  return;
        pointer_x, pointer_y = wl_fixed_to_float(args[1].f) * s, wl_fixed_to_float(args[2].f) * s;
        gw_mouse_move(cast(s32) pointer_x, cast(s32) pointer_y);
      case WL_POINTER_EVENT_BUTTON;
        if !pointer_on_us  return;
        button := args[2].u;
        pressed := args[3].u == WL_POINTER_BUTTON_STATE_PRESSED;
        b: u8 = ifx button == BTN_LEFT then cast(u8) 1 else ifx button == BTN_RIGHT then cast(u8) 3 else ifx button == BTN_MIDDLE then cast(u8) 2 else 0;
        if b  gw_mouse_button(b, pressed, cast(s32) pointer_x, cast(s32) pointer_y);
      case WL_POINTER_EVENT_AXIS;
        if args[1].u == WL_POINTER_AXIS_VERTICAL_SCROLL  wheel_smooth += wl_fixed_to_float(args[2].f);
        if wl.wl_proxy_get_version(pointer) < 5  flush_wheel();   // no frame events
      case WL_POINTER_EVENT_AXIS_DISCRETE;
        if args[0].u == WL_POINTER_AXIS_VERTICAL_SCROLL  wheel_discrete += args[1].i;
      case WL_POINTER_EVENT_AXIS_VALUE120;
        if args[0].u == WL_POINTER_AXIS_VERTICAL_SCROLL  wheel_value120 += args[1].i;
      case WL_POINTER_EVENT_FRAME;
        flush_wheel();
    }
}

// One pointer frame's scrolling, as notches up (Wayland's are down).
flush_wheel :: () {
    notches: float;
    if wheel_value120       notches = -wheel_value120 / 120.0;
    else if wheel_discrete  notches = -cast(float) wheel_discrete;
    else if wheel_smooth    notches = -wheel_smooth / 10.0;   // a touchpad: about 10 to a notch
    wheel_value120, wheel_discrete, wheel_smooth = 0, 0, 0;
    if notches != 0 && pointer_on_us  gw_wheel(notches);
}

apply_cursor :: () {
    if !pointer || !pointer_serial || !pointer_on_us  return;
    if !cursor_name.count {
        wl_pointer_set_cursor(pointer, pointer_serial, null, 0, 0);
        wl.wl_display_flush(display);
        return;
    }
    if cursor_shape_device {
        shape: u32 = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT;
        if cursor_name == {
          case "pointer";     shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER;
          case "text";        shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT;
          case "ew-resize";   shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_EW_RESIZE;
          case "ns-resize";   shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NS_RESIZE;
          case "nwse-resize"; shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NWSE_RESIZE;
          case "nesw-resize"; shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NESW_RESIZE;
        }
        wp_cursor_shape_device_v1_set_shape(cursor_shape_device, pointer_serial, shape);
        wl.wl_display_flush(display);
        return;
    }
    // The cursor theme's picture (XCURSOR_THEME, XCURSOR_SIZE), at the scale.
    if !wl_cursor_loaded || !shm  return;
    s := max(cast(s64) buffer_scale, cast(s64) (scale() + 0.99));
    if !cursor_theme || cursor_theme_scale != s {
        if cursor_theme  wl_cursor_lib.wl_cursor_theme_destroy(cursor_theme);
        size := 24;
        size_c := getenv("XCURSOR_SIZE");
        if size_c  size = max(8, string_to_int(to_string(size_c)));
        cursor_theme = wl_cursor_lib.wl_cursor_theme_load(getenv("XCURSOR_THEME"), cast(s32) (size * s), shm);
        cursor_theme_scale = s;
    }
    if !cursor_theme  return;
    cursor := wl_cursor_lib.wl_cursor_theme_get_cursor(cursor_theme, temp_c_string(cursor_name));
    if !cursor  cursor = wl_cursor_lib.wl_cursor_theme_get_cursor(cursor_theme, "left_ptr");
    if !cursor || !cursor.image_count  return;
    image := cursor.images[0];
    buffer := wl_cursor_lib.wl_cursor_image_get_buffer(image);
    if !buffer  return;
    if !cursor_surface  cursor_surface = wl_compositor_create_surface(compositor);
    wl_surface_set_buffer_scale(cursor_surface, cast(s32) s);
    wl_surface_attach(cursor_surface, buffer, 0, 0);
    wl_surface_damage(cursor_surface, 0, 0, 0x7FFF_FFFF, 0x7FFF_FFFF);
    wl_surface_commit(cursor_surface);
    wl_pointer_set_cursor(pointer, pointer_serial, cursor_surface, cast(s32) (image.hotspot_x / s), cast(s32) (image.hotspot_y / s));
    wl.wl_display_flush(display);
}

on_keyboard :: (opcode: u32, args: *wl_argument) {
    if opcode == {
      case WL_KEYBOARD_EVENT_KEYMAP;
        fd := args[1].h;
        size := args[2].u;
        defer close(fd);
        if args[0].u != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1  return;
        map := mmap(null, size, PROT_READ, MAP_PRIVATE, fd, 0);
        if map == MAP_FAILED  return;
        defer munmap(map, size);
        keymap := xkb.xkb_keymap_new_from_string(xkb_context, map, XKB_KEYMAP_FORMAT_TEXT_V1, 0);
        if !keymap  return;
        if xkb_state  xkb.xkb_state_unref(xkb_state);
        if xkb_keymap  xkb.xkb_keymap_unref(xkb_keymap);
        xkb_keymap = keymap;
        xkb_state = xkb.xkb_state_new(keymap);

      case WL_KEYBOARD_EVENT_ENTER;
        gw_focus(true);
      case WL_KEYBOARD_EVENT_LEAVE;
        repeat_key = 0;
        gw_focus(false);

      case WL_KEYBOARD_EVENT_KEY;
        key := args[2].u;
        if args[3].u == WL_KEYBOARD_KEY_STATE_PRESSED {
            key_down(key, false);
            if xkb_keymap && xkb.xkb_keymap_key_repeats(xkb_keymap, key + 8) && repeat_rate > 0 {
                repeat_key = key;
                repeat_next = seconds_since_init() + repeat_delay / 1000.0;
            }
        } else {
            if key == repeat_key  repeat_key = 0;
            gw_key_up(evdev_to_vk(key), layout_vk(key));
        }

      case WL_KEYBOARD_EVENT_MODIFIERS;
        if !xkb_state  return;
        xkb.xkb_state_update_mask(xkb_state, args[1].u, args[2].u, args[3].u, 0, 0, args[4].u);
        shift = xkb.xkb_state_mod_name_is_active(xkb_state, "Shift", XKB_STATE_MODS_EFFECTIVE) > 0;
        ctrl  = xkb.xkb_state_mod_name_is_active(xkb_state, "Control", XKB_STATE_MODS_EFFECTIVE) > 0;
        alt   = xkb.xkb_state_mod_name_is_active(xkb_state, "Mod1", XKB_STATE_MODS_EFFECTIVE) > 0;
        gw_set_modifiers(shift, ctrl, alt);

      case WL_KEYBOARD_EVENT_REPEAT_INFO;
        repeat_rate, repeat_delay = args[0].i, args[1].i;
    }
}

// Letters as the layout types them (the Esc window's Ctrl+Z on AZERTY).
layout_vk :: (key: u32) -> u32 {
    position := evdev_to_vk(key);
    if !xkb_keymap || !xkb_state  return position;
    syms: *u32;
    layout := xkb.xkb_state_key_get_layout(xkb_state, key + 8);
    if xkb.xkb_keymap_key_get_syms_by_level(xkb_keymap, key + 8, layout, 0, *syms) <= 0  return position;
    sym := syms[0];
    if sym >= #char "a" && sym <= #char "z"  return sym - 32;
    if sym >= #char "A" && sym <= #char "Z"  return sym;
    return position;
}

key_down :: (key: u32, repeat: bool) {
    position := evdev_to_vk(key);
    text: string;
    buffer: [64] u8;
    if xkb_state && !ctrl && !alt {
        sym := xkb.xkb_state_key_get_one_sym(xkb_state, key + 8);
        if sym == 0xFE03  return;   // AltGr
        composing := false;
        if compose_state && !repeat && xkb.xkb_compose_state_feed(compose_state, sym) == XKB_COMPOSE_FEED_ACCEPTED {
            status := xkb.xkb_compose_state_get_status(compose_state);
            if status == XKB_COMPOSE_COMPOSING  composing = true;
            else if status == XKB_COMPOSE_COMPOSED {
                n := xkb.xkb_compose_state_get_utf8(compose_state, buffer.data, buffer.count);
                xkb.xkb_compose_state_reset(compose_state);
                gw_text(string.{max(n, 0), buffer.data});
                return;
            } else if status == XKB_COMPOSE_CANCELLED {
                xkb.xkb_compose_state_reset(compose_state);
                composing = true;
            }
        }
        if !composing {
            n := xkb.xkb_state_key_get_utf8(xkb_state, key + 8, buffer.data, buffer.count);
            text = string.{max(n, 0), buffer.data};
            if text.count == 1 && (text[0] < 0x20 || text[0] == 0x7F)  text = "";   // Enter, Tab, Esc...: keys, not text
        }
    }
    if position  gw_key_down(position, layout_vk(key), repeat, text);
    else         gw_text(text);
}

run_key_repeat :: () {
    if !repeat_key || repeat_rate <= 0  return;
    now := seconds_since_init();
    count := 0;
    while now >= repeat_next && count < 4 {
        key_down(repeat_key, true);
        repeat_next += 1.0 / repeat_rate;
        count += 1;
    }
    if now >= repeat_next  repeat_next = now + 1.0 / repeat_rate;
}

on_output :: (target: *void, opcode: u32, args: *wl_argument) {
    o: *Output;
    for * outputs  if it.proxy == target { o = it; break; }
    if !o  return;
    if opcode == WL_OUTPUT_EVENT_MODE {
        if args[0].u & WL_OUTPUT_MODE_CURRENT { o.w, o.h, o.refresh_mhz = args[1].i, args[2].i, args[3].i; }
    } else if opcode == WL_OUTPUT_EVENT_SCALE {
        o.scale = max(args[0].i, 1);
    }
}
