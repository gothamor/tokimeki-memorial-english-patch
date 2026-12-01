// The desktop's other windows (desk.jai has the window manager): the love
// letter, a picture viewer with the photo of the Legendary Tree (drawn, not
// an image file), and a notepad you can write in, kept in memo.txt beside
// settings.ini.

desk_app_title :: (w: Win) -> string {
    if w == {
      case .LETTER;  return "love-letter - Letter";
      case .PHOTO;   return "tree.jpg - Picture Viewer";
      case .NOTEPAD; return "memo.txt - Notepad";
    }
    return "";
}

// Where a window opened from the desktop goes: a size of its own, cascaded
// around the middle of the desktop and moved by its offset; or the whole
// desktop when maximized.
desk_app_rect :: (w: Win) -> Rect {
    S := ui_scale();
    a := desk_area();
    d := dwin(w);
    if d.maximized  return a;
    size_w, size_h, dx, dy: float;
    if w == {
      case .LETTER;  size_w = 440; size_h = 440; dx = -60; dy = -8;
      case .PHOTO;   size_w = 540; size_h = 450; dx = 10;  dy = 0;
      case .NOTEPAD; size_w = 480; size_h = 380; dx = 70;  dy = 16;
    }
    ww := min(size_w * S, a.w - 20 * S);
    hh := min(size_h * S, a.h - 10 * S);
    base := Rect.{a.x + (a.w - ww) / 2 + dx * S, a.y + (a.h - hh) / 2 + dy * S, ww, hh};
    return desk_place(base, *d.offset);
}

draw_app_window :: (w: Win, r: Rect, active: bool) {
    S := ui_scale();
    d := dwin(w);
    status, right: string;
    if w == {
      case .LETTER;
        status = "Found in your shoe locker";
        right = "1 page";
      case .PHOTO;
        img := photo_rect(desk_body(r));
        status = "640 × 480 pixels  ·  JPEG";
        right = tprint("Zoom %1%2", cast(s64) (img.w / S / 640 * 100 + 0.5), "%");
      case .NOTEPAD;
        status = tprint("Ln %, Col %", notepad.line + 1, notepad.column + 1);
        right = ifx notepad.dirty || notepad.task then "Saving..." else ifx notepad.path.count then "Saved" else "Not saved";
    }
    _, pressed := draw_desk_window(r, desk_app_title(w), status, right, active, desk_app_title(w),
                                   ifx d.maximized then null else *d.offset, *d.maximized);
    d.rect = r;
    body := desk_body(r);
    if w == {
      case .LETTER;  draw_letter(body);
      case .PHOTO;   draw_photo(body);
      case .NOTEPAD; draw_notepad(body, active);
    }
    if pressed == {
      case .CLOSE;    desk_close_window(w);
      case .MAXIMIZE; d.maximized = !d.maximized;
      case .MINIMIZE; desk_minimize(w);
    }
}

// --- The love letter ---

LETTER_TEXT :: string.[
    "To you,",
    "",
    "There's something I've wanted to tell you for a long time. Every time I see you, the words just won't come out.",
    "So I'll tell you in the one place that matters.",
    "After the graduation ceremony, I'll be waiting for you under the Legendary Tree.",
];
LETTER_SIGNATURE :: "Someone who's always watching you ♥";

draw_letter :: (body: Rect) {
    S := ui_scale();
    push_clip(body);
    draw_rect(body, rgb(0xEAD9E0), fill_bottom = rgb(0xDCC5CF));   // the desk under the paper
    paper := inset(body, 14 * S);
    draw_shadow(paper, 2 * S, 8 * S, rgb(0x6A2E46, 0.25), 3 * S);
    draw_rect(paper, rgb(0xFFF8FA), 2 * S, fill_bottom = rgb(0xFFEBF2), border = 1 * S, border_color = rgb(0xF2B5C8));
    draw_rect(inset(paper, 7 * S), TRANSPARENT, 1 * S, border = 1 * S, border_color = rgb(0xF7C6D6, 0.8));

    // Petals in the top-left corner, and the heart seal at the top right.
    for k: 0..4 {
        a := -0.6 + k * 0.55;
        px := paper.x + 20 * S + cos(a) * 11 * S;
        py := paper.y + 20 * S + sin(a) * 11 * S;
        size := (9 + (k % 2) * 3) * S;
        draw_shape(.PETAL, .{px - size / 2, py - size * 0.65, size, size * 1.3}, .{fill = rgb(0xFFE4EE), fill_bottom = rgb(0xF59AB8), rotation = a + PI / 2});
    }
    sx := paper.x + paper.w - 32 * S;
    sy := paper.y + 30 * S;
    draw_circle(sx, sy + 1.5 * S, 14 * S, rgb(0x8A1A3A, 0.3));
    draw_circle(sx, sy, 14 * S, rgb(0xE8445E), border = 1.5 * S, border_color = rgb(0xB82E48));
    draw_circle(sx, sy, 10.5 * S, TRANSPARENT, border = 1 * S, border_color = rgb(0xFFB3C1, 0.7));
    draw_heart_small(sx, sy + 0.5 * S, 6 * S, rgb(0xFFF0F4));

    // The ruled lines, and the letter written on them.
    pen := Text_Style.{font = .BOLD, size = 15 * S, color = rgb(0x5B3A86)};
    lh := 25 * S;
    tx := paper.x + 30 * S;
    tw := paper.w - 64 * S;
    y0 := paper.y + 44 * S;
    rule := y0 + text_line_height(pen) + 2 * S;
    while rule < paper.y + paper.h - 12 * S {
        draw_rect(.{paper.x + 18 * S, rule, paper.w - 36 * S, 1 * S}, rgb(0xF5B8CB, 0.55));
        rule += lh;
    }
    n := 0;
    for para: LETTER_TEXT {
        if !para.count { n += 1; continue; }
        for wrap_text(para, tw, pen) { draw_text(it, tx, y0 + n * lh, pen); n += 1; }
    }
    n += 1;
    sig := pen;
    sig.font = .HEAVY;
    draw_text(LETTER_SIGNATURE, paper.x + paper.w - 30 * S - text_width(LETTER_SIGNATURE, sig), y0 + n * lh, sig);
}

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

