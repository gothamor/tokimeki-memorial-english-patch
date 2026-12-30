// Backend-independent 2D drawing: every call appends one or more
// `Instance`s to the frame's list. Coordinates are physical pixels;
// the UI multiplies its logical sizes by `ui_scale` before calling these.

Color :: struct {
    r, g, b, a: float32;
}

rgb :: (hex: u32, alpha := 1.0) -> Color {
    return .{((hex >> 16) & 0xFF) / 255.0, ((hex >> 8) & 0xFF) / 255.0, (hex & 0xFF) / 255.0, alpha};
}

with_alpha :: (c: Color, a: float) -> Color { return .{c.r, c.g, c.b, c.a * a}; }

mix :: (a: Color, b: Color, t: float) -> Color {
    return .{a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t};
}

TRANSPARENT :: Color.{0, 0, 0, 0};

Rect :: struct {
    x, y, w, h: float;
}

rect_center :: (r: Rect) -> float, float { return r.x + r.w / 2, r.y + r.h / 2; }
inset :: (r: Rect, d: float) -> Rect { return .{r.x + d, r.y + d, r.w - 2 * d, r.h - 2 * d}; }
contains :: (r: Rect, x: float, y: float) -> bool { return x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h; }

// Must match `Instance` in shaders.hlsl.
Instance :: struct {
    quad:   [4] float32;
    shape:  [4] float32;
    params: [4] float32;   // radius, border, softness, kind (0 shape, 1 glyph, 2/3 picture)
    c0:     Color;
    c1:     Color;
    c2:     Color;
    uv:     [4] float32;
    extra:  [4] float32;   // rotation, variant (a picture: its id), p1, p2
    clip:   [4] float32;   // x0 y0 x1 y1: nothing is drawn outside (clip_rect when drawn)
}
#assert size_of(Instance) == 144;

Shape :: enum u8 {
    ROUND_RECT :: 0;
    ELLIPSE    :: 1;
    HEART      :: 2;
    PETAL      :: 3;
    TRIANGLE   :: 4;   // pointing down
    CHECK      :: 5;
    CROSS      :: 6;
    STRIPES    :: 7;   // rounded rect with moving diagonal stripes
    CHECKER    :: 8;
    DASHED     :: 9;   // rounded rect with a marching dashed border
    DISC       :: 10;  // a compact disc (p1 = spin, p2 = tilt); see shade_disc
    SCANLINES  :: 11;  // rounded rect with 1-pixel lines of border_color every p1 pixels (p2: drift)
    GRID       :: 12;  // a floor grid in perspective, horizon at the top (p1: cells, p2: speed)
    LINK       :: 13;  // a gel tube between two points (draw_link)
}

draw_list: [..] Instance;
global_alpha: float = 1;   // multiplies every color (screen fades)

// Everything drawn is cut to this rect (physical pixels), e.g. a pane of
// the launcher's split screen while its divider moves.
NO_CLIP :: Rect.{-100000, -100000, 200000, 200000};
clip_rect := NO_CLIP;

clip_of :: (r: Rect) -> [4] float32 { return .[r.x, r.y, r.x + r.w, r.y + r.h]; }

// Sets the clip for the rest of the scope (intersected with the current one).
push_clip :: (r: Rect, caller := #scope_caller) #expand {
    old := clip_rect;
    x0 := max(r.x, old.x);
    y0 := max(r.y, old.y);
    x1 := min(r.x + r.w, old.x + old.w);
    y1 := min(r.y + r.h, old.y + old.h);
    clip_rect = .{x0, y0, max(x1 - x0, 0), max(y1 - y0, 0)};
    defer,scope(caller) clip_rect = old;
}

Shape_Style :: struct {
    fill:         Color;
    fill_bottom:  Color = .{-1, 0, 0, 0};   // r < 0: same as fill
    border:       float;
    border_color: Color;
    radius:       float;
    softness:     float;      // > 0.5: blurred edge of this many pixels (shadows, glows)
    rotation:     float;
    p1, p2:       float;      // shape-specific (stroke width, stripe size, speed...)
}

