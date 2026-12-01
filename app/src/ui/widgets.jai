// Immediate-mode widgets with retained animation state (keyed by id).

Widget_Anim :: struct {
    hover: Spring;
    press: Spring;
    focus: Spring;
}

// PRIMARY/SECONDARY/SMALL: the patcher's gold and cream; NEON/NEON_SMALL:
// the PC side's (tech.jai); CHROME: the title bar's.
Button_Kind :: enum u8 { PRIMARY; SECONDARY; SMALL; CHROME; CHROME_CLOSE; NEON; NEON_SMALL; }

chrome_light: float;   // 0..1: the title bar sits over the PC side's dark sky (light icons)

ui: struct {
    anims:        Table(u64, Widget_Anim);
    dt:           float;
    time:         float;
    scale:        float;     // DPI scale
    hot_id:       u64;       // under the mouse
    active_id:    u64;       // pressed, waiting for release
    focus_id:     u64;
    focus_visible: bool;     // keyboard navigation in use: show the focus ring
    focus_order:  [..] u64;  // focusable ids this frame, in order
    last_focus_order: [..] u64;
    activate_id:  u64;       // activated with Enter/Space this frame
    blocked:      bool;      // a modal state: ignore the mouse
    hand_target:  Rect;      // where the pointing hand goes
    hand_target_set: bool;
    any_hot:      bool;
};

hash_id :: (s: string, salt: u64 = 0) -> u64 {
    h: u64 = 0xcbf29ce484222325 ^ salt;
    for i: 0..s.count - 1 { h ^= s[i]; h *= 0x100000001b3; }
    return h;
}

anim_for :: (id: u64) -> *Widget_Anim {
    a := table_find_pointer(*ui.anims, id);
    if a  return a;
    table_set(*ui.anims, id, .{});
    return table_find_pointer(*ui.anims, id);
}

// Start of frame: keyboard focus navigation from last frame's widgets.
ui_begin_frame :: (dt: float) {
    ui.dt = dt;
    ui.time += dt;
    ui.scale = ui_scale();
    ui.any_hot = false;
    ui.hot_id = 0;
    ui.hand_target_set = false;
    ui.activate_id = 0;
    array_reset_keeping_memory(*ui.last_focus_order);
    for ui.focus_order  array_add(*ui.last_focus_order, it);
    array_reset_keeping_memory(*ui.focus_order);

    order := ui.last_focus_order;
    for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if key == .TAB || key == .RIGHT || key == .LEFT || key == .DOWN || key == .UP {
            if !order.count  continue;
            current := -1;
            for order  if it == ui.focus_id  current = it_index;
            backwards := key == .LEFT || key == .UP || (key == .TAB && input.shift);
            if current < 0  current = ifx backwards then 0 else order.count - 1;
            next := ifx backwards then (current - 1 + order.count) % order.count else (current + 1) % order.count;
            ui.focus_id = order[next];
            ui.focus_visible = true;
        } else if key == .ENTER || key == .SPACE {
            if array_find(order, ui.focus_id)  ui.activate_id = ui.focus_id;
        }
    }
    if input.mouse_pressed  ui.focus_visible = false;
}

ui_end_frame :: () {
    if !input.mouse_down  ui.active_id = 0;
    chrome_cursor_hand = ui.any_hot;
}

// Shared hover/press/click logic. Returns clicked, and updates the springs.
interact :: (id: u64, r: Rect, focusable := true) -> clicked: bool, anim: *Widget_Anim {
    a := anim_for(id);
    if focusable  array_add(*ui.focus_order, id);
    hovered := !ui.blocked && input.mouse_inside && contains(r, input.mouse_x, input.mouse_y);
    if hovered { ui.hot_id = id; ui.any_hot = true; }
    clicked := false;
    if hovered && input.mouse_pressed { ui.active_id = id; if focusable  ui.focus_id = id; }
    if input.mouse_released && ui.active_id == id && hovered  clicked = true;
    if ui.activate_id == id  clicked = true;

    a.hover.target = ifx hovered then 1.0 else 0.0;
    a.press.target = ifx (ui.active_id == id && input.mouse_down && hovered) || clicked then 1.0 else 0.0;
    focused := ui.focus_id == id && ui.focus_visible;
    a.focus.target = ifx focused then 1.0 else 0.0;
    spring_update(*a.hover, ui.dt, 300, 22);
    spring_update(*a.press, ui.dt, 600, 30);
    spring_update(*a.focus, ui.dt, 300, 24);
    if focused { ui.hand_target = r; ui.hand_target_set = true; }
    return clicked, a;
}

