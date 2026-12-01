// Heart Sweeper: Minesweeper, in pink. Somewhere in the field are broken
// hearts; open every other square to win. A number says how many broken
// hearts touch a square. Right click marks one with a love letter (a flag).
// The face resets it: smiling, surprised while the mouse is down, crying
// on a broken heart, in love when it's cleared. Beginner, Intermediate
// and Expert in the Game menu; the best times are kept in desktop.ini.

MINES_MAX :: 30 * 16;

Mines_State :: struct {
    cols, rows, count: s64;
    cell:     [MINES_MAX] u8;   // bit 0: a broken heart, 1: open, 2: marked
    started:  bool;             // the first click places the hearts (never under it)
    over:     bool;
    won:      bool;
    boom:     s64 = -1;         // the one that was opened
    start_at: float;
    end_at:   float;
}

MINES_LEVELS :: struct { cols, rows, count: s64; name: string; }.[
    .{9, 9, 10, "Beginner"}, .{16, 16, 40, "Intermediate"}, .{30, 16, 99, "Expert"},
];

mines_new :: (m: *Mines_State, level := -1) {
    lv := level;
    if lv < 0 {
        lv = 0;
        for MINES_LEVELS  if it.cols == m.cols && it.rows == m.rows  lv = it_index;
    }
    L := MINES_LEVELS[lv];
    m.* = .{cols = L.cols, rows = L.rows, count = L.count};
}

mines_level :: (m: *Mines_State) -> s64 {
    for MINES_LEVELS  if it.cols == m.cols && it.rows == m.rows  return it_index;
    return 0;
}

// The window's size for a level (logical pixels).
mines_frame :: (m: *Mines_State) -> float, float {
    return m.cols * 22.0 + 2 * DESK_FRAME + 30, m.rows * 22.0 + 2 * DESK_FRAME + DESK_TITLE + DESK_MENUBAR + 2 + 78;
}

mines_neighbours :: (m: *Mines_State, i: s64) -> s64 {
    x, y := i % m.cols, i / m.cols;
    n: s64;
    for dy: -1..1  for dx: -1..1 {
        nx, ny := x + dx, y + dy;
        if (dx || dy) && nx >= 0 && ny >= 0 && nx < m.cols && ny < m.rows && (m.cell[ny * m.cols + nx] & 1)  n += 1;
    }
    return n;
}

mines_place :: (m: *Mines_State, safe: s64) {
    total := m.cols * m.rows;
    placed: s64;
    seed := cast(u32) (current_time_monotonic().low & 0xFFFF_FFFF) | 1;
    while placed < m.count {
        seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
        i := cast(s64) (seed % cast(u32) total);
        sx, sy := safe % m.cols, safe / m.cols;
        ix, iy := i % m.cols, i / m.cols;
        if (m.cell[i] & 1) || (abs(ix - sx) <= 1 && abs(iy - sy) <= 1)  continue;
        m.cell[i] |= 1;
        placed += 1;
    }
    m.started = true;
    m.start_at = ui.time;
}

mines_open :: (m: *Mines_State, i: s64) {
    if m.over || (m.cell[i] & 6)  return;
    if !m.started  mines_place(m, i);
    if m.cell[i] & 1 {
        m.over = true;
        m.boom = i;
        m.end_at = ui.time;
        play_system_sound(.ERROR);
        return;
    }
    // Opens it, and around it while there's nothing near.
    stack: [..] s64;
    stack.allocator = temp;
    array_add(*stack, i);
    while stack.count {
        j := pop(*stack);
        if m.cell[j] & 6  continue;
        m.cell[j] |= 2;
        if mines_neighbours(m, j)  continue;
        x, y := j % m.cols, j / m.cols;
        for dy: -1..1  for dx: -1..1 {
            nx, ny := x + dx, y + dy;
            if nx >= 0 && ny >= 0 && nx < m.cols && ny < m.rows  array_add(*stack, ny * m.cols + nx);
        }
    }
    closed: s64;
    for k: 0..m.cols * m.rows - 1  if !(m.cell[k] & 2)  closed += 1;
    if closed == m.count {
        m.over = true;
        m.won = true;
        m.end_at = ui.time;
        for k: 0..m.cols * m.rows - 1  if m.cell[k] & 1  m.cell[k] |= 4;
        play_system_sound(.START);
        secs := cast(s64) (m.end_at - m.start_at);
        lv := mines_level(m);
        if !files.display.mines_best[lv] || secs < files.display.mines_best[lv] {
            files.display.mines_best[lv] = cast(s32) max(secs, 1);
            files_changed();
            desk_message(.INFO, "Heart Sweeper", tprint("You found them all in % second%!\nThat's the best time on %.", secs, ifx secs == 1 then "" else "s", MINES_LEVELS[lv].name));
        }
    }
}

