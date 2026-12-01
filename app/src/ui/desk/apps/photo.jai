// --- The photo of the Legendary Tree ---

// The picture, 4:3, fitted into the viewer.
photo_rect :: (body: Rect) -> Rect {
    S := ui_scale();
    a := inset(body, 16 * S);
    w := a.w;
    h := w * 0.75;
    if h > a.h { h = a.h; w = h / 0.75; }
    return .{a.x + (a.w - w) / 2, a.y + (a.h - h) / 2, w, h};
}

draw_photo :: (body: Rect) {
    S := ui_scale();
    push_clip(body);
    draw_rect(body, rgb(0x4C5864), fill_bottom = rgb(0x36404A));
    img := photo_rect(body);
    draw_shadow(img, 0, 12 * S, rgb(0x000000, 0.5), 4 * S);
    draw_legendary_tree(img);
}

// The Legendary Tree on its hill behind Kirameki High, on a spring
// afternoon: drawn from shapes, `r` being the picture.
draw_legendary_tree :: (r: Rect) {
    push_clip(r);
    u := r.w / 640;
    X :: (f: float) -> float #expand { return `r.x + f * `r.w; }
    Y :: (f: float) -> float #expand { return `r.y + f * `r.h; }
    t := ifx reduced_motion then 0.0 else ui.time;

    // Sky and sun.
    draw_rect(r, rgb(0x7DB6EA), fill_bottom = rgb(0xFFD8C2));
    sx, sy := X(0.82), Y(0.30);
    draw_shape(.ELLIPSE, .{sx - 170 * u, sy - 140 * u, 340 * u, 280 * u}, .{fill = rgb(0xFFF1C9, 0.55), softness = 90 * u});
    draw_circle(sx, sy, 30 * u, rgb(0xFFF8E0));
    // Clouds.
    Cloud :: struct { x, y, s: float; };
    for Cloud.[.{0.16, 0.16, 1.0}, .{0.56, 0.10, 0.8}, .{0.95, 0.46, 0.7}, .{0.70, 0.22, 0.5}] {
        cx, cy, s := X(it.x), Y(it.y), it.s * u;
        draw_shape(.ELLIPSE, .{cx - 60 * s, cy - 14 * s, 120 * s, 30 * s}, .{fill = rgb(0xFFFFFF, 0.8), softness = 6 * s});
        draw_shape(.ELLIPSE, .{cx - 34 * s, cy - 32 * s, 60 * s, 44 * s}, .{fill = rgb(0xFFFFFF, 0.85), softness = 6 * s});
        draw_shape(.ELLIPSE, .{cx + 2 * s, cy - 24 * s, 46 * s, 34 * s}, .{fill = rgb(0xFFFFFF, 0.8), softness = 6 * s});
    }

    // Far hills, and the school on the horizon with its clock tower.
    draw_shape(.ELLIPSE, .{X(-0.25), Y(0.60), r.w * 1.0, r.h * 0.6}, .{fill = rgb(0xA9CDB9)});
    draw_shape(.ELLIPSE, .{X(0.40), Y(0.58), r.w * 0.9, r.h * 0.6}, .{fill = rgb(0x9CC3AD)});
    school := Rect.{X(0.66), Y(0.585), r.w * 0.26, r.h * 0.075};
    draw_rect(school, rgb(0xF4F0E8), 0, fill_bottom = rgb(0xD9D1C4));
    draw_rect(.{school.x - 2 * u, school.y - 3 * u, school.w + 4 * u, 4 * u}, rgb(0xB8A898));
    tower := Rect.{X(0.775), Y(0.515), r.w * 0.035, r.h * 0.075};
    draw_rect(tower, rgb(0xF4F0E8), 0, fill_bottom = rgb(0xE2DACE));
    draw_shape(.TRIANGLE, .{tower.x - 2 * u, tower.y - 11 * u, tower.w + 4 * u, 12 * u}, .{fill = rgb(0xB8A898), rotation = PI});
    draw_circle(tower.x + tower.w / 2, tower.y + 9 * u, 5 * u, rgb(0xFFFFFF), border = 1 * u, border_color = rgb(0x8C7B6A));
    for row: 0..1  for k: 0..8 {
        draw_rect(.{school.x + 7 * u + k * school.w / 9.3, school.y + 7 * u + row * 13 * u, 8 * u, 6 * u}, rgb(0x9DB8D0));
    }

    // The hill.
    draw_shape(.ELLIPSE, .{X(-0.30), Y(0.66), r.w * 1.6, r.h * 0.95}, .{fill = rgb(0x95D27C), fill_bottom = rgb(0x4E9A45)});
    draw_shape(.ELLIPSE, .{X(0.25), Y(0.70), r.w * 0.36, r.h * 0.05}, .{fill = rgb(0x2E6B33, 0.35), softness = 6 * u});

    // The tree: trunk, roots, branches, then the crown in three shades.
    tx := X(0.40);
    trunk := Rect.{tx - 15 * u, Y(0.40), 30 * u, Y(0.73) - Y(0.40)};
    draw_rect(trunk, rgb(0x8A6040), 6 * u, fill_bottom = rgb(0x5C3D26));
    for side: 0..1 {
        sgn := ifx side then 1.0 else -1.0;
        draw_shape(.ROUND_RECT, .{tx + sgn * 16 * u - 12 * u, Y(0.70), 24 * u, 9 * u}, .{fill = rgb(0x5C3D26), radius = 4 * u, rotation = sgn * 0.5});
        draw_shape(.ROUND_RECT, .{tx + sgn * 40 * u - 40 * u, Y(0.40) - 30 * u, 80 * u, 11 * u}, .{fill = rgb(0x6E4B30), radius = 5 * u, rotation = -sgn * 0.75});
    }
    Blob :: struct { x, y, rx, ry: float; };
    CROWN :: Blob.[
        .{0.40, 0.31, 0.20, 0.16}, .{0.27, 0.35, 0.13, 0.11}, .{0.53, 0.34, 0.13, 0.11}, .{0.32, 0.22, 0.12, 0.10},
        .{0.48, 0.21, 0.12, 0.10}, .{0.40, 0.14, 0.11, 0.09}, .{0.21, 0.41, 0.08, 0.07}, .{0.59, 0.41, 0.08, 0.07},
        .{0.40, 0.41, 0.16, 0.07},
    ];
    for CROWN  draw_shape(.ELLIPSE, .{X(it.x - it.rx) + 6 * u, Y(it.y - it.ry) + 9 * u, 2 * it.rx * r.w, 2 * it.ry * r.h}, .{fill = rgb(0x3B7A3C)});
    for CROWN  draw_shape(.ELLIPSE, .{X(it.x - it.rx), Y(it.y - it.ry), 2 * it.rx * r.w, 2 * it.ry * r.h}, .{fill = rgb(0x5EAB50), fill_bottom = rgb(0x4A9443)});
    // Sunlit leaves towards the top left, soft-edged.
    for CROWN {
        k := 0.62;
        draw_shape(.ELLIPSE, .{X(it.x - it.rx * k) - 12 * u, Y(it.y - it.ry * k) - 14 * u, 2 * it.rx * k * r.w, 2 * it.ry * k * r.h}, .{fill = rgb(0x86CC6A, 0.75), softness = 10 * u});
    }
    for CROWN {
        k := 0.3;
        draw_shape(.ELLIPSE, .{X(it.x - it.rx * k) - 20 * u, Y(it.y - it.ry * k) - 22 * u, 2 * it.rx * k * r.w, 2 * it.ry * k * r.h}, .{fill = rgb(0xC4EBA6, 0.45), softness = 9 * u});
    }

    // Petals drifting down past it.
    for i: 0..9 {
        f := fraction(t * (0.035 + hash01(i * 7 + 3) * 0.03) + hash01(i * 11 + 5));
        px := X(0.20 + hash01(i * 13 + 1) * 0.55 + f * 0.25) + sin(t * 1.3 + i) * 8 * u;
        py := Y(0.18 + f * 0.75);
        size := (7 + hash01(i * 17) * 4) * u;
        tumble := abs(cos(t * (1.5 + hash01(i) * 2) + i));
        draw_shape(.PETAL, .{px - size / 2, py - size * 0.65, size, size * 1.3},
                   .{fill = rgb(0xFFF0F5), fill_bottom = rgb(0xF6A2BF), rotation = t * 0.8 + i, p2 = tumble});
    }

    // A camera's date stamp, and the lens's dark corners.
    stamp := Text_Style.{font = .HEAVY, size = 17 * u, color = rgb(0xFF9A3C), tracking = 1.5 * u};
    label := "'95  4  6";
    draw_text(label, r.x + r.w - 16 * u - text_width(label, stamp), r.y + r.h - 16 * u - text_line_height(stamp), stamp);
    draw_shape(.ROUND_RECT, inset(r, -30 * u), .{fill = TRANSPARENT, border = 90 * u, border_color = rgb(0x000000, 0.2), radius = 60 * u, softness = 70 * u});
}