widget_animating :: () -> bool {
    for ui.anims {
        if !spring_settled(it.hover) || !spring_settled(it.press) || !spring_settled(it.focus)  return true;
    }
    return false;
}

// Scales a rect around its center.
scale_rect :: (r: Rect, s: float) -> Rect {
    cx, cy := rect_center(r);
    return .{cx - r.w * s / 2, cy - r.h * s / 2, r.w * s, r.h * s};
}

button :: (label: string, r: Rect, kind := Button_Kind.SECONDARY, id_salt: string = "", enabled := true) -> bool {
    S := ui.scale;
    id := hash_id(label, hash_id(id_salt));
    if !enabled {
        // Muted, not clickable.
        radius := r.h / 2;
        draw_rect(r, rgb(0xFFFFFF, 0.10), radius, border = 1.5 * S, border_color = rgb(0xFFF8E6, 0.25));
        size := ifx kind == .PRIMARY || kind == .NEON then 17.0 else 15.0;
        draw_label_centered(label, r, .{font = .HEAVY, size = size * S, color = rgb(0xFFF8E6, 0.45)});
        return false;
    }
    clicked, a := interact(id, r, focusable = kind != .CHROME && kind != .CHROME_CLOSE);
    h := a.hover.value;
    p := a.press.value;
    f := a.focus.value;

    if kind == {
      case .PRIMARY;
        rr := scale_rect(r, 1 + 0.035 * h - 0.05 * p);
        rr.y -= 2 * S * h;
        radius := rr.h / 2;
        draw_shadow(rr, radius, (10 + 6 * h) * S, rgb(0x6A2E00, 0.30 + 0.1 * h), (5 - 2 * p) * S);
        if h > 0.01  draw_shape(.ROUND_RECT, inset(rr, -6 * S), .{fill = rgb(0xFFE070, 0.45 * h), radius = radius + 6 * S, softness = 8 * S});
        draw_rect(rr, Theme.gold_top, radius, fill_bottom = Theme.gold_bottom, border = 2 * S, border_color = Theme.gold_edge);
        shine := Rect.{rr.x + 6 * S, rr.y + 3 * S, rr.w - 12 * S, rr.h * 0.42};
        draw_rect(shine, rgb(0xFFFFFF, 0.42), shine.h / 2, fill_bottom = rgb(0xFFFFFF, 0.05));
        style := Text_Style.{font = .HEAVY, size = 17 * S * (1 + 0.035 * h - 0.05 * p), color = Theme.gold_text};
        draw_label_centered(label, rr, style);
      case .SECONDARY; #through;
      case .SMALL;
        rr := scale_rect(r, 1 + 0.03 * h - 0.04 * p);
        radius := rr.h / 2;
        draw_rect(rr, rgb(0xFFFFFF, 0.08 + 0.10 * h), radius, border = 1.5 * S, border_color = rgb(0xFFF8E6, 0.55 + 0.35 * h));
        size := ifx kind == .SMALL then 13.0 else 15.0;
        style := Text_Style.{font = .BOLD, size = size * S, color = Theme.cream};
        draw_label_centered(label, rr, style);
      case .NEON;
        // A hot pink to violet pill with a neon glow.
        rr := scale_rect(r, 1 + 0.035 * h - 0.05 * p);
        rr.y -= 2 * S * h;
        radius := rr.h / 2;
        draw_shape(.ROUND_RECT, inset(rr, -7 * S), .{fill = rgb(0xFF7EB6, 0.28 + 0.30 * h), radius = radius + 7 * S, softness = 14 * S});
        draw_rect(rr, rgb(0xFF8CC4), radius, fill_bottom = rgb(0xA762EC), border = 1.5 * S, border_color = rgb(0xFFD6EC, 0.9));
        shine := Rect.{rr.x + 8 * S, rr.y + 3 * S, rr.w - 16 * S, rr.h * 0.42};
        draw_rect(shine, rgb(0xFFFFFF, 0.30), shine.h / 2, fill_bottom = rgb(0xFFFFFF, 0));
        style := Text_Style.{font = .HEAVY, size = 17 * S * (1 + 0.035 * h - 0.05 * p), color = rgb(0xFFFFFF), tracking = 0.6 * S};
        draw_label_centered(label, rr, style);
      case .NEON_SMALL;
        rr := scale_rect(r, 1 + 0.03 * h - 0.04 * p);
        radius := rr.h / 2;
        if h > 0.01  draw_shape(.ROUND_RECT, inset(rr, -4 * S), .{fill = rgb(0x7DE8FF, 0.18 * h), radius = radius + 4 * S, softness = 8 * S});
        draw_rect(rr, rgb(0x7DE8FF, 0.07 + 0.12 * h), radius, border = 1.5 * S, border_color = rgb(0x7DE8FF, 0.55 + 0.4 * h));
        style := Text_Style.{font = .BOLD, size = 13 * S, color = mix(rgb(0xD4F6FF), rgb(0xFFFFFF), h)};
        draw_label_centered(label, rr, style);
      case .CHROME; #through;
      case .CHROME_CLOSE;
        bg := ifx kind == .CHROME_CLOSE then rgb(0xE8344A, h) else mix(rgb(0x7A3B12, 0.10 * h), rgb(0xFFFFFF, 0.14 * h), chrome_light);
        draw_rect(r, bg, 8 * S);
        base_icon := mix(Theme.brown_text, rgb(0xE6ECFF), chrome_light);
        icon := ifx kind == .CHROME_CLOSE then mix(base_icon, Theme.cream, h) else base_icon;
        cx, cy := rect_center(r);
        if label == "close" {
            draw_shape(.CROSS, .{cx - 7 * S, cy - 7 * S, 14 * S, 14 * S}, .{fill = icon, p1 = 0.9 * S});
        } else if label == "minimize" {
            draw_rect(.{cx - 6 * S, cy - 0.75 * S, 12 * S, 1.5 * S}, icon, 0.75 * S);
        } else {
            draw_rect(.{cx - 5.5 * S, cy - 5.5 * S, 11 * S, 11 * S}, TRANSPARENT, 2 * S, border = 1.4 * S, border_color = icon);
        }
    }
    if f > 0.01 && kind != .CHROME && kind != .CHROME_CLOSE {
        ring := inset(r, -5 * S);
        ring_color := ifx kind == .NEON || kind == .NEON_SMALL then rgb(0x7DE8FF, f) else rgb(0xFFE36E, f);
        draw_shape(.DASHED, ring, .{fill = TRANSPARENT, border = 2 * S, border_color = ring_color, radius = ring.h / 2, p1 = 10 * S, p2 = 1.5});
    }
    return clicked;
}