// --- The notepad ---

NOTEPAD_MAX :: 64 * 1024;
NOTEPAD_DEFAULT :: "Things to do this year:\n- Study hard (Shiori is top of the class!)\n- Join a club\n- Exercise, and look after my appearance\n- Find out when Shiori's birthday is\n\n";

notepad: struct {
    text:       [..] u8;       // UTF-8, "\n" line ends
    caret:      s64;           // a byte offset
    loaded:     bool;
    dirty:      bool;          // edited since the last save started
    edited_at:  float;
    focus:      bool;          // it has the keyboard
    scroll:     float;         // physical pixels from the top
    goal_x:     float = -1;    // Up and Down keep this x
    blink_from: float;
    path:       string;        // heap: memo.txt beside settings.ini ("" in the screenshot harness: not saved)
    task:       *Settings_Task;
    grab:       float;         // where the scrollbar's thumb was grabbed
    follow:     bool;          // scroll to the caret
    line, column: s64;         // for the status bar
}

notepad_string :: () -> string { return string.{notepad.text.count, notepad.text.data}; }

notepad_open :: () {
    notepad_load();
    notepad.focus = true;
    notepad.caret = notepad.text.count;
    notepad.blink_from = ui.time;
    notepad.goal_x = -1;
    notepad.follow = true;
}

notepad_load :: () {
    if notepad.loaded  return;
    notepad.loaded = true;
    if app.settings_path.count {
        notepad.path = copy_string(path_combine(path_strip_filename(app.settings_path), "memo.txt"));
        data, ok := read_entire_file(notepad.path, log_errors = false);
        if ok { notepad_set(data); free(data); return; }
    }
    notepad_set(NOTEPAD_DEFAULT);
}

notepad_set :: (s: string) {
    array_reset_keeping_memory(*notepad.text);
    for i: 0..min(s.count, NOTEPAD_MAX) - 1  if s[i] != #char "\r"  array_add(*notepad.text, s[i]);
}

notepad_close :: () {
    notepad.focus = false;
    if notepad.dirty  notepad.edited_at = -100;   // save at once
}

// Saves a moment after the typing stops, on a worker (like settings.ini).
notepad_poll :: () {
    if notepad.task && task_finished(notepad.task) { free_settings_task(notepad.task); notepad.task = null; }
    if notepad.dirty && !notepad.task && notepad.path.count && ui.time - notepad.edited_at > 0.8 {
        notepad.task = start_settings_task(notepad.path, notepad_string());
        notepad.dirty = false;
    }
}

// At exit: what wasn't saved yet is written now.
notepad_flush :: () {
    while notepad.task && !task_finished(notepad.task)  Sleep(2);
    if notepad.dirty && notepad.path.count  write_entire_file(notepad.path, notepad_string());
    notepad.dirty = false;
}

np_edited :: () {
    notepad.dirty = true;
    notepad.edited_at = ui.time;
    notepad.blink_from = ui.time;
    notepad.follow = true;
}

np_insert :: (s: string) {
    n := s.count;
    if !n || notepad.text.count + n > NOTEPAD_MAX  return;
    old := notepad.text.count;
    array_resize(*notepad.text, old + n, initialize = false);
    i := old - 1;
    while i >= notepad.caret { notepad.text[i + n] = notepad.text[i]; i -= 1; }
    for 0..n - 1  notepad.text[notepad.caret + it] = s[it];
    notepad.caret += n;
    np_edited();
}

