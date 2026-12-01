// The PC side's look: Tokimeki at night on a computer. Where the patcher
// has the game's pink title screen, wooden frames and green panels, the PC
// side has a starry indigo sky over a pastel sunset and a neon grid floor,
// glowing glass "app windows" with a pink title bar, neon buttons, keycaps,
// an LED progress bar with a build log and a heartbeat line. Same font,
// same hearts and pastels, so it's still the same app.

Tech :: struct {
    night_top    :: #run rgb(0x151A45);
    night_bottom :: #run rgb(0x2E1B54);
    glass_top    :: #run rgb(0x1C2458, 0.94);
    glass_bottom :: #run rgb(0x241A4D, 0.96);
    cyan         :: #run rgb(0x7DE8FF);
    pink         :: #run rgb(0xFF7EB6);
    lilac        :: #run rgb(0xB89CFF);
    mint         :: #run rgb(0x8CF5C8);
    text         :: #run rgb(0xF3F5FF);
    text_soft    :: #run rgb(0xC3CBF2);
    text_dim     :: #run rgb(0x8F98CC);
    bar_text     :: #run rgb(0x2A1244);
}

// The window's insets around its content (logical pixels).
TECH_TOP    :: 62.0;   // the title bar and the space under it
TECH_SIDE   :: 26.0;
TECH_BOTTOM :: 24.0;

hash01 :: (n: s64) -> float {
    // A PCG-style integer hash (wrapping arithmetic on purpose).
    x := cast,trunc(u32) (n * 747796405 + 2891336453);
    x = cast,trunc(u32) ((cast(u64) ((x >> ((x >> 28) + 4)) ^ x)) * 277803737);
    x = (x >> 22) ^ x;
    return cast(float) (cast(float64) x / 4294967295.0);
}

// --- The sky ---

tech_horizon :: () -> float { return window_h * 0.64; }

// Drawn over the whole window and cut to the PC side by the caller's clip,
// so nothing moves with the divider.
draw_tech_backdrop :: (area: Rect) {
    S := ui_scale();
    t := ui.time;
    W := cast(float) window_w;
    H := cast(float) window_h;
    old_alpha := global_alpha;
    defer global_alpha = old_alpha;
    draw_rect(area, Tech.night_top, fill_bottom = Tech.night_bottom);
    global_alpha = app.intro_backdrop;
    horizon := tech_horizon();

    // Stars, twinkling.
    for i: 0..89 {
        x := hash01(i * 3 + 1) * W;
        y := hash01(i * 3 + 2) * horizon * 0.92;
        if x < area.x - 4 || x > area.x + area.w + 4  continue;
        twinkle := 0.5 + 0.5 * sin(t * (0.7 + hash01(i * 7) * 2.4) + i);
        r := (0.7 + hash01(i * 5) * 1.3) * S;
        if hash01(i * 11) > 0.85  draw_circle(x, y, r * 3.5, rgb(0xB8C8FF, 0.10 * twinkle));
        draw_circle(x, y, r, rgb(0xFFFFFF, 0.25 + 0.6 * twinkle));
    }

    // A pastel sun sinking into the horizon, cut by bands of sky.
    // (At the right edge, where no window covers it.)
    sun_r := min(W * 0.11, 115 * S);
    sx := W - sun_r * 0.55;
    sy := horizon - sun_r * 0.42;
    draw_shape(.ELLIPSE, .{sx - sun_r * 2, sy - sun_r * 1.6, sun_r * 4, sun_r * 3.2}, .{fill = rgb(0xFF7EB6, 0.16), softness = 90 * S});
    draw_shape(.ELLIPSE, .{sx - sun_r, sy - sun_r, sun_r * 2, sun_r * 2}, .{fill = rgb(0xFFE7A0), fill_bottom = rgb(0xFF6FA8)});
    for k: 0..5 {
        band_y := sy + sun_r * (0.05 + k * 0.17);
        band_h := (1.5 + k * 1.6) * S;
        sky := mix(Tech.night_top, Tech.night_bottom, band_y / H);
        draw_rect(.{sx - sun_r - 2, band_y, sun_r * 2 + 4, band_h}, sky);
    }

    // The floor: a neon grid running towards the viewer.
    draw_shape(.ROUND_RECT, .{0, horizon - 26 * S, W, 52 * S}, .{fill = rgb(0xFF7EB6, 0.30), softness = 26 * S});
    floor := Rect.{0, horizon, W, H - horizon};
    draw_shape(.GRID, floor, .{fill = rgb(0x3B1D63), fill_bottom = rgb(0x170F33), border_color = rgb(0xFF8CC4, 0.55),
                                p1 = 9, p2 = ifx reduced_motion then 0.0 else 0.35});
    draw_rect(.{0, horizon - 1 * S, W, 2 * S}, rgb(0xFFC2DE, 0.95));

    // Soft fades under the title bar and the footer keep their text readable.
    global_alpha = old_alpha;
    draw_rect(.{area.x, 0, area.w, CAPTION_HEIGHT * S * 1.5}, rgb(0x11153D, 0.85), fill_bottom = rgb(0x11153D, 0));
    draw_rect(.{area.x, H - 54 * S, area.w, 54 * S}, rgb(0x120E2C, 0), fill_bottom = rgb(0x120E2C, 0.9));
}

