// The app window on Wayland, for window_linux.jai: an xdg_toplevel with the
// app's own decorations (zxdg_decoration asked for client-side; GNOME has
// none to ask). The caption and edges are handed to the compositor
// (xdg_toplevel.move/resize with the press's serial). The scale follows the
// output: wp_fractional_scale_v1 with wp_viewporter when the compositor has
// them, else the integer buffer scale. Keys through xkbcommon (repeat done
// here: Wayland doesn't repeat keys), compose sequences included; the
// clipboard and dropped files through wl_data_device; cursors by
// wp_cursor_shape_v1, else the cursor theme (libwayland-cursor).
//
// Not yet: text-input-v3 (an input method's Japanese in Notepad; XWayland's
// X11 window has it, TOKI_VIDEO=x11).

#scope_file

child_token: string;   // wl_activation_token_for_child's answer (temporary)

display: *void;
registry: *void;
compositor: *void;
shm: *void;
seat: *void;
wm_base: *void;
data_manager: *void;
data_device: *void;
decoration_manager: *void;
viewporter: *void;
fractional_manager: *void;
cursor_shape_manager: *void;
activation: *void;
surface: *void;
xdg_surface: *void;
toplevel: *void;
decoration: *void;
viewport: *void;
fractional: *void;
pointer: *void;
keyboard: *void;
cursor_shape_device: *void;
cursor_surface: *void;
cursor_theme: *void;
cursor_theme_scale: s64;

saved_context: #Context;

configured: bool;
hidden: bool;
logical_w, logical_h: s64 = 960, 720;   // surface size (logical pixels)
scale120: u32;            // fractional scale (120ths), 0 if none
buffer_scale: s32 = 1;    // integer scale (preferred, or the outputs')
pending: struct { w, h: s64; maximized, resizing, activated, suspended: bool; };

last_serial: u32;         // the latest input serial (move, resize, the clipboard)
pointer_serial: u32;      // the pointer's enter serial (set_cursor)
pointer_x, pointer_y: float;
wheel_value120: s32;      // this frame's high-resolution wheel (v8)
wheel_discrete: s32;
wheel_smooth: float;

xkb_context: *void;
xkb_keymap: *void;
xkb_state: *void;
compose_state: *void;
repeat_rate: s32 = 25;
repeat_delay: s32 = 600;
repeat_key: u32;          // evdev code of the key repeating, 0 if none
repeat_next: float64;

frame_callback: *void;    // the last present's wl_surface.frame, until it's done
frame_requested_at: float64;

Output :: struct { proxy: *void; scale: s32 = 1; w, h: s32; refresh_mhz: s32; entered: bool; }
outputs: [..] Output;

// The clipboard: ours (a data source) or another program's (an offer).
Offer :: struct { proxy: *void; mimes: [..] string; }
own_source: *void;
own_text: string;
selection_offer: *Offer;
drag_offer: *Offer;
drag_path: string;
drag_serial: u32;

Kind :: enum u8 { REGISTRY; WM_BASE; SURFACE; XDG_SURFACE; TOPLEVEL; DECORATION; FRACTIONAL; SEAT; POINTER; KEYBOARD;
                  OUTPUT; CALLBACK; DATA_DEVICE; DATA_OFFER; DATA_SOURCE; ACTIVATION_TOKEN; CHILD_TOKEN; }
