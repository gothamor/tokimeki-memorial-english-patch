// Esc's window and the on-screen notifications, drawn over the game by the
// presenter (present_d3d11.jai or present_metal.jai, overlay_draw) at the
// window's own resolution, after the picture and the CRT display: they
// never touch the frame, screenshots or VRAM.
//
// Esc opens Game Properties over the game and pauses it
// (runtime_frame_hook waits between frames while it's open). The window
// itself is the launcher's (app/src/ui/desk/game_menu.jai: the ときめき OS
// look, its widgets and pages), which the launcher's play mode plugs in
// through `game_menu_hooks`; it gets the window's mouse and keyboard
// messages and the gamepads while it's open. tkn has no launcher inside:
// there Esc shows a small "Paused" card (Esc back, Q quits).
//
// game_notify shows a short notification at the top of the window ("TV
// Trinitron, S-Video"), for a setting changed by a function key, or
// anything else worth a word (F10's screenshot).
//
// Text: the launcher's font (M PLUS Rounded 1c, app/assets/fonts, SIL OFL),
// embedded, and rasterized at the exact pixel size into a glyph atlas (by
// GDI's GetGlyphOutline on Windows, CoreText on macOS, FreeType on Linux:
// ov_raster_glyph), so it's sharp at any window size. This file is the
// part every system shares: the state, the atlas, the layout of the
// notifications, the fast-forward badge and tkn's "Paused" card;
// overlay_d3d11.jai, overlay_metal.jai and overlay_vulkan.jai draw it and
// translate the window's input. Main (window) thread only.

// What the Esc window draws into, and the input it gets, per system.
#if OS == .WINDOWS {
    Overlay_Target :: struct { device: *ID3D11Device; ctx: *ID3D11DeviceContext; rtv: *ID3D11RenderTargetView; }
    Os_Event :: struct { hwnd: HWND; msg: u32; wparam: WPARAM; lparam: LPARAM; }
} else #if OS == .MACOS {
    Overlay_Target :: struct { device: *void; queue: *void; command_buffer: *void; texture: *void; }   // Metal
    Os_Event :: struct { event: *void; }   // an NSEvent of the game's view
} else #if OS == .LINUX {
    // Vulkan: the game's device and queue, the command buffer being
    // recorded, and the image the frame goes to (its view and format; the
    // image is in COLOR_ATTACHMENT_OPTIMAL). Handles as their 64-bit values.
    Overlay_Target :: struct {
        device: *void; queue: *void; command_buffer: *void;
        image: u64; view: u64; format: u32;
    }
    // One event of the game's window, the same for X11 and Wayland
    // (Wayland has no event object to pass on): game_window_linux.jai
    // fills it. Keys are Windows virtual-key codes (linux_keys.jai); the
    // place is in window pixels from the top left.
    Os_Event_Kind :: enum u8 { KEY_DOWN; KEY_UP; TEXT; MOUSE_MOVE; MOUSE_DOWN; MOUSE_UP; WHEEL; FOCUS_OUT; LEAVE; }
    Os_Event :: struct {
        kind: Os_Event_Kind;
        vk: u32;
        repeat: bool;
        shift, ctrl, alt: bool;
        text: [8] u8;            // TEXT: one character, UTF-8
        text_count: s32;
        x, y: s32;
        button: u8;              // MOUSE_DOWN/UP: 1 left, 2 middle, 3 right
        wheel: float;            // WHEEL: notches, up positive
    }
}

// The Esc window, when the program has one (the launcher's play mode).
Game_Menu_Hooks :: struct {
    draw:    (target: *Overlay_Target, width: s32, height: s32);
    message: (event: *Os_Event) -> bool;   // the mouse and keys while it's open
    cursor:  () -> *void;              // the mouse cursor it wants (Windows: an HCURSOR; macOS: it sets it, null)
    opened:  ();
    closing: ();                       // about to close (Esc, Resume, Quit): write what's pending
    pad:     (buttons: u16, pressed: u16);
}
game_menu_hooks: Game_Menu_Hooks;

// Show a notification: what changed, and its new value. Replaces the one
// showing.
game_notify :: (title: string, value: string) {
    o := *overlay;
    free(o.toast_title);
    free(o.toast_value);
    o.toast_title = copy_string(title);
    o.toast_value = copy_string(value);
    o.toast_start = seconds_since_init();
}

overlay_menu_open :: () -> bool { return overlay.open; }

overlay_open_menu :: () {
    o := *overlay;
    if o.open  return;
    o.open = true;
    o.pad_last = 0xFFFF;   // a button already held doesn't count
    input_release_all();
    game_window.mouse_buttons = 0;
    runtime.screen.menu_open = true;
    if game_menu_hooks.opened  game_menu_hooks.opened();
}