// Instead of petals: little hearts rising and four-pointed twinkles.
draw_tech_sparkles :: () {
    S := ui_scale();
    t := ui.time;
    W := cast(float) window_w;
    H := cast(float) window_h;
    for i: 0..11 {
        speed := 0.018 + hash01(i * 13) * 0.025;
        f := fraction(t * speed + hash01(i * 17));
        x := hash01(i * 19) * W + sin(t * 0.6 + i) * 14 * S;
        y := H * (1.05 - f * 1.1);
        a := smoothstep(0.0, 0.15, f) * (1 - smoothstep(0.75, 1.0, f));
        size := (7 + hash01(i * 23) * 9) * S;
        color := ifx i % 3 == 0 then Tech.cyan else Tech.pink;
        draw_shape(.HEART, .{x - size, y - size, size * 2, size * 2 * 0.92}, .{fill = with_alpha(color, 0.18 * a), softness = 6 * S});
        draw_shape(.HEART, .{x - size / 2, y - size / 2, size, size * 0.92}, .{fill = with_alpha(color, 0.55 * a)});
    }
    for i: 0..9 {
        x := hash01(i * 29 + 5) * W;
        y := hash01(i * 31 + 7) * tech_horizon();
        tw := max(0.0, sin(t * (0.9 + hash01(i * 37) * 1.5) + i * 2.0));
        draw_twinkle(x, y, (5 + hash01(i * 41) * 6) * S * tw, rgb(0xFFFFFF, 0.8 * tw));
    }
}

// A four-pointed sparkle.
draw_twinkle :: (x: float, y: float, r: float, color: Color) {
    if r < 0.5  return;
    S := ui_scale();
    w := max(1.0, r * 0.18);
    draw_shape(.ELLIPSE, .{x - r, y - w, 2 * r, 2 * w}, .{fill = color});
    draw_shape(.ELLIPSE, .{x - w, y - r, 2 * w, 2 * r}, .{fill = color});
    draw_circle(x, y, r * 0.5, with_alpha(color, color.a * 0.25));
}

// --- Windows ---