draw_label_centered :: (label: string, r: Rect, style: Text_Style) {
    w := text_width(label, style);
    lh := text_line_height(style);
    // Center the cap height rather than the full line box: looks centered.
    y := r.y + (r.h - lh) / 2 + style.size * 0.03;
    draw_text(label, r.x + (r.w - w) / 2, y, style);
}

// The game's pointing-hand cursor, redrawn from simple shapes: a white
// glove with a light blue cuff and a dark outline, pointing right.
draw_pointing_hand :: (x: float, y: float, size: float, alpha := 1.0) {
    k := size / 34.0;
    Part :: struct { x0, y0, x1, y1, r: float; cuff: bool; }
    parts :: Part.[
        .{0, -9, 8, 9, 2, true},          // cuff
        .{6, -9, 22, 10, 6, false},       // palm
        .{14, -9.5, 34, -2.5, 3.5, false},// index finger
        .{15, -2.5, 25, 2.5, 2.5, false}, // curled fingers
        .{15, 2.0, 24, 6.5, 2.3, false},
        .{14, 5.8, 22, 10, 2.1, false},
    ];
    old_alpha := global_alpha;
    global_alpha *= alpha;
    outline := 1.6 * k;
    draw_shadow(.{x + 2 * k, y - 8 * k, 30 * k, 20 * k}, 6 * k, 3 * k, rgb(0x123A1C, 0.35), 3 * k);
    for parts {
        r := Rect.{x + it.x0 * k - outline, y + it.y0 * k - outline, (it.x1 - it.x0) * k + 2 * outline, (it.y1 - it.y0) * k + 2 * outline};
        draw_rect(r, Theme.navy, it.r * k + outline);
    }
    for parts {
        r := Rect.{x + it.x0 * k, y + it.y0 * k, (it.x1 - it.x0) * k, (it.y1 - it.y0) * k};
        fill := ifx it.cuff then Theme.glove_blue else rgb(0xFFFFFF);
        bottom := ifx it.cuff then rgb(0x5FA6E8) else rgb(0xDCE6F5);
        draw_rect(r, fill, it.r * k, fill_bottom = bottom);
    }
    global_alpha = old_alpha;
}