// Both buttons, or a click on an open number: opens around it when its
// hearts are all marked.
mines_chord :: (m: *Mines_State, i: s64) {
    if !(m.cell[i] & 2)  return;
    x, y := i % m.cols, i / m.cols;
    marked: s64;
    for dy: -1..1  for dx: -1..1 {
        nx, ny := x + dx, y + dy;
        if nx >= 0 && ny >= 0 && nx < m.cols && ny < m.rows && (m.cell[ny * m.cols + nx] & 4)  marked += 1;
    }
    if marked != mines_neighbours(m, i)  return;
    for dy: -1..1  for dx: -1..1 {
        nx, ny := x + dx, y + dy;
        if nx >= 0 && ny >= 0 && nx < m.cols && ny < m.rows  mines_open(m, ny * m.cols + nx);
    }
}

draw_mines :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    m := *w.mines;
    if !m.cols  mines_new(m, 0);
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("mines%", w.id));
    // The top: hearts left, the face, the time.
    top := Rect.{body.x + 8 * S, body.y + 8 * S, body.w - 16 * S, 44 * S};
    draw_bevel(top, sunken = true);
    marked: s64;
    for k: 0..m.cols * m.rows - 1  if m.cell[k] & 4  marked += 1;
    led :: (r: Rect, n: s64) {
        S := ui_scale();
        draw_rect(r, rgb(0x2A0A14));
        style := Text_Style.{font = .HEAVY, size = 18 * S, color = rgb(0xFF5A8A)};
        text := tprint("%", formatInt(clamp(n, -99, 999), minimum_digits = 3));
        draw_text(text, r.x + r.w - text_width(text, style) - 4 * S, r.y + (r.h - text_line_height(style)) / 2, style);
    }
    led(.{top.x + 8 * S, top.y + 7 * S, 52 * S, 30 * S}, m.count - marked);
    secs := ifx !m.started then 0.0 else ifx m.over then m.end_at - m.start_at else ui.time - m.start_at;
    led(.{top.x + top.w - 60 * S, top.y + 7 * S, 52 * S, 30 * S}, cast(s64) secs);
    face := Rect.{top.x + top.w / 2 - 16 * S, top.y + 6 * S, 32 * S, 32 * S};
    clicked, fa := interact(hash_id("face", salt), face, focusable = false);
    draw_bevel(face, sunken = fa.press.value > 0.5);
    grid := Rect.{body.x + (body.w - m.cols * 22 * S) / 2, top.y + top.h + 10 * S, m.cols * 22 * S, m.rows * 22 * S};
    pressing := input.mouse_down && desk.owner == w.id && contains(grid, input.mouse_x, input.mouse_y) && !m.over;
    mood := ifx m.won then 3 else ifx m.over then 2 else ifx pressing then 1 else 0;
    draw_heart_face(face.x + face.w / 2, face.y + face.h / 2, 11 * S, mood);
    if clicked  mines_new(m);

    if active && desk.focus == w.id && !menu_is_open() && !desk.modal  for k: 0..input.key_count - 1  if input.keys[k] == .F2  mines_new(m);

    // The field.
    draw_bevel(inset(grid, -3 * S), sunken = true);
    cs := 22 * S;
    m_x, m_y := input.mouse_x, input.mouse_y;
    over := !ui.blocked && desk.owner == w.id && contains(grid, m_x, m_y) && !menu_is_open();
    hot: s64 = -1;
    if over  hot = cast(s64) ((m_y - grid.y) / cs) * m.cols + cast(s64) ((m_x - grid.x) / cs);
    if over && hot >= 0 && hot < m.cols * m.rows && !m.over {
        if input.mouse_released && !input.right_pressed {
            if m.cell[hot] & 2  mines_chord(m, hot);
            else mines_open(m, hot);
        }
        if input.right_pressed && !(m.cell[hot] & 2)  m.cell[hot] ^= 4;
    }
    NUMBER_COLORS :: u32.[0, 0x1A66A8, 0x2E9A5E, 0xC9343E, 0x5B2A86, 0x8A1E26, 0x1E7A7A, 0x1C2A3A, 0x6B7B8C];
    for i: 0..m.cols * m.rows - 1 {
        r := Rect.{grid.x + (i % m.cols) * cs, grid.y + (i / m.cols) * cs, cs, cs};
        c := m.cell[i];
        if c & 2 {
            draw_rect(r, rgb(0xFBEFF4), border = max(1.0, floor(S)) * 0.5, border_color = rgb(0xD9B8C6));
            n := mines_neighbours(m, cast(s64) i);
            if n  draw_text_centered(tprint("%", n), r.x + cs / 2, r.y + (cs - 17 * S) / 2, Text_Style.{font = .HEAVY, size = 13 * S, color = rgb(NUMBER_COLORS[n])});
        } else if m.over && (c & 1) && !(c & 4) {
            draw_rect(r, ifx i == m.boom then rgb(0xFF5A6A) else rgb(0xFBEFF4), border = 0.5 * S, border_color = rgb(0xD9B8C6));
            draw_broken_heart(r.x + cs / 2, r.y + cs / 2, cs * 0.32);
        } else {
            down := pressing && i == hot && !(c & 4);
            if down  draw_rect(r, rgb(0xFBEFF4), border = 0.5 * S, border_color = rgb(0xD9B8C6));
            else draw_bevel(r, face = rgb(0xF2C4D8));
            if c & 4 {
                // A love letter (crossed when wrongly marked, at the end).
                env := Rect.{r.x + cs * 0.2, r.y + cs * 0.28, cs * 0.6, cs * 0.44};
                draw_rect(env, rgb(0xFFFFFF), 1 * S, border = 1 * S, border_color = rgb(0xC9343E));
                draw_heart_small(r.x + cs / 2, r.y + cs * 0.5, 2.6 * S, rgb(0xE8445E));
                if m.over && !(c & 1)  draw_shape(.CROSS, inset(r, 4 * S), .{fill = rgb(0x1C2A3A), p1 = 1.2 * S});
            }
        }
    }
}