// A glowing glass window with a pink title bar. Returns its content rect
// (its height is the window's minus the insets).
draw_tech_window :: (card: Rect, title: string) -> Rect {
    S := ui_scale();
    draw_shape(.ROUND_RECT, inset(card, -7 * S), .{fill = rgb(0x7DE8FF, 0.14), radius = 20 * S, softness = 18 * S});
    draw_shadow(card, 14 * S, 24 * S, rgb(0x05061A, 0.55), 10 * S);
    draw_rect(card, Tech.glass_top, 14 * S, fill_bottom = Tech.glass_bottom, border = 1.5 * S, border_color = rgb(0x7DE8FF, 0.8));
    draw_rect(inset(card, 4 * S), TRANSPARENT, 11 * S, border = 1 * S, border_color = rgb(0xFF7EB6, 0.22));

    bar := Rect.{card.x + 5 * S, card.y + 5 * S, card.w - 10 * S, 34 * S};
    draw_shape(.SCANLINES, .{card.x + 4 * S, bar.y + bar.h, card.w - 8 * S, card.h - bar.h - 9 * S},
               .{fill = TRANSPARENT, border_color = rgb(0xFFFFFF, 0.035), radius = 10 * S, p1 = 3 * S, p2 = ifx reduced_motion then 0.0 else 8});
    draw_rect(bar, rgb(0xFFA3CC), 10 * S, fill_bottom = rgb(0xC683F2));
    draw_rect(.{bar.x + 6 * S, bar.y + 2 * S, bar.w - 12 * S, bar.h * 0.45}, rgb(0xFFFFFF, 0.32), 8 * S, fill_bottom = rgb(0xFFFFFF, 0));
    draw_heart_small(bar.x + 18 * S, bar.y + bar.h / 2, 6.5 * S, rgb(0xFFFFFF));
    style := Text_Style.{font = .HEAVY, size = 14.5 * S, color = Tech.bar_text};
    dots_w := 3 * 16 * S + 8 * S;
    draw_text(ellipsize_middle(title, bar.w - 40 * S - dots_w, style), bar.x + 32 * S, bar.y + (bar.h - text_line_height(style)) / 2, style);
    for k: 0..2 {
        cx := bar.x + bar.w - 16 * S - k * 16 * S;
        draw_circle(cx, bar.y + bar.h / 2, 5 * S, rgb(0xFFFFFF, 0.9 - k * 0.2), border = 1 * S, border_color = rgb(0x7A3FA8, 0.35));
    }

    // HUD corner brackets.
    len := 18 * S;
    th := 2 * S;
    o := 8 * S;
    for corner: 0..3 {
        right := corner & 1;
        bottom := corner >> 1;
        x := ifx right then card.x + card.w + o - len else card.x - o;
        y := ifx bottom then card.y + card.h + o - th else card.y - o;
        draw_rect(.{x, y, len, th}, with_alpha(Tech.cyan, 0.8), th / 2);
        vx := ifx right then card.x + card.w + o - th else card.x - o;
        vy := ifx bottom then card.y + card.h + o - len else card.y - o;
        draw_rect(.{vx, vy, th, len}, with_alpha(Tech.cyan, 0.8), th / 2);
    }
    return .{card.x + TECH_SIDE * S, card.y + TECH_TOP * S, card.w - 2 * TECH_SIDE * S, card.h - (TECH_TOP + TECH_BOTTOM) * S};
}

// The dialogue box as a chat window: a pink name tag, a ">" prompt and a
// blinking block cursor instead of the ▼.
draw_tech_dialogue :: (r: Rect, speaker_name: string, dialogue: string, start: float) {
    S := ui_scale();
    draw_shape(.ROUND_RECT, inset(r, -5 * S), .{fill = rgb(0x7DE8FF, 0.10), radius = 16 * S, softness = 14 * S});
    draw_shadow(r, 12 * S, 18 * S, rgb(0x05061A, 0.5), 8 * S);
    draw_rect(r, rgb(0x161D4C, 0.95), 12 * S, fill_bottom = rgb(0x1F1744, 0.96), border = 1.5 * S, border_color = rgb(0x7DE8FF, 0.6));
    draw_shape(.SCANLINES, inset(r, 3 * S), .{fill = TRANSPARENT, border_color = rgb(0xFFFFFF, 0.03), radius = 9 * S, p1 = 3 * S, p2 = 6});

    speaker, text_style := dialogue_styles();
    text_style.color = Tech.text;
    y := r.y + DIALOGUE_FRAME * S + 12 * S;
    tag_style := Text_Style.{font = .HEAVY, size = 13 * S, color = Tech.bar_text};
    tag := Rect.{r.x + DIALOGUE_FRAME * S + 8 * S, y - 2 * S, text_width(speaker_name, tag_style) + 20 * S, 24 * S};
    draw_rect(tag, rgb(0xFFA3CC), tag.h / 2, fill_bottom = rgb(0xC683F2));
    draw_label_centered(speaker_name, tag, tag_style);
    tx, text_w := dialogue_text_area(r.x, r.w);
    prompt := Text_Style.{font = .HEAVY, size = text_style.size, color = Tech.cyan};
    draw_text(">", tx - text_width("> ", prompt), y, prompt);

    chars_per_second :: 55.0;
    elapsed := max(0.0, ui.time - max(start, 0.3));
    reveal := ifx reduced_motion then -1 else cast(s64) (elapsed * chars_per_second);
    lines := wrap_text(dialogue, text_w - 14 * S, text_style);
    lh := text_line_height(text_style) * 1.12;
    shown := 0;
    total := 0;
    for lines  total += count_codepoints(it);
    cursor_x := tx;
    cursor_y := y;
    for line, i: lines {
        if i >= 3  break;
        n := count_codepoints(line);
        visible := ifx reveal < 0 then -1 else clamp(reveal - shown, 0, n);
        if visible != 0 || i == 0 {
            w := draw_text(line, tx, y + i * lh, text_style, visible);
            cursor_x = tx + w;
            cursor_y = y + i * lh;
        }
        shown += n;
    }
    done := reveal < 0 || reveal >= total;
    blink := ifx done && !reduced_motion then (ifx sin(ui.time * 6) > 0 then 1.0 else 0.0) else 1.0;
    if blink > 0  draw_rect(.{cursor_x + 4 * S, cursor_y + 3 * S, 9 * S, text_line_height(text_style) - 5 * S}, with_alpha(Tech.cyan, 0.85), 1.5 * S);
}