np_delete :: (a: s64, b: s64) {
    n := b - a;
    if n <= 0  return;
    for i: a..notepad.text.count - n - 1  notepad.text[i] = notepad.text[i + n];
    notepad.text.count -= n;
    if notepad.caret > a  notepad.caret = max(a, notepad.caret - n);
    np_edited();
}

np_prev :: (i: s64) -> s64 {
    if i <= 0  return 0;
    i -= 1;
    while i > 0 && (notepad.text[i] & 0xC0) == 0x80  i -= 1;
    return i;
}

np_next :: (i: s64) -> s64 {
    n := notepad.text.count;
    if i >= n  return n;
    i += 1;
    while i < n && (notepad.text[i] & 0xC0) == 0x80  i += 1;
    return i;
}

// The text laid out into lines (wrapped at the width, as Notepad's word wrap does).
Np_Line :: struct { start, count: s64; }

np_layout :: (width: float, style: Text_Style) -> [..] Np_Line {
    lines: [..] Np_Line;
    lines.allocator = temp;
    s := notepad_string();
    para_start := 0;
    for i: 0..s.count {
        if i < s.count && s[i] != #char "\n"  continue;
        para := slice(s, para_start, i - para_start);
        if !para.count  array_add(*lines, .{para_start, 0});
        else {
            next := para_start;
            for w: wrap_text(para, width, style) {
                start := ifx w.count then cast(s64) (w.data - s.data) else next;
                array_add(*lines, .{start, w.count});
                next = start + w.count + 1;
            }
        }
        para_start = i + 1;
    }
    return lines;
}

np_line_of :: (lines: [] Np_Line, caret: s64) -> s64 {
    k := 0;
    for lines  if it.start <= caret  k = it_index;
    return k;
}

np_line_text :: (l: Np_Line) -> string { return slice(notepad_string(), l.start, l.count); }

// The offset in a line nearest to x (relative to the line's start).
np_offset_at :: (l: Np_Line, x: float, style: Text_Style) -> s64 {
    t := np_line_text(l);
    prev_w := 0.0;
    i := 0;
    while i < t.count {
        after := i + 1;
        while after < t.count && (t[after] & 0xC0) == 0x80  after += 1;   // the whole UTF-8 character
        w := text_width(slice(t, 0, after), style);
        if x < (prev_w + w) / 2  return l.start + i;
        prev_w = w;
        i = after;
    }
    return l.start + t.count;
}

np_caret_x :: (lines: [] Np_Line, style: Text_Style) -> float {
    l := lines[np_line_of(lines, notepad.caret)];
    return text_width(slice(np_line_text(l), 0, clamp(notepad.caret - l.start, 0, l.count)), style);
}

np_keys :: (width: float, style: Text_Style) {
    // Typed text first, then the keys (a frame rarely has both).
    if input.text_count  np_insert(string.{input.text_count, input.text.data});
    for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if key != .UP && key != .DOWN  notepad.goal_x = -1;
        if key == {
          case .ENTER;     np_insert("\n");
          case .TAB;       np_insert("    ");
          case .BACKSPACE; if notepad.caret > 0  np_delete(np_prev(notepad.caret), notepad.caret);
          case .DELETE;    if notepad.caret < notepad.text.count  np_delete(notepad.caret, np_next(notepad.caret));
          case .LEFT;      notepad.caret = np_prev(notepad.caret); notepad.follow = true;
          case .RIGHT;     notepad.caret = np_next(notepad.caret); notepad.follow = true;
          case .HOME; #through;
          case .END; #through;
          case .UP; #through;
          case .DOWN;
            lines := np_layout(width, style);
            li := np_line_of(lines, notepad.caret);
            if key == .HOME  notepad.caret = lines[li].start;
            else if key == .END  notepad.caret = lines[li].start + lines[li].count;
            else {
                if notepad.goal_x < 0  notepad.goal_x = np_caret_x(lines, style);
                target := li + ifx key == .UP then -1 else 1;
                if target < 0  notepad.caret = 0;
                else if target >= lines.count  notepad.caret = notepad.text.count;
                else notepad.caret = np_offset_at(lines[target], notepad.goal_x, style);
            }
            notepad.follow = true;
          case .V;
            if input.ctrl {
                clip := os_clipboard_get_text();
                defer free(clip);
                clean: [..] u8;
                clean.allocator = temp;
                for i: 0..clip.count - 1 {
                    c := clip[i];
                    if c == #char "\t" { for 1..4  array_add(*clean, #char " "); }
                    else if c == #char "\n" || c >= 32  array_add(*clean, c);
                }
                np_insert(string.{clean.count, clean.data});
            }
        }
        notepad.blink_from = ui.time;
    }
}