kinds: [#run type_info(Kind).values.count] Kind;

listen :: (proxy: *void, kind: Kind, data: *void = null) {
    kinds[kind] = kind;
    wl.wl_proxy_add_dispatcher(proxy, dispatch, *kinds[kind], data);
}

#scope_export

wl_window_create :: (title: string, logical_w_in: s32, logical_h_in: s32) -> bool, string {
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
    wl.wl_display_roundtrip(display);   // the seat's capabilities, the outputs' scales

    surface = wl_compositor_create_surface(compositor);
    listen(surface, .SURFACE);
    if fractional_manager && viewporter {
        viewport = wp_viewporter_get_viewport(viewporter, surface);
        fractional = wp_fractional_scale_manager_v1_get_fractional_scale(fractional_manager, surface);
        listen(fractional, .FRACTIONAL);
    }
    xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
    listen(xdg_surface, .XDG_SURFACE);
    toplevel = xdg_surface_get_toplevel(xdg_surface);
    listen(toplevel, .TOPLEVEL);
    xdg_toplevel_set_title(toplevel, temp_c_string(title));
    xdg_toplevel_set_app_id(toplevel, "tokimeki-patcher");   // the .desktop file's name
    xdg_toplevel_set_min_size(toplevel, 720, 640);
    if decoration_manager {
        decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(decoration_manager, toplevel);
        listen(decoration, .DECORATION);
        zxdg_toplevel_decoration_v1_set_mode(decoration, ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE);
    }
    logical_w, logical_h = logical_w_in, logical_h_in;
    // A first scale guess from the outputs (the surface enters one only once shown).
    for outputs  buffer_scale = max(buffer_scale, it.scale);
    wl_surface_commit(surface);
    start := seconds_since_init();
    while !configured && seconds_since_init() - start < 2 {
        if wl.wl_display_dispatch(display) < 0  return false, "The compositor closed the connection";
    }
    if !configured  return false, "The compositor didn't configure the window";

    linux_window.wl_display = display;
    linux_window.wl_surface = surface;
    apply_size();
    return true, "";
}

wl_window_show :: () {
    hidden = false;
    // Started by a launcher that handed us an activation token: use it.
    token := getenv("XDG_ACTIVATION_TOKEN");
    if token && token[0] && activation {
        xdg_activation_v1_activate(activation, token, surface);
        unsetenv("XDG_ACTIVATION_TOKEN");   // not for the programs this one starts
    }
    wl.wl_display_flush(display);
}

// Unmaps the window (only at shutdown, while a cancel finishes).
wl_window_hide :: () {
    if !surface  return;
    hidden = true;
    wl_surface_attach(surface, null, 0, 0);
    wl_surface_commit(surface);
    wl.wl_display_flush(display);
}

// Wayland lets a window come forward only with a token tied to recent
// input; asked for with the last serial, the compositor may refuse
// (it then usually marks the window as wanting attention).
wl_bring_to_front :: () {
    if !activation || !surface  return;
    token := xdg_activation_v1_get_activation_token(activation);
    listen(token, .ACTIVATION_TOKEN);
    if seat && last_serial  xdg_activation_token_v1_set_serial(token, last_serial, seat);
    xdg_activation_token_v1_set_surface(token, surface);
    xdg_activation_token_v1_commit(token);
    wl.wl_display_flush(display);
}

// A token for a program this one starts (XDG_ACTIVATION_TOKEN), tied to
// the last input (the click on Play), so its window may come to the front.
// Waits for the compositor (a round trip); "" without xdg-activation.
wl_activation_token_for_child :: () -> string {
    if !activation || !surface  return "";
    child_token = "";
    token := xdg_activation_v1_get_activation_token(activation);
    listen(token, .CHILD_TOKEN);
    if seat && last_serial  xdg_activation_token_v1_set_serial(token, last_serial, seat);
    xdg_activation_token_v1_set_surface(token, surface);
    xdg_activation_token_v1_set_app_id(token, "tokimeki-patcher");
    xdg_activation_token_v1_commit(token);
    wl.wl_display_roundtrip(display);
    return child_token;
}

wl_window_destroy :: () {
    if !display  return;
    if toplevel  xdg_toplevel_destroy(toplevel);
    if xdg_surface  xdg_surface_destroy(xdg_surface);
    toplevel, xdg_surface = null, null;
    wl.wl_display_flush(display);
    // The surface and the connection stay: the Vulkan surface may still refer to them.
}

wl_pump :: (wait: bool, timeout_ms: u32) {
    if !display  return;
    // Due key repeats first; the wait never passes the next one.
    timeout := ifx wait then (ifx timeout_ms == 0xFFFFFFFF then -1 else cast(s32) timeout_ms) else 0;
    if repeat_key {
        now := seconds_since_init();
        due := cast(s32) max(cast(float64) 0, (repeat_next - now) * 1000);
        if timeout < 0 || due < timeout  timeout = due;
    }
    while wl.wl_display_prepare_read(display) != 0  wl.wl_display_dispatch_pending(display);
    wl.wl_display_flush(display);
    pfd := pollfd.{fd = wl.wl_display_get_fd(display), events = POLLIN};
    if poll(*pfd, 1, timeout) > 0 && (pfd.revents & POLLIN) {
        wl.wl_display_read_events(display);
    } else {
        wl.wl_display_cancel_read(display);
    }
    wl.wl_display_dispatch_pending(display);
    run_key_repeat();
    if wl.wl_display_get_error(display) != 0 && !input.closing {
        log_error("The Wayland connection failed");
        input.closing = true;
    }
}

wl_minimize :: () { if toplevel { xdg_toplevel_set_minimized(toplevel); wl.wl_display_flush(display); } }

wl_toggle_maximize :: () {
    if !toplevel  return;
    if window_maximized  xdg_toplevel_unset_maximized(toplevel);
    else                 xdg_toplevel_set_maximized(toplevel);
    wl.wl_display_flush(display);
}

wl_restore :: () { wl_bring_to_front(); }

wl_monitor_size :: () -> w: s64, h: s64, work_h: s64 {
    best: *Output;
    for * outputs  if it.entered { best = it; break; }
    if !best && outputs.count  best = *outputs[0];
    if !best || !best.w  return 0, 0, 0;
    // (Wayland doesn't say where panels are: about a 32 px panel is left.)
    return best.w, best.h, best.h - 32 * best.scale;
}

wl_set_cursor :: (kind: Cursor_Kind) {
    if !pointer || !pointer_serial  return;
    if cursor_shape_device {
        shape: u32 = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT;
        if kind == {
          case .HAND;      shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER;
          case .IBEAM;     shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT;
          case .SIZE_WE;   shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_EW_RESIZE;
          case .SIZE_NS;   shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NS_RESIZE;
          case .SIZE_NWSE; shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NWSE_RESIZE;
          case .SIZE_NESW; shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NESW_RESIZE;
        }
        wp_cursor_shape_device_v1_set_shape(cursor_shape_device, pointer_serial, shape);
        wl.wl_display_flush(display);
        return;
    }
    // The cursor theme's picture (XCURSOR_THEME, XCURSOR_SIZE), at the scale.
    if !wl_cursor_loaded || !shm  return;
    scale := max(cast(s64) buffer_scale, cast(s64) ((window_dpi + 95) / 96));
    if !cursor_theme || cursor_theme_scale != scale {
        if cursor_theme  wl_cursor_lib.wl_cursor_theme_destroy(cursor_theme);
        size := 24;
        size_c := getenv("XCURSOR_SIZE");
        if size_c  size = max(8, string_to_int(to_string(size_c)));
        theme_c := getenv("XCURSOR_THEME");
        cursor_theme = wl_cursor_lib.wl_cursor_theme_load(theme_c, cast(s32) (size * scale), shm);
        cursor_theme_scale = scale;
    }
    if !cursor_theme  return;
    css, legacy := cursor_names(kind);
    cursor := wl_cursor_lib.wl_cursor_theme_get_cursor(cursor_theme, temp_c_string(css));
    if !cursor  cursor = wl_cursor_lib.wl_cursor_theme_get_cursor(cursor_theme, temp_c_string(legacy));
    if !cursor || !cursor.image_count  return;
    image := cursor.images[0];
    buffer := wl_cursor_lib.wl_cursor_image_get_buffer(image);
    if !buffer  return;
    if !cursor_surface  cursor_surface = wl_compositor_create_surface(compositor);
    wl_surface_set_buffer_scale(cursor_surface, cast(s32) scale);
    wl_surface_attach(cursor_surface, buffer, 0, 0);
    wl_surface_damage(cursor_surface, 0, 0, 0x7FFF_FFFF, 0x7FFF_FFFF);
    wl_surface_commit(cursor_surface);
    wl_pointer_set_cursor(pointer, pointer_serial, cursor_surface, cast(s32) (image.hotspot_x / scale), cast(s32) (image.hotspot_y / scale));
    wl.wl_display_flush(display);
}

wl_clipboard_set :: (text: string) {
    if !data_manager || !data_device  return;
    free(own_text);
    own_text = copy_string(text);
    if own_source  wl_data_source_destroy(own_source);
    own_source = wl_data_device_manager_create_data_source(data_manager);
    listen(own_source, .DATA_SOURCE);
    for string.["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "TEXT", "STRING"]  wl_data_source_offer(own_source, temp_c_string(it));
    wl_data_device_set_selection(data_device, own_source, last_serial);
    wl.wl_display_flush(display);
}

wl_clipboard_get :: () -> string {
    if own_source  return copy_string(own_text);
    if !selection_offer  return "";
    mime := pick_mime(selection_offer, .["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "TEXT", "STRING"]);
    if !mime.count  return "";
    return copy_string(cast(string) receive(selection_offer, mime));
}

// Before a present: false while the previous one's frame callback hasn't
// come back (the window is hidden or on no output: Mesa's FIFO present
// would block until it's shown again).
wl_frame_ready :: () -> bool {
    if !frame_callback  return true;
    linux_window.occluded = seconds_since_init() - frame_requested_at > 0.1;
    return false;
}

// Asks for the next frame callback; the present commits it with the frame.
wl_frame_presenting :: () {
    if !surface || frame_callback  return;
    frame_callback = wl_surface_frame(surface);
    listen(frame_callback, .CALLBACK);
    frame_requested_at = seconds_since_init();
}

// The surface's state that goes with a resized frame (the next present
// commits it): the viewport's size, or the buffer scale.
wl_surface_prepare :: (w: s64, h: s64) {
    if !surface  return;
    if viewport && scale120 {
        wp_viewport_set_destination(viewport, cast(s32) logical_w, cast(s32) logical_h);
        wl_surface_set_buffer_scale(surface, 1);
    } else {
        wl_surface_set_buffer_scale(surface, buffer_scale);
    }
}

#scope_file

scale :: () -> float64 {
    if viewport && scale120  return scale120 / 120.0;
    return cast(float64) buffer_scale;
}

// Physical size and DPI from the logical size and the scale.
apply_size :: () {
    s := scale();
    w := cast(s64) (logical_w * s + 0.5);
    h := cast(s64) (logical_h * s + 0.5);
    dpi := cast(u32) (96 * s + 0.5);
    if w != window_w || h != window_h || dpi != window_dpi {
        linux_resized(w, h, dpi);
        wl_surface_prepare(w, h);
    }
}

bind :: (name: u32, iface: *wl_interface, offered: u32, wanted: u32) -> *void {
    return wl_registry_bind(registry, name, iface, min(offered, wanted));
}

c_string :: (p: *u8) -> string { return ifx p then to_string(p) else ""; }

dispatch :: (impl: *void, target: *void, opcode: u32, message: *wl_message, args: *wl_argument) -> s32 #c_call {
    push_context saved_context {
        kind := (cast(*Kind) impl).*;
        if kind == {
          case .REGISTRY;         on_registry(opcode, args);
          case .WM_BASE;          if opcode == XDG_WM_BASE_EVENT_PING  xdg_wm_base_pong(wm_base, args[0].u);
          case .SURFACE;          on_surface(opcode, args);
          case .XDG_SURFACE;      on_xdg_surface(opcode, args);
          case .TOPLEVEL;         on_toplevel(opcode, args);
          case .DECORATION;       // (client-side asked; a server-side answer is ignored: the frame stays ours)
          case .FRACTIONAL;
            if opcode == WP_FRACTIONAL_SCALE_V1_EVENT_PREFERRED_SCALE { scale120 = args[0].u; apply_size(); }
          case .SEAT;             on_seat(opcode, args);
          case .POINTER;          on_pointer(opcode, args);
          case .KEYBOARD;         on_keyboard(opcode, args);
          case .OUTPUT;           on_output(target, opcode, args);
          case .CALLBACK;
            if target == frame_callback { wl.wl_proxy_destroy(frame_callback); frame_callback = null; linux_window.occluded = false; }
            else wl.wl_proxy_destroy(target);
          case .DATA_DEVICE;      on_data_device(opcode, args);
          case .DATA_OFFER;
            if opcode == WL_DATA_OFFER_EVENT_OFFER {
                offer := cast(*Offer) wl.wl_proxy_get_user_data(target);
                if offer  array_add(*offer.mimes, copy_string(c_string(args[0].s)));
            }
          case .DATA_SOURCE;      on_data_source(target, opcode, args);
          case .CHILD_TOKEN;
            if opcode == XDG_ACTIVATION_TOKEN_V1_EVENT_DONE {
                child_token = tprint("%", c_string(args[0].s));
                xdg_activation_token_v1_destroy(target);
            }
          case .ACTIVATION_TOKEN;
            if opcode == XDG_ACTIVATION_TOKEN_V1_EVENT_DONE {
                if surface  xdg_activation_v1_activate(activation, args[0].s, surface);
                xdg_activation_token_v1_destroy(target);
                wl.wl_display_flush(display);
            }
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
      case "wl_compositor";       compositor = bind(name, *wl_compositor_interface, version, 6);
      case "wl_shm";              shm = bind(name, *wl_shm_interface, version, 1);
      case "wl_seat";
        if seat  return;   // the first seat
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
      case "wl_data_device_manager"; data_manager = bind(name, *wl_data_device_manager_interface, version, 3);
      case "zxdg_decoration_manager_v1"; decoration_manager = bind(name, *zxdg_decoration_manager_v1_interface, version, 1);
      case "wp_viewporter";       viewporter = bind(name, *wp_viewporter_interface, version, 1);
      case "wp_fractional_scale_manager_v1"; fractional_manager = bind(name, *wp_fractional_scale_manager_v1_interface, version, 1);
      case "wp_cursor_shape_manager_v1"; cursor_shape_manager = bind(name, *wp_cursor_shape_manager_v1_interface, version, 1);
      case "xdg_activation_v1";   activation = bind(name, *xdg_activation_v1_interface, version, 1);
    }
    if seat && data_manager && !data_device {
        data_device = wl_data_device_manager_get_data_device(data_manager, seat);
        listen(data_device, .DATA_DEVICE);
    }
}

on_surface :: (opcode: u32, args: *wl_argument) {
    if opcode == WL_SURFACE_EVENT_ENTER || opcode == WL_SURFACE_EVENT_LEAVE {
        for * outputs  if it.proxy == args[0].o  it.entered = opcode == WL_SURFACE_EVENT_ENTER;
        // The integer scale: the largest of the outputs the window is on,
        // unless the compositor says which it prefers (wl_surface v6).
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

on_xdg_surface :: (opcode: u32, args: *wl_argument) {
    if opcode != XDG_SURFACE_EVENT_CONFIGURE  return;
    xdg_surface_ack_configure(xdg_surface, args[0].u);
    configured = true;
    if pending.w > 0 && pending.h > 0 { logical_w, logical_h = pending.w, pending.h; }
    window_maximized = pending.maximized;
    window_live_resize = pending.resizing;
    linux_window.occluded = pending.suspended;
    apply_size();
}

on_toplevel :: (opcode: u32, args: *wl_argument) {
    if opcode == XDG_TOPLEVEL_EVENT_CONFIGURE {
        pending.w, pending.h = args[0].i, args[1].i;
        pending.maximized, pending.resizing, pending.activated, pending.suspended = false, false, false, false;
        for wl_array_view(args[2].a, u32) {
            if it == {
              case XDG_TOPLEVEL_STATE_MAXIMIZED;  pending.maximized = true;
              case XDG_TOPLEVEL_STATE_FULLSCREEN; pending.maximized = true;
              case XDG_TOPLEVEL_STATE_RESIZING;   pending.resizing = true;
              case XDG_TOPLEVEL_STATE_ACTIVATED;  pending.activated = true;
              case XDG_TOPLEVEL_STATE_SUSPENDED;  pending.suspended = true;
            }
        }
    } else if opcode == XDG_TOPLEVEL_EVENT_CLOSE {
        input.close_requested = true;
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
        pointer_serial = args[0].u;
        pointer_x, pointer_y = wl_fixed_to_float(args[2].f) * s, wl_fixed_to_float(args[3].f) * s;
        linux_mouse_move(pointer_x, pointer_y);
        input_show_cursor_force();
      case WL_POINTER_EVENT_LEAVE;
        linux_mouse_leave();
      case WL_POINTER_EVENT_MOTION;
        pointer_x, pointer_y = wl_fixed_to_float(args[1].f) * s, wl_fixed_to_float(args[2].f) * s;
        linux_mouse_move(pointer_x, pointer_y);
      case WL_POINTER_EVENT_BUTTON;
        serial := args[0].u;
        last_serial = serial;
        button := args[2].u;
        pressed := args[3].u == WL_POINTER_BUTTON_STATE_PRESSED;
        b: u32 = ifx button == BTN_LEFT then cast(u32) 1 else ifx button == BTN_RIGHT then cast(u32) 3 else ifx button == BTN_MIDDLE then cast(u32) 2 else 0;
        if !b  return;
        if pressed {
            hit := linux_button_down(b, pointer_x, pointer_y, seconds_since_init());
            if hit == .CAPTION  xdg_toplevel_move(toplevel, seat, serial);
            else if hit != .CLIENT {
                edge: u32;
                if hit == {
                  case .N;  edge = XDG_TOPLEVEL_RESIZE_EDGE_TOP;
                  case .S;  edge = XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM;
                  case .W;  edge = XDG_TOPLEVEL_RESIZE_EDGE_LEFT;
                  case .E;  edge = XDG_TOPLEVEL_RESIZE_EDGE_RIGHT;
                  case .NW; edge = XDG_TOPLEVEL_RESIZE_EDGE_TOP_LEFT;
                  case .NE; edge = XDG_TOPLEVEL_RESIZE_EDGE_TOP_RIGHT;
                  case .SW; edge = XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_LEFT;
                  case .SE; edge = XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_RIGHT;
                }
                xdg_toplevel_resize(toplevel, seat, serial, edge);
            }
        } else {
            linux_button_up(b, pointer_x, pointer_y);
        }
      case WL_POINTER_EVENT_AXIS;
        if args[1].u == WL_POINTER_AXIS_VERTICAL_SCROLL  wheel_smooth += wl_fixed_to_float(args[2].f);
      case WL_POINTER_EVENT_AXIS_DISCRETE;
        if args[0].u == WL_POINTER_AXIS_VERTICAL_SCROLL  wheel_discrete += args[1].i;
      case WL_POINTER_EVENT_AXIS_VALUE120;
        if args[0].u == WL_POINTER_AXIS_VERTICAL_SCROLL  wheel_value120 += args[1].i;
      case WL_POINTER_EVENT_FRAME;
        flush_wheel();
    }
    if wl.wl_proxy_get_version(pointer) < 5 && opcode == WL_POINTER_EVENT_AXIS  flush_wheel();   // no frame events
}

// One pointer frame's scrolling, as notches up (Wayland's are down).
flush_wheel :: () {
    if wheel_value120       input.wheel -= wheel_value120 / 120.0;
    else if wheel_discrete  input.wheel -= cast(float) wheel_discrete;
    else if wheel_smooth    input.wheel -= wheel_smooth / 10.0;   // a touchpad: about 10 to a notch
    wheel_value120, wheel_discrete, wheel_smooth = 0, 0, 0;
}

input_show_cursor_force :: () {
    // The compositor forgets the cursor on enter: set it again.
    wl_set_cursor(linux_cursor());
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
        if xkb_keymap xkb.xkb_keymap_unref(xkb_keymap);
        xkb_keymap = keymap;
        xkb_state = xkb.xkb_state_new(keymap);

      case WL_KEYBOARD_EVENT_ENTER;
        last_serial = args[0].u;
        linux_focus(true);
      case WL_KEYBOARD_EVENT_LEAVE;
        repeat_key = 0;
        linux_focus(false);

      case WL_KEYBOARD_EVENT_KEY;
        last_serial = args[0].u;
        key := args[2].u;
        down := args[3].u == WL_KEYBOARD_KEY_STATE_PRESSED;
        if down {
            key_down(key, false);
            if xkb_keymap && xkb.xkb_keymap_key_repeats(xkb_keymap, key + 8) && repeat_rate > 0 {
                repeat_key = key;
                repeat_next = seconds_since_init() + repeat_delay / 1000.0;
            }
        } else {
            if key == repeat_key  repeat_key = 0;
            key_up(key);
        }

      case WL_KEYBOARD_EVENT_MODIFIERS;
        if !xkb_state  return;
        xkb.xkb_state_update_mask(xkb_state, args[1].u, args[2].u, args[3].u, 0, 0, args[4].u);
        input.shift = xkb.xkb_state_mod_name_is_active(xkb_state, "Shift", XKB_STATE_MODS_EFFECTIVE) > 0;
        input.ctrl  = xkb.xkb_state_mod_name_is_active(xkb_state, "Control", XKB_STATE_MODS_EFFECTIVE) > 0;
        input.alt   = xkb.xkb_state_mod_name_is_active(xkb_state, "Mod1", XKB_STATE_MODS_EFFECTIVE) > 0;

      case WL_KEYBOARD_EVENT_REPEAT_INFO;
        repeat_rate, repeat_delay = args[0].i, args[1].i;
    }
}

key_vk :: (key: u32) -> u32 {
    // The unshifted symbol of the key in the current layout, for letters.
    sym: u32;
    if xkb_keymap && xkb_state {
        syms: *u32;
        layout := xkb.xkb_state_key_get_layout(xkb_state, key + 8);
        if xkb.xkb_keymap_key_get_syms_by_level(xkb_keymap, key + 8, layout, 0, *syms) > 0  sym = syms[0];
    }
    if sym == 0xFE03  return 0;   // AltGr: not Alt
    return linux_vk(key, sym);
}

key_down :: (key: u32, repeat: bool) {
    vk := key_vk(key);
    if !vk && !xkb_state  return;
    text: string;
    buffer: [64] u8;
    if xkb_state && !input.ctrl && !input.alt {
        sym := xkb.xkb_state_key_get_one_sym(xkb_state, key + 8);
        n: s32;
        composing := false;
        if compose_state && !repeat && xkb.xkb_compose_state_feed(compose_state, sym) == XKB_COMPOSE_FEED_ACCEPTED {
            status := xkb.xkb_compose_state_get_status(compose_state);
            if status == XKB_COMPOSE_COMPOSING  composing = true;
            else if status == XKB_COMPOSE_COMPOSED {
                n = xkb.xkb_compose_state_get_utf8(compose_state, buffer.data, buffer.count);
                xkb.xkb_compose_state_reset(compose_state);
                composing = true;
                text = string.{n, buffer.data};
                if vk  linux_key_down(vk, repeat, text);
                else   linux_add_text(text);
                return;
            } else if status == XKB_COMPOSE_CANCELLED {
                xkb.xkb_compose_state_reset(compose_state);
                composing = true;
            }
        }
        if !composing {
            n = xkb.xkb_state_key_get_utf8(xkb_state, key + 8, buffer.data, buffer.count);
            text = string.{max(n, 0), buffer.data};
        }
    }
    if vk  linux_key_down(vk, repeat, text);
    else   linux_add_text(text);
}

key_up :: (key: u32) {
    vk := key_vk(key);
    if vk  linux_key_up(vk);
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
    if now >= repeat_next  repeat_next = now + 1.0 / repeat_rate;   // fell behind: no burst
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

on_data_device :: (opcode: u32, args: *wl_argument) {
    s := cast(float) scale();
    if opcode == {
      case WL_DATA_DEVICE_EVENT_DATA_OFFER;
        // A new offer (for the clipboard or a drag): its types come next.
        offer := New(Offer);
        offer.proxy = args[0].o;
        listen(offer.proxy, .DATA_OFFER, offer);
        wl.wl_proxy_set_user_data(offer.proxy, offer);

      case WL_DATA_DEVICE_EVENT_SELECTION;
        if selection_offer && selection_offer != drag_offer  free_offer(selection_offer);
        selection_offer = null;
        if args[0].o  selection_offer = cast(*Offer) wl.wl_proxy_get_user_data(args[0].o);

      case WL_DATA_DEVICE_EVENT_ENTER;
        drag_serial = args[0].u;
        if drag_offer  free_offer(drag_offer);
        drag_offer = ifx args[4].o then cast(*Offer) wl.wl_proxy_get_user_data(args[4].o) else null;
        free(drag_path);
        drag_path = "";
        x, y := wl_fixed_to_float(args[2].f) * s, wl_fixed_to_float(args[3].f) * s;
        if drag_offer && array_find(drag_offer.mimes, "text/uri-list") {
            wl_data_offer_accept(drag_offer.proxy, drag_serial, "text/uri-list");
            if wl.wl_proxy_get_version(drag_offer.proxy) >= 3
                wl_data_offer_set_actions(drag_offer.proxy, WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY, WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
            drag_path = copy_string(first_file_of_uri_list(cast(string) receive(drag_offer, "text/uri-list")));
        } else if drag_offer {
            wl_data_offer_accept(drag_offer.proxy, drag_serial, null);
        }
        linux_drag(drag_path, x, y);

      case WL_DATA_DEVICE_EVENT_MOTION;
        linux_drag(drag_path, wl_fixed_to_float(args[1].f) * s, wl_fixed_to_float(args[2].f) * s);

      case WL_DATA_DEVICE_EVENT_LEAVE;
        linux_drag("", 0, 0);
        if drag_offer { free_offer(drag_offer); drag_offer = null; }

      case WL_DATA_DEVICE_EVENT_DROP;
        linux_drop(drag_path);
        if drag_offer {
            if wl.wl_proxy_get_version(drag_offer.proxy) >= 3 && drag_path.count  wl_data_offer_finish(drag_offer.proxy);
            free_offer(drag_offer);
            drag_offer = null;
        }
    }
}

on_data_source :: (target: *void, opcode: u32, args: *wl_argument) {
    if opcode == WL_DATA_SOURCE_EVENT_SEND {
        fd := args[1].h;
        written := 0;
        while written < own_text.count {
            n := write(fd, own_text.data + written, cast(u64) (own_text.count - written));
            if n <= 0  break;
            written += n;
        }
        close(fd);
    } else if opcode == WL_DATA_SOURCE_EVENT_CANCELLED {
        wl_data_source_destroy(target);
        if target == own_source  own_source = null;
    }
}

free_offer :: (offer: *Offer) {
    if !offer  return;
    wl_data_offer_destroy(offer.proxy);
    for offer.mimes  free(it);
    array_free(offer.mimes);
    free(offer);
}

pick_mime :: (offer: *Offer, wanted: [] string) -> string {
    for wanted  if array_find(offer.mimes, it)  return it;
    return "";
}

// An offer's data of `mime` (temporary storage), read through a pipe from
// the program that offers it (up to 2 s).
receive :: (offer: *Offer, mime: string) -> [] u8 {
    fds: [2] s32;
    if pipe2(*fds, O_CLOEXEC) != 0  return .[];
    wl_data_offer_receive(offer.proxy, temp_c_string(mime), fds[1]);
    wl.wl_display_flush(display);
    close(fds[1]);
    defer close(fds[0]);
    data: [..] u8;
    data.allocator = temp;
    buffer: [4096] u8;
    start := seconds_since_init();
    while seconds_since_init() - start < 2 {
        pfd := pollfd.{fd = fds[0], events = POLLIN};
        if poll(*pfd, 1, 100) <= 0  continue;
        n := read(fds[0], buffer.data, buffer.count);
        if n <= 0  break;
        array_add(*data, ..array_view(buffer, 0, n));
    }
    return data;
}