// The version, as a little LED panel.
draw_tech_version_tag :: (card: Rect) {
    S := ui_scale();
    parts := split(APP_VERSION, ".",, allocator = temp);
    big := Text_Style.{font = .HEAVY, size = 21 * S, color = Tech.cyan, outline = 0.18, outline_color = rgb(0x7DE8FF, 0.25)};
    label := Text_Style.{font = .HEAVY, size = 11 * S, color = Tech.pink, tracking = 1.6 * S};
    h := (26 + parts.count * 30 + 12) * S;
    r := Rect.{card.x + card.w + 20 * S, card.y + 18 * S, 56 * S, h};
    draw_shape(.ROUND_RECT, inset(r, -4 * S), .{fill = rgb(0x7DE8FF, 0.12), radius = 14 * S, softness = 10 * S});
    draw_rect(r, rgb(0x10153C, 0.95), 10 * S, border = 1.5 * S, border_color = rgb(0x7DE8FF, 0.7));
    draw_shape(.SCANLINES, inset(r, 2 * S), .{fill = TRANSPARENT, border_color = rgb(0xFFFFFF, 0.04), radius = 8 * S, p1 = 3 * S});
    draw_text_centered("VER", r.x + r.w / 2 + 0.8 * S, r.y + 8 * S, label);
    y := r.y + 26 * S;
    for parts {
        draw_text_centered(it, r.x + r.w / 2, y, big);
        y += 30 * S;
    }
}

// --- Pieces of the PC side's screens ---

// A keyboard key with its label, and what it does after it. Returns the width used.
draw_keycap :: (x: float, y: float, key: string, what: string) -> float {
    S := ui_scale();
    key_style := Text_Style.{font = .HEAVY, size = 12 * S, color = Tech.text};
    what_style := Text_Style.{font = .BOLD, size = 13 * S, color = Tech.text_soft};
    kw := max(28 * S, text_width(key, key_style) + 16 * S);
    cap := Rect.{x, y, kw, 26 * S};
    draw_rect(.{cap.x, cap.y + 2 * S, cap.w, cap.h}, rgb(0x070A24, 0.8), 6 * S);   // its side
    draw_rect(cap, rgb(0x2A3470), 6 * S, fill_bottom = rgb(0x1A2050), border = 1 * S, border_color = rgb(0x7DE8FF, 0.5));
    draw_label_centered(key, cap, key_style);
    ww := text_width(what, what_style);
    draw_text(what, x + kw + 7 * S, y + 3 * S, what_style);
    return kw + 7 * S + ww;
}

// A status mark: done (a mint check), running (a turning dashed ring) or to do (a dim dot).
Step_State :: enum u8 { TODO; RUNNING; DONE; }

draw_step_mark :: (cx: float, cy: float, state: Step_State) {
    S := ui_scale();
    if state == {
      case .DONE;
        draw_circle(cx, cy, 10 * S, Tech.mint);
        draw_shape(.CHECK, .{cx - 6 * S, cy - 6 * S, 12 * S, 12 * S}, .{fill = rgb(0x0E2A2A), p1 = 1.4 * S});
      case .RUNNING;
        draw_circle(cx, cy, 13 * S, rgb(0x7DE8FF, 0.15));
        draw_shape(.DASHED, .{cx - 10 * S, cy - 10 * S, 20 * S, 20 * S}, .{fill = TRANSPARENT, border = 2.2 * S, border_color = Tech.cyan,
                                                                          radius = 10 * S, p1 = 7 * S, p2 = ifx reduced_motion then 0.0 else 2.5});
        draw_circle(cx, cy, 3 * S, Tech.cyan);
      case .TODO;
        draw_circle(cx, cy, 9 * S, TRANSPARENT, border = 1.5 * S, border_color = rgb(0xC3CBF2, 0.35));
    }
}