draw_broken_heart :: (cx: float, cy: float, r: float) {
    S := ui_scale();
    draw_shape(.HEART, .{cx - r, cy - r * 0.9, 2 * r, 2 * r * 0.92}, .{fill = rgb(0xC9343E)});
    // The crack.
    draw_shape(.ROUND_RECT, .{cx - 0.8 * S, cy - r * 0.8, 1.6 * S, r * 0.9}, .{fill = rgb(0xFBEFF4), rotation = 0.35});
    draw_shape(.ROUND_RECT, .{cx - 0.8 * S, cy - r * 0.1, 1.6 * S, r * 0.8}, .{fill = rgb(0xFBEFF4), rotation = -0.35});
}

// The face on the button: 0 smiling, 1 surprised, 2 crying, 3 in love.
draw_heart_face :: (cx: float, cy: float, r: float, mood: s64) {
    S := ui_scale();
    draw_circle(cx, cy, r, rgb(0xFFE07A), border = 1 * S, border_color = rgb(0x8A6A1A));
    ink := rgb(0x3A2A10);
    if mood == 3 {
        draw_shape(.HEART, .{cx - r * 0.62, cy - r * 0.42, r * 0.5, r * 0.45}, .{fill = rgb(0xE8445E)});
        draw_shape(.HEART, .{cx + r * 0.12, cy - r * 0.42, r * 0.5, r * 0.45}, .{fill = rgb(0xE8445E)});
    } else if mood == 2 {
        draw_shape(.CROSS, .{cx - r * 0.58, cy - r * 0.4, r * 0.36, r * 0.36}, .{fill = ink, p1 = 1 * S});
        draw_shape(.CROSS, .{cx + r * 0.22, cy - r * 0.4, r * 0.36, r * 0.36}, .{fill = ink, p1 = 1 * S});
        draw_circle(cx + r * 0.5, cy + r * 0.05, r * 0.12, rgb(0x6EC6FF));
    } else {
        draw_circle(cx - r * 0.38, cy - r * 0.22, r * 0.12, ink);
        draw_circle(cx + r * 0.38, cy - r * 0.22, r * 0.12, ink);
    }
    if mood == 1  draw_circle(cx, cy + r * 0.4, r * 0.18, ink);
    else if mood == 2  draw_shape(.TRIANGLE, .{cx - r * 0.35, cy + r * 0.3, r * 0.7, r * 0.25}, .{fill = ink, rotation = PI});
    else {
        // A smile: the bottom of a ring.
        push_clip(.{cx - r, cy + r * 0.15, 2 * r, r});
        draw_circle(cx, cy + r * 0.02, r * 0.5, TRANSPARENT, border = 1.4 * S, border_color = ink);
    }
    // Blush.
    draw_circle(cx - r * 0.62, cy + r * 0.18, r * 0.14, rgb(0xFF7EB6, 0.6));
    draw_circle(cx + r * 0.62, cy + r * 0.18, r * 0.14, rgb(0xFF7EB6, 0.6));
}