draw_shape :: (shape: Shape, r: Rect, style: Shape_Style) {
    cx, cy := rect_center(r);
    margin := style.softness + 2;
    inst: Instance;
    inst.quad  = .[r.x - margin, r.y - margin, r.x + r.w + margin, r.y + r.h + margin];
    inst.shape = .[cx, cy, r.w / 2, r.h / 2];
    inst.params = .[style.radius, style.border, style.softness, 0];
    inst.c0 = with_alpha(style.fill, global_alpha);
    inst.c1 = with_alpha(ifx style.fill_bottom.r < 0 then style.fill else style.fill_bottom, global_alpha);
    inst.c2 = with_alpha(style.border_color, global_alpha);
    inst.extra = .[style.rotation, cast(float) shape, style.p1, style.p2];
    inst.clip = clip_of(clip_rect);
    array_add(*draw_list, inst);
}

draw_rect :: (r: Rect, fill: Color, radius: float = 0, fill_bottom := Color.{-1, 0, 0, 0}, border: float = 0, border_color := TRANSPARENT) {
    draw_shape(.ROUND_RECT, r, .{fill = fill, fill_bottom = fill_bottom, radius = radius, border = border, border_color = border_color});
}

// A soft drop shadow under a rounded rect.
draw_shadow :: (r: Rect, radius: float, blur: float, color: Color, offset_y: float = 0) {
    s := r;
    s.y += offset_y;
    draw_shape(.ROUND_RECT, s, .{fill = color, radius = radius, softness = blur});
}

draw_circle :: (cx: float, cy: float, radius: float, fill: Color, border: float = 0, border_color := TRANSPARENT) {
    draw_shape(.ROUND_RECT, .{cx - radius, cy - radius, 2 * radius, 2 * radius},
               .{fill = fill, radius = radius, border = border, border_color = border_color});
}

// A gel link from (ax, ay) to (bx, by), like water: from each end a half
// curves in from `r_end` to `r_neck`. `reach` 0.5: the halves meet in the
// middle (an hourglass); less: each reaches that part of the way, its tip
// rounded (shaders.hlsl, shade_link). `middle`/`sides` shade
// it, `edge` outlines it; with softness it's a shadow in `middle`.
draw_link :: (ax: float, ay: float, bx: float, by: float, r_end: float, r_neck: float, reach: float,
              middle: Color, sides: Color, edge: Color, border: float = 1, softness: float = 0) {
    cx, cy := (ax + bx) / 2, (ay + by) / 2;
    margin := max(r_end, r_neck) + softness + 2;
    inst: Instance;
    inst.quad  = .[min(ax, bx) - margin, min(ay, by) - margin, max(ax, bx) + margin, max(ay, by) + margin];
    inst.shape = .[cx, cy, (bx - ax) / 2, (by - ay) / 2];   // signed: a is -h, b is h
    inst.params = .[r_end, border, softness, 0];
    inst.c0 = with_alpha(middle, global_alpha);
    inst.c1 = with_alpha(sides, global_alpha);
    inst.c2 = with_alpha(edge, global_alpha);
    inst.extra = .[0, cast(float) Shape.LINK, r_neck, clamp(reach, 0, 0.5)];
    inst.clip = clip_of(clip_rect);
    array_add(*draw_list, inst);
}

// A picture made with renderer_create_image, stretched over `r`. `uv` picks
// the part of it (0..1), `tint` multiplies it; `smooth` false draws its
// pixels as squares (game art), true filters them (photos, thumbnails).
IMAGE_KIND :: 2.0;   // params[3]: 2 smooth, 3 nearest (shaders.hlsl)

draw_image :: (r: Rect, image: s32, uv := float32.[0, 0, 1, 1], tint := Color.{1, 1, 1, 1}, smooth := false) {
    if image <= 0 || r.w <= 0 || r.h <= 0  return;
    cx, cy := rect_center(r);
    inst: Instance;
    inst.quad  = .[r.x, r.y, r.x + r.w, r.y + r.h];
    inst.shape = .[cx, cy, r.w / 2, r.h / 2];
    inst.params = .[0, 0, 0, ifx smooth then IMAGE_KIND else IMAGE_KIND + 1];
    inst.c0 = with_alpha(tint, global_alpha);
    inst.uv = uv;
    inst.extra = .[0, cast(float32) image, 0, 0];
    inst.clip = clip_of(clip_rect);
    array_add(*draw_list, inst);
}