// An LED bar: `segments` blocks, the lit ones shading from pink to cyan,
// the next one blinking. Returns the height used.
draw_led_bar :: (r: Rect, progress: float, segments: s64) -> float {
    S := ui_scale();
    n := max(segments, 8);
    gap := 3 * S;
    w := (r.w - gap * (n - 1)) / n;
    lit := progress * n;
    for k: 0..n - 1 {
        x := r.x + k * (w + gap);
        cell := Rect.{x, r.y, w, r.h};
        f := cast(float) k / max(n - 1, 1);
        color := mix(Tech.pink, Tech.cyan, f);
        if k < cast(s64) lit {
            draw_shape(.ROUND_RECT, inset(cell, -3 * S), .{fill = with_alpha(color, 0.22), radius = 5 * S, softness = 6 * S});
            draw_rect(cell, color, 3 * S, fill_bottom = mix(color, rgb(0xFFFFFF), 0.0));
            draw_rect(.{cell.x + 1 * S, cell.y + 1 * S, cell.w - 2 * S, cell.h * 0.4}, rgb(0xFFFFFF, 0.35), 2 * S);
        } else if k == cast(s64) lit && !reduced_motion {
            blink := 0.25 + 0.35 * (0.5 + 0.5 * sin(ui.time * 8));
            draw_rect(cell, with_alpha(color, blink), 3 * S);
        } else {
            draw_rect(cell, rgb(0xFFFFFF, 0.07), 3 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.06));
        }
    }
    return r.h;
}

// A heartbeat line across `r`, scrolling, with a heart riding each beat.
draw_heartbeat :: (r: Rect) {
    S := ui_scale();
    t := ifx reduced_motion then 0.0 else ui.time;
    beat :: (u: float) -> float {
        // One beat per unit: flat, a small bump, the spike, a dip, flat.
        x := fraction(u);
        if x < 0.30  return 0;
        if x < 0.38  return sin((x - 0.30) / 0.08 * PI) * 0.12;
        if x < 0.44  return 0;
        if x < 0.47  return -(x - 0.44) / 0.03 * 0.18;
        if x < 0.51  return -0.18 + (x - 0.47) / 0.04 * 1.18;
        if x < 0.55  return 1.0 - (x - 0.51) / 0.04 * 1.35;
        if x < 0.59  return -0.35 + (x - 0.55) / 0.04 * 0.35;
        if x < 0.70  return 0;
        if x < 0.82  return sin((x - 0.70) / 0.12 * PI) * 0.18;
        return 0;
    }
    beats := 2.6;   // across the width
    mid := r.y + r.h * 0.62;
    amp := r.h * 0.55;
    steps := 90;
    prev_x, prev_y: float;
    for k: 0..steps {
        f := cast(float) k / steps;
        x := r.x + f * r.w;
        y := mid - beat(f * beats - t * 1.1) * amp;
        if k > 0 {
            dx := x - prev_x;
            dy := y - prev_y;
            len := sqrt(dx * dx + dy * dy);
            fade := smoothstep(0.0, 0.12, f) * (1 - smoothstep(0.88, 1.0, f));
            seg := Rect.{(prev_x + x) / 2 - len / 2 - 0.5 * S, (prev_y + y) / 2 - 1.3 * S, len + 1 * S, 2.6 * S};
            draw_shape(.ROUND_RECT, seg, .{fill = with_alpha(Tech.pink, 0.9 * fade), radius = 1.3 * S, rotation = atan2(dy, dx)});
            glow := inset(seg, -3 * S);
            draw_shape(.ROUND_RECT, glow, .{fill = with_alpha(Tech.pink, 0.15 * fade), radius = 4 * S, softness = 4 * S, rotation = atan2(dy, dx)});
        }
        prev_x = x;
        prev_y = y;
    }
}

fraction :: (x: float) -> float { return x - floor(x); }
