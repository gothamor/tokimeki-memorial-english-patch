// libwayland-client, libwayland-cursor and libxkbcommon, opened at run time
// (dynlib.jai), for the launcher's window and the game's on Wayland. The
// protocols' interfaces and requests are in wayland_protocols.jai
// (tools/wayland_gen.py); events reach one dispatcher per object
// (wl_proxy_add_dispatcher), so no per-event C callbacks are needed.

wl_dispatcher_func :: #type (impl: *void, target: *void, opcode: u32, message: *wl_message, args: *wl_argument) -> s32 #c_call;

Wayland_Client :: struct {
    wl_display_connect:          (name: *u8) -> *void #c_call;
    wl_display_disconnect:       (d: *void) #c_call;
    wl_display_get_fd:           (d: *void) -> s32 #c_call;
    wl_display_dispatch:         (d: *void) -> s32 #c_call;
    wl_display_dispatch_pending: (d: *void) -> s32 #c_call;
    wl_display_roundtrip:        (d: *void) -> s32 #c_call;
    wl_display_flush:            (d: *void) -> s32 #c_call;
    wl_display_prepare_read:     (d: *void) -> s32 #c_call;
    wl_display_read_events:      (d: *void) -> s32 #c_call;
    wl_display_cancel_read:      (d: *void) #c_call;
    wl_display_get_error:        (d: *void) -> s32 #c_call;
    wl_proxy_marshal_array_flags: (p: *void, opcode: u32, iface: *wl_interface, version: u32, flags: u32, args: *wl_argument) -> *void #c_call;
    wl_proxy_add_dispatcher:     (p: *void, func: wl_dispatcher_func, impl: *void, data: *void) -> s32 #c_call;
    wl_proxy_get_version:        (p: *void) -> u32 #c_call;
    wl_proxy_get_user_data:      (p: *void) -> *void #c_call;
    wl_proxy_set_user_data:      (p: *void, data: *void) #c_call;
    wl_proxy_destroy:            (p: *void) #c_call;
    wl_proxy_get_id:             (p: *void) -> u32 #c_call;
    wl_display_create_queue:     (d: *void) -> *void #c_call;
    wl_event_queue_destroy:      (q: *void) #c_call;
    wl_proxy_set_queue:          (p: *void, q: *void) #c_call;
    wl_display_dispatch_queue_pending: (d: *void, q: *void) -> s32 #c_call;
    wl_display_roundtrip_queue:  (d: *void, q: *void) -> s32 #c_call;
    wl_display_prepare_read_queue: (d: *void, q: *void) -> s32 #c_call;
}
wl: Wayland_Client;

wl_cursor_image :: struct { width, height, hotspot_x, hotspot_y, delay: u32; }
wl_cursor :: struct { image_count: u32; images: **wl_cursor_image; name: *u8; }

Wayland_Cursor :: struct {
    wl_cursor_theme_load:        (name: *u8, size: s32, shm: *void) -> *void #c_call;
    wl_cursor_theme_destroy:     (theme: *void) #c_call;
    wl_cursor_theme_get_cursor:  (theme: *void, name: *u8) -> *wl_cursor #c_call;
    wl_cursor_image_get_buffer:  (image: *wl_cursor_image) -> *void #c_call;
}
wl_cursor_lib: Wayland_Cursor;
wl_cursor_loaded: bool;

XKB_KEYMAP_FORMAT_TEXT_V1 :: 1;
XKB_STATE_MODS_EFFECTIVE :: 1 << 3;
XKB_COMPOSE_COMPOSING :: 1;
XKB_COMPOSE_COMPOSED  :: 2;
XKB_COMPOSE_CANCELLED :: 3;
XKB_COMPOSE_FEED_ACCEPTED :: 1;

PFN_xkb_compose_table_new_from_locale :: #type (ctx: *void, locale: *u8, flags: u32) -> *void #c_call;
PFN_xkb_compose_state_new :: #type (table: *void, flags: u32) -> *void #c_call;
PFN_xkb_compose_state_feed :: #type (state: *void, sym: u32) -> s32 #c_call;
PFN_xkb_compose_state_get_status :: #type (state: *void) -> s32 #c_call;
PFN_xkb_compose_state_get_utf8 :: #type (state: *void, buffer: *u8, size: u64) -> s32 #c_call;
PFN_xkb_compose_state_reset :: #type (state: *void) #c_call;

Xkbcommon :: struct {
    xkb_context_new:              (flags: u32) -> *void #c_call;
    xkb_context_unref:            (ctx: *void) #c_call;
    xkb_keymap_new_from_string:   (ctx: *void, text: *u8, format: u32, flags: u32) -> *void #c_call;
    xkb_keymap_unref:             (keymap: *void) #c_call;
    xkb_keymap_key_repeats:       (keymap: *void, key: u32) -> s32 #c_call;
    xkb_keymap_key_get_syms_by_level: (keymap: *void, key: u32, layout: u32, level: u32, syms: **u32) -> s32 #c_call;
    xkb_state_new:                (keymap: *void) -> *void #c_call;
    xkb_state_unref:              (state: *void) #c_call;
    xkb_state_update_mask:        (state: *void, depressed: u32, latched: u32, locked: u32, d_layout: u32, l_layout: u32, layout: u32) -> u32 #c_call;
    xkb_state_key_get_one_sym:    (state: *void, key: u32) -> u32 #c_call;
    xkb_state_key_get_utf8:       (state: *void, key: u32, buffer: *u8, size: u64) -> s32 #c_call;
    xkb_state_key_get_layout:     (state: *void, key: u32) -> u32 #c_call;
    xkb_state_mod_name_is_active: (state: *void, name: *u8, type: u32) -> s32 #c_call;
    xkb_keysym_to_utf8:           (sym: u32, buffer: *u8, size: u64) -> s32 #c_call;
    xkb_compose_table_new_from_locale: PFN_xkb_compose_table_new_from_locale; @optional
    xkb_compose_state_new: PFN_xkb_compose_state_new; @optional
    xkb_compose_state_feed: PFN_xkb_compose_state_feed; @optional
    xkb_compose_state_get_status: PFN_xkb_compose_state_get_status; @optional
    xkb_compose_state_get_utf8: PFN_xkb_compose_state_get_utf8; @optional
    xkb_compose_state_reset: PFN_xkb_compose_state_reset; @optional
}
xkb: Xkbcommon;

wayland_loaded: bool;

// Opens libwayland-client and libxkbcommon (libwayland-cursor if it's there).
wayland_load :: () -> bool, string {
    if wayland_loaded  return true, "";
    ok, problem := dl_load(*wl, "libwayland-client.so.0", "libwayland-client.so");
    if !ok  return false, problem;
    ok, problem = dl_load(*xkb, "libxkbcommon.so.0", "libxkbcommon.so");
    if !ok  return false, problem;
    wl_cursor_loaded = dl_load(*wl_cursor_lib, "libwayland-cursor.so.0", "libwayland-cursor.so");
    wayland_protocols_init();
    wayland_loaded = true;
    return true, "";
}

// A wl_array's elements.
wl_array_view :: (a: *wl_array, $T: Type) -> [] T {
    if !a || !a.data  return .[];
    result: [] T;
    result.data = a.data;
    result.count = cast(s64) a.size / size_of(T);
    return result;
}

wl_fixed_to_float :: (f: s32) -> float { return cast(float) f / 256.0; }