draw_notepad :: (body: Rect, active: bool) {
    S := ui_scale();
    line_px := max(1.0, floor(S));
    view_all := inset(body, 2 * line_px);
    sb_w := 17 * S;
    view := Rect.{view_all.x, view_all.y, view_all.w - sb_w, view_all.h};
    draw_rect(view_all, rgb(0xFFFFFF));
    style := Text_Style.{font = .BOLD, size = 14.5 * S, color = Desk.ink};
    lh := text_line_height(style) * 1.15;
    pad := 8 * S;
    text_r := Rect.{view.x + pad, view.y + pad * 0.6, view.w - 2 * pad, view.h - pad * 1.2};

    typing := notepad.focus && active;
    if typing  np_keys(text_r.w, style);
    lines := np_layout(text_r.w, style);

    // The mouse: a click places the caret, the wheel scrolls.
    over := !ui.blocked && input.mouse_inside && contains(view, input.mouse_x, input.mouse_y);
    if over && input.wheel != 0  notepad.scroll -= input.wheel * 3 * lh;
    if over && input.mouse_pressed {
        li := clamp(cast(s64) floor((input.mouse_y - text_r.y + notepad.scroll) / lh), 0, lines.count - 1);
        notepad.caret = np_offset_at(lines[li], input.mouse_x - text_r.x, style);
        notepad.focus = true;
        notepad.goal_x = -1;
        notepad.blink_from = ui.time;
    }

    li := np_line_of(lines, notepad.caret);
    l := lines[li];
    col := clamp(notepad.caret - l.start, 0, l.count);
    notepad.line = li;
    notepad.column = count_codepoints(slice(np_line_text(l), 0, col));
    total := lines.count * lh;
    max_scroll := max(0.0, total - text_r.h);
    if notepad.follow {
        cy := li * lh;
        if cy < notepad.scroll  notepad.scroll = cy;
        if cy + lh > notepad.scroll + text_r.h  notepad.scroll = cy + lh - text_r.h;
        notepad.follow = false;
    }

    // The scrollbar: arrows, the dotted track and the thumb (dragged to scroll).
    sb := Rect.{view.x + view.w, view.y, sb_w, view.h};
    up := Rect.{sb.x, sb.y, sb_w, sb_w};
    down := Rect.{sb.x, sb.y + sb.h - sb_w, sb_w, sb_w};
    track := Rect.{sb.x, sb.y + sb_w, sb_w, sb.h - 2 * sb_w};
    draw_shape(.CHECKER, track, .{fill = rgb(0xFFFFFF), fill_bottom = rgb(0xD6DEE5), p1 = line_px});
    for arrow: 0..1 {
        r := ifx arrow then down else up;
        clicked, a := interact(hash_id(ifx arrow then "np-down" else "np-up"), r, focusable = false);
        if clicked  notepad.scroll += (ifx arrow then 1.0 else -1.0) * lh;
        pressed := a.press.value > 0.5;
        draw_bevel(r, sunken = pressed);
        g := r.w * 0.22;
        cx, cy := rect_center(r);
        draw_shape(.TRIANGLE, .{cx - g + (ifx pressed then line_px else 0.0), cy - g * 0.6, 2 * g, 1.2 * g}, .{fill = Desk.ink, rotation = ifx arrow then 0.0 else PI});
    }
    if max_scroll > 0 {
        th := max(18 * S, track.h * text_r.h / total);
        id := hash_id("np-thumb");
        notepad.scroll = clamp(notepad.scroll, 0, max_scroll);
        ty := track.y + (track.h - th) * notepad.scroll / max_scroll;
        thumb := Rect.{track.x, ty, sb_w, th};
        interact(id, thumb, focusable = false);
        if ui.active_id == id && input.mouse_down {
            if input.mouse_pressed  notepad.grab = input.mouse_y - ty;
            else notepad.scroll = (input.mouse_y - notepad.grab - track.y) / max(track.h - th, 1) * max_scroll;
        }
        draw_bevel(thumb);
    }
    notepad.scroll = clamp(notepad.scroll, 0, max_scroll);

    // The text, and the blinking caret.
    {
        push_clip(view);
        first := max(0, cast(s64) (notepad.scroll / lh));
        for i: first..lines.count - 1 {
            y := text_r.y + i * lh - notepad.scroll;
            if y > view.y + view.h  break;
            draw_text(np_line_text(lines[i]), text_r.x, y, style);
        }
        blink := reduced_motion || fraction((ui.time - notepad.blink_from) * 0.9) < 0.55;
        if typing && blink {
            cx := text_r.x + text_width(slice(np_line_text(l), 0, col), style);
            cy := text_r.y + li * lh - notepad.scroll;
            draw_rect(.{cx, cy + 1 * S, 1.6 * S, text_line_height(style)}, Desk.ink);
        }
    }
}