overlay_close_menu :: () {
    o := *overlay;
    if !o.open  return;
    if game_menu_hooks.closing  game_menu_hooks.closing();
    o.open = false;
    input_release_all();   // the key that closed it doesn't reach the game
    runtime.screen.menu_open = false;
}

// Quits as closing the window does (memory cards written).
overlay_quit_game :: () {
    if game_menu_hooks.closing && overlay.open  game_menu_hooks.closing();
    runtime.screen.quit = true;
}

// tkn's "Paused" card takes a key (a Windows virtual-key code): Q quits,
// Esc, Enter, Space, Backspace, C or X go back to the game.
overlay_card_key :: (vk: u32) {
    if vk == 0x51 /* Q */  overlay_quit_game();
    else if vk == 0x1B || vk == 0x0D || vk == 0x20 || vk == 0x08 || vk == 0x43 || vk == 0x58  overlay_close_menu();
}

// The mouse cursor while the window is open (null: the arrow).
overlay_cursor :: () -> *void {
    if overlay.open && game_menu_hooks.cursor  return game_menu_hooks.cursor();
    return null;
}

// The gamepads, while the game is paused (runtime_play polls them then).
overlay_pad :: (buttons: u16) {
    o := *overlay;
    if !o.open  return;
    pressed := buttons & ~o.pad_last;
    o.pad_last = buttons;
    if game_menu_hooks.pad { game_menu_hooks.pad(buttons, pressed); return; }
    if pressed & (PAD_CROSS | PAD_START | PAD_CIRCLE)  overlay_close_menu();
}

// What to draw over the game now, into overlay.verts (window pixels);
// false when there's nothing (the Esc window draws itself through its hook).
overlay_build :: (width: s32, height: s32) -> bool {
    o := *overlay;
    if !o.ready || width <= 0 || height <= 0  return false;
    now := seconds_since_init();
    toast := !o.open && o.toast_title.count && now - o.toast_start < OV_TOAST_TIME;
    fast := ifx o.open then 0 else runtime.screen.fast;
    array_reset_keeping_memory(*o.verts);
    if !o.open && !toast && !fast  return false;
    o.scale = clamp(cast(float) height / 720.0, 0.75, 3.0);
    if o.open  ov_build_paused(cast(float) width, cast(float) height);
    if toast   ov_build_toast(cast(float) width, now - o.toast_start);
    if fast    ov_build_fast(cast(float) width, fast);
    return o.verts.count > 0;
}

// The fonts' files (Ov_Font's order), embedded.
OV_FONT_FILES :: #run,host -> [3] string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    result: [3] string;
    for string.["Regular", "Bold", "ExtraBold"] {
        path := tprint("%/../../../app/assets/fonts/MPLUSRounded1c-%.subset.ttf", #filepath, it);
        data, ok := read_entire_file(path);
        assert(ok, "Missing %", path);
        result[it_index] = data;
    }
    return result;
};

OV_ATLAS :: 1024;
OV_TOAST_TIME :: 2.2;   // seconds a notification stays

Ov_Font :: enum u8 { REGULAR; BOLD; EXTRABOLD; }

Ov_Vertex :: struct {
    pos:   [2] float32;
    uv:    [2] float32;
    color: [4] float32;
    shape: [4] float32;
    kind:  float32;
}

Ov_Glyph :: struct {
    x, y, w, h: s32;        // in the atlas
    left, top:  s32;        // from the pen position on the baseline (top is up)
    advance:    s32;
}

// A glyph as the system rasterized it (ov_raster_glyph): coverage 0..255,
// `w` bytes a row, in temporary storage.
Ov_Raster :: struct {
    w, h:       s32;
    left, top:  s32;
    advance:    s32;
    pixels:     [] u8;
}

Ov_Rect :: struct { x, y, w, h: float; }

Overlay :: struct {
    ready:      bool;
    atlas:      [] u8;           // the atlas's pixels (coverage), uploaded when dirty
    atlas_dirty: bool;
    shelf_x, shelf_y, shelf_h: s32;
    glyphs:     Table(u64, Ov_Glyph);    // (font, size, code point)
    verts:      [..] Ov_Vertex;
    scale:      float;

    open:       bool;
    pad_last:   u16;

    toast_title, toast_value: string;
    toast_start: float64;
}
overlay: Overlay;

#scope_file

// The palette: the launcher's (app/src/ui/theme.jai).
ov_rgb :: (hex: u32, a: float = 1) -> [4] float32 {
    return .[cast(float32) ((hex >> 16) & 0xFF) / 255, cast(float32) ((hex >> 8) & 0xFF) / 255, cast(float32) (hex & 0xFF) / 255, a];
}
NAVY   :: 0x1F2B4D;
CREAM  :: 0xFFF8E6;
PETAL  :: 0xFFB3C9;

#scope_export

// --- Text -------------------------------------------------------------------

ov_atlas_reset :: () {
    o := *overlay;
    if !o.atlas.count  o.atlas = NewArray(OV_ATLAS * OV_ATLAS, u8);
    memset(o.atlas.data, 0, o.atlas.count);
    // A white texel at (0, 0) isn't needed: rectangles don't sample.
    o.shelf_x, o.shelf_y, o.shelf_h = 1, 1, 0;
    table_reset(*o.glyphs);
    o.atlas_dirty = true;
}

#scope_file

ov_glyph :: (font: Ov_Font, size: s32, cp: u32) -> Ov_Glyph {
    o := *overlay;
    key := ((cast(u64) font) << 56) | ((cast(u64) size) << 32) | cast(u64) cp;
    found, g := table_find(*o.glyphs, key);
    if found  return g;
    r := ov_raster_glyph(font, size, cp);
    g.advance = r.advance;
    if r.w > 0 && r.h > 0 {
        w, h := r.w, r.h;
        if o.shelf_x + w + 1 > OV_ATLAS { o.shelf_x = 1; o.shelf_y += o.shelf_h + 1; o.shelf_h = 0; }
        if o.shelf_y + h + 1 > OV_ATLAS {
            ov_atlas_reset();   // full: start again (this frame's earlier glyphs are drawn again next frame)
        }
        g.x, g.y, g.w, g.h = o.shelf_x, o.shelf_y, w, h;
        g.left, g.top = r.left, r.top;
        for row: 0..h - 1  memcpy(o.atlas.data + (g.y + row) * OV_ATLAS + g.x, r.pixels.data + row * w, w);
        o.shelf_x += w + 1;
        o.shelf_h = max(o.shelf_h, h);
        o.atlas_dirty = true;
    }
    table_set(*o.glyphs, key, g);
    return g;
}

ov_decode :: (s: *string) -> u32 {
    b0 := cast(u32) s.*[0];
    n := 1;
    cp := b0;
    if b0 >= 0xF0 && s.count >= 4      { cp = ((b0 & 0x07) << 18) | ((cast(u32) s.*[1] & 0x3F) << 12) | ((cast(u32) s.*[2] & 0x3F) << 6) | (cast(u32) s.*[3] & 0x3F); n = 4; }
    else if b0 >= 0xE0 && s.count >= 3 { cp = ((b0 & 0x0F) << 12) | ((cast(u32) s.*[1] & 0x3F) << 6) | (cast(u32) s.*[2] & 0x3F); n = 3; }
    else if b0 >= 0xC0 && s.count >= 2 { cp = ((b0 & 0x1F) << 6) | (cast(u32) s.*[1] & 0x3F); n = 2; }
    advance(s, n);
    return cp;
}

ov_px :: (logical: float) -> s32 { return cast(s32) (logical * overlay.scale + 0.5); }

ov_text_width :: (font: Ov_Font, size: float, text: string) -> float {
    px := ov_px(size);
    w: s32;
    t := text;
    while t.count  w += ov_glyph(font, px, ov_decode(*t)).advance;
    return cast(float) w;
}

// Text from x on the baseline y (window pixels); returns its width.
ov_text :: (font: Ov_Font, size: float, x: float, y: float, text: string, color: [4] float32) -> float {
    px := ov_px(size);
    pen := cast(s32) (x + 0.5);
    base := cast(s32) (y + 0.5);
    t := text;
    while t.count {
        g := ov_glyph(font, px, ov_decode(*t));
        if g.w {
            x0 := cast(float) (pen + g.left); y0 := cast(float) (base - g.top);
            u0 := cast(float) g.x / OV_ATLAS; v0 := cast(float) g.y / OV_ATLAS;
            u1 := cast(float) (g.x + g.w) / OV_ATLAS; v1 := cast(float) (g.y + g.h) / OV_ATLAS;
            ov_quad(x0, y0, x0 + g.w, y0 + g.h, u0, v0, u1, v1, color, .[0, 0, 0, 0], 1);
        }
        pen += g.advance;
    }
    return cast(float) pen - x;
}

// --- Shapes -------------------------------------------------------------------

ov_vertex :: (x: float, y: float, u: float, v: float, color: [4] float32, shape: [4] float32, kind: float) {
    vtx := array_add(*overlay.verts);
    vtx.pos = .[x, y]; vtx.uv = .[u, v]; vtx.color = color; vtx.shape = shape; vtx.kind = kind;
}

ov_quad :: (x0: float, y0: float, x1: float, y1: float, u0: float, v0: float, u1: float, v1: float, color: [4] float32, shape: [4] float32, kind: float) {
    ov_vertex(x0, y0, u0, v0, color, shape, kind);
    ov_vertex(x1, y0, u1, v0, color, shape, kind);
    ov_vertex(x0, y1, u0, v1, color, shape, kind);
    ov_vertex(x1, y0, u1, v0, color, shape, kind);
    ov_vertex(x1, y1, u1, v1, color, shape, kind);
    ov_vertex(x0, y1, u0, v1, color, shape, kind);
}

// A rounded rectangle (window pixels); soft > 1 blurs its edge (a shadow).
ov_rect :: (r: Ov_Rect, color: [4] float32, radius: float = 0, soft: float = 1) {
    m := soft;
    hw := r.w / 2; hh := r.h / 2;
    shape := float32.[hw, hh, min(radius, min(hw, hh)), soft];
    ov_quad(r.x - m, r.y - m, r.x + r.w + m, r.y + r.h + m, -hw - m, -hh - m, hw + m, hh + m, color, shape, 0);
}

// --- tkn's "Paused" card --------------------------------------------------

ov_build_paused :: (width: float, height: float) {
    s := overlay.scale;
    ov_rect(.{0, 0, width, height}, ov_rgb(0x000000, 0.55));   // the game, dimmed
    w := 360 * s; h := 150 * s;
    x := (width - w) / 2; y := (height - h) / 2;
    ov_rect(.{x, y + 8 * s, w, h}, ov_rgb(0x000000, 0.4), 18 * s, 24 * s);
    ov_rect(.{x, y, w, h}, ov_rgb(NAVY, 0.96), 18 * s);
    title := "Paused";
    ov_text(.EXTRABOLD, 28, x + (w - ov_text_width(.EXTRABOLD, 28, title)) / 2, y + 58 * s, title, ov_rgb(CREAM));
    keys := "Esc  Back to the game      Q  Quit";
    ov_text(.REGULAR, 15, x + (w - ov_text_width(.REGULAR, 15, keys)) / 2, y + 108 * s, keys, ov_rgb(CREAM, 0.7));
}

// Fast-forward's badge, at the top right while it runs: "▶▶ 3×".
ov_build_fast :: (width: float, speed: s32) {
    s := overlay.scale;
    text := ifx speed > 0 then tprint("▶▶ %×", speed) else "▶▶ Max";
    tw := ov_text_width(.BOLD, 16, text);
    pad := 14 * s;
    w := tw + pad * 2;
    h := 34 * s;
    x := width - w - 16 * s;
    y := 16 * s;
    ov_rect(.{x, y + 3 * s, w, h}, ov_rgb(0x000000, 0.3), h / 2, 10 * s);
    ov_rect(.{x, y, w, h}, ov_rgb(NAVY, 0.85), h / 2);
    ov_text(.BOLD, 16, x + pad, y + h / 2 + 6 * s, text, ov_rgb(CREAM));
}

// The notification: a pill at the top, faded in and out.
ov_build_toast :: (width: float, age: float64) {
    o := *overlay;
    s := o.scale;
    fade := cast(float) min(age / 0.15, (OV_TOAST_TIME - age) / 0.35, 1.0);
    fade = clamp(fade, 0, 1);
    title_w := ov_text_width(.REGULAR, 16, o.toast_title);
    value_w := ov_text_width(.BOLD, 18, o.toast_value);
    gap := 14 * s;
    pad := 22 * s;
    dot := 16 * s;   // room for the dot before the title
    w := pad * 2 + dot + title_w + gap + value_w;
    h := 44 * s;
    x := (width - w) / 2;
    y := 20 * s - (1 - fade) * 8 * s;
    ov_rect(.{x, y + 4 * s, w, h}, ov_rgb(0x000000, 0.35 * fade), h / 2, 14 * s);
    ov_rect(.{x, y, w, h}, ov_rgb(NAVY, 0.92 * fade), h / 2);
    ov_rect(.{x + pad, y + h / 2 - 4 * s, 8 * s, 8 * s}, ov_rgb(PETAL, fade), 4 * s);   // a petal-pink dot
    baseline := y + h / 2 + 6 * s;
    ov_text(.REGULAR, 16, x + pad + dot, baseline, o.toast_title, ov_rgb(CREAM, 0.70 * fade));
    ov_text(.BOLD, 18, x + pad + dot + title_w + gap, baseline, o.toast_value, ov_rgb(CREAM, fade));
}
