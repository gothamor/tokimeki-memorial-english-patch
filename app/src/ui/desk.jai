// The PC side's look: a make-believe late-90s computer, its desktop seen
// close up on the monitor (after the PC scenes of visual novels such as
// Chaos;Head). Where the patcher has the game's pink title screen, wooden
// frames and green panels, the PC side has a pale cyan wallpaper with
// scanlines and line art, desktop icons, a taskbar with a start menu and a
// clock, and windows built from Windows 95 (bevelled frames, status bars,
// sunken fields, square title buttons, the minimize "zoom") and the first
// Aqua (glossy gel title bars and buttons, white pinstripes, the throbbing
// default button, the striped progress bar, the spinner).
//
// It behaves like a desktop, too: icons can be selected, dragged and
// opened (each does something real: choose the disc, play, open the saves
// folder, import a memory card, go to the patcher...), the start menu has
// every action, windows move by their title bars and minimize into the
// taskbar, and the clock is the real time.

Desk :: struct {
    wall_top    :: #run rgb(0xA4E6EE);
    wall_bottom :: #run rgb(0x3EA6BD);
    ink         :: #run rgb(0x1C2A3A);
    ink_soft    :: #run rgb(0x4A5C6E);
    ink_dim     :: #run rgb(0x8193A4);
    aqua        :: #run rgb(0x2C8FD6);
    aqua_dark   :: #run rgb(0x1A66A8);
    pink        :: #run rgb(0xE8558F);
    heart       :: #run rgb(0xFF7EB6);
    face        :: #run rgb(0xE2E8EE);   // the frames' grey, a little bluer than Windows 95's
    shade       :: #run rgb(0x8E9DAC);
    dark        :: #run rgb(0x3A4856);
    paper       :: #run rgb(0xF9FBFD);
    stripe      :: #run rgb(0xEAF1F6);   // the pinstripes on the paper
    green       :: #run rgb(0x2E9A5E);
    tooltip     :: #run rgb(0xFFFFE1);
}

// A window's insets around its content (logical pixels): the frame, the
// title bar and the status bar, and the padding inside.
DESK_FRAME  :: 4.0;
DESK_TITLE  :: 30.0;
DESK_STATUS :: 24.0;
DESK_PAD    :: 18.0;
DESK_TOP    :: DESK_FRAME + DESK_TITLE + 2 + DESK_PAD;
DESK_SIDE   :: 24.0;
DESK_BOTTOM :: DESK_PAD + 2 + DESK_STATUS + DESK_FRAME;
TASKBAR_H   :: 34.0;

hash01 :: (n: s64) -> float {
    // A PCG-style integer hash (wrapping arithmetic on purpose).
    x := cast,trunc(u32) (n * 747796405 + 2891336453);
    x = cast,trunc(u32) ((cast(u64) ((x >> ((x >> 28) + 4)) ^ x)) * 277803737);
    x = (x >> 22) ^ x;
    return cast(float) (cast(float64) x / 4294967295.0);
}

fraction :: (x: float) -> float { return x - floor(x); }

lerp_rect :: (a: Rect, b: Rect, t: float) -> Rect {
    return .{a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.w + (b.w - a.w) * t, a.h + (b.h - a.h) * t};
}

// --- What the desktop does ---

Desk_Action :: enum u8 { NONE; DISC; PLAY; BUILD; REBUILD; SAVES; CARD; PATCHER; WEB; SHUT_DOWN; LETTER; PHOTO; NOTEPAD; TRASH; }

Icon_Kind :: enum u8 { CDROM; APP; FOLDER; FOLDER_TEAL; IMAGE; TEXT; MUSIC; MAIL; TRASH; CARD; DISC; WEB; POWER; }

Desk_Icon :: struct {
    label:    string;
    kind:     Icon_Kind;
    action:   Desk_Action;
    shortcut: bool;    // the little arrow
    corner:   bool;    // starts at the bottom right (stacked upwards)
}

DESK_ICONS :: Desk_Icon.[
    .{"CD-ROM (D:)",   .CDROM,       .DISC,    false, false},
    .{"ときめき.exe",   .APP,         .PLAY,    false, false},
    .{"save-data",     .FOLDER_TEAL, .SAVES,   false, false},
    .{"Memory Card",   .CARD,        .CARD,    false, false},
    .{"English Patch", .DISC,        .PATCHER, true,  false},
    .{"homepage",      .WEB,         .WEB,     true,  false},
    .{"love-letter",   .MAIL,        .LETTER,  false, false},
    .{"tree.jpg",      .IMAGE,       .PHOTO,   false, false},
    .{"memo.txt",      .TEXT,        .NOTEPAD, false, true},
    .{"Trash",         .TRASH,       .TRASH,   false, true},
];
ICON_COUNT :: 10;
#assert DESK_ICONS.count == ICON_COUNT;

ICON_CELL_W :: 78.0;
ICON_CELL_H :: 74.0;   // the glyph and two lines of label
ICON_ROW    :: 78.0;

Desk_Offset :: struct { x, y: float; }

// Where an icon sits, in logical pixels: its cell's center from the left
// (or the right) edge, and its top from the top (or the taskbar).
Icon_Place :: struct { x, y: float; right, bottom: bool; }

desk: struct {
    open:          float;    // how far the PC side is open (0..1), for the footer

    icons_placed:  bool;
    icons:         [ICON_COUNT] Icon_Place;
    selected:      s64 = -1;
    pressed:       s64 = -1;
    dragging:      bool;
    grab:          Desk_Offset;     // physical pixels
    press_at:      Desk_Offset;
    last_click:    s64 = -1;
    last_click_time: float;
    hover:         s64 = -1;
    hover_since:   float;

    tip:           string;          // temporary: this frame's tooltip
    tip_x, tip_y:  float;

    start_open:    bool;
    start_anim:    float;
    start_button:  Rect;

    title_click_time: float;
    title_click_id: u64;

    // The windows, and their order, back to front.
    wins:          [WIN_COUNT] Desk_Win;
    order:         [WIN_COUNT] Win = .[Win.CHAT, Win.LAUNCHER, Win.LETTER, Win.PHOTO, Win.NOTEPAD];
    owner:         s64 = -1;        // the window under the mouse (the topmost), -1 for none

    // Windows 95's zoom: outlines flying between a window and its button
    // (or the icon it was opened from). `zoom_in`: the window appears at the end.
    zoom_t:        float = 1;
    zoom_from:     Rect;
    zoom_to:       Rect;
    zoom_win:      Win;
    zoom_in:       bool;

    footer_left:   float;           // where the footer line may start (after the taskbar's buttons)
    note_rect, last_note, last_menu: Rect;
}

// The desktop's windows: the launcher and its chat (always open), and the
// ones opened from the desktop (desk_apps.jai).
Win :: enum u8 { LAUNCHER; CHAT; LETTER; PHOTO; NOTEPAD; }
WIN_COUNT :: 5;
APP_WINDOWS :: Win.[.LETTER, .PHOTO, .NOTEPAD];

Desk_Win :: struct {
    open:      bool;
    minimized: bool;          // the chat goes with the launcher
    maximized: bool;          // fills the desktop (the launcher maximizes the real window instead)
    offset:    Desk_Offset;   // moved from where it's laid out (logical pixels)
    rect:      Rect;          // this frame (zero when not drawn)
    last:      Rect;          // last frame's, for hit tests made before the windows are drawn
    home:      Rect;          // where it is, even while minimized
    task:      Rect;          // its taskbar button
}

dwin :: (w: Win) -> *Desk_Win { return *desk.wins[cast(s64) w]; }

desk_interactive :: () -> bool { return app.mode == .NATIVE && app.split_fade < 0.01; }

desk_visible :: (w: Win) -> bool {
    if w == .CHAT  return desk_visible(.LAUNCHER);
    d := dwin(w);
    if !d.open || d.minimized  return false;
    if desk.zoom_t < 1 && desk.zoom_in && desk.zoom_win == w  return false;
    return true;
}

// The topmost window shown (the active one).
desk_top :: () -> Win {
    top := Win.LAUNCHER;
    for desk.order  if desk_visible(it)  top = it;
    return top;
}

desk_raise :: (w: Win) {
    k := 0;
    for desk.order  if it == w  k = it_index;
    for k..WIN_COUNT - 2  desk.order[it] = desk.order[it + 1];
    desk.order[WIN_COUNT - 1] = w;
}

desk_window_under :: (x: float, y: float) -> s64 {
    under := -1;
    for desk.order  if desk_visible(it) && contains(dwin(it).last, x, y)  under = cast(s64) it;
    return under;
}

// The start of a frame: last frame's windows become the hit-test shapes,
// the topmost one under the mouse owns it, and a click raises it.
desk_begin_frame :: () {
    for * desk.wins { it.last = it.rect; it.rect = .{}; }
    dwin(.LAUNCHER).open = true;
    dwin(.CHAT).open = true;
    desk.last_note = desk.note_rect;
    desk.note_rect = .{};
    desk.tip = "";
    notepad_poll();
    if !desk_interactive() {
        desk.start_open = false;
        desk.pressed = -1;
        desk.dragging = false;
        desk.owner = -1;
        notepad.focus = false;
        ui.text_capture = false;
        return;
    }
    desk.owner = desk_window_under(input.mouse_x, input.mouse_y);
    if input.mouse_pressed && !desk.start_open {
        if desk.owner >= 0  desk_raise(cast(Win) desk.owner);
        // The keyboard goes to the notepad while it's the window clicked last.
        notepad.focus = desk.owner == cast(s64) Win.NOTEPAD;
    }
}

// Something covers this point (a window, the note, the menu, the taskbar).
desk_covered :: (x: float, y: float) -> bool {
    S := ui_scale();
    if y >= window_h - TASKBAR_H * S  return true;
    if desk_window_under(x, y) >= 0 || contains(desk.last_note, x, y)  return true;
    if desk.start_open && contains(desk.last_menu, x, y)  return true;
    return false;
}

desk_reset_for_open :: () {
    dwin(.LAUNCHER).minimized = false;
    desk.zoom_t = 1;
    desk.start_open = false;
}

desk_zoom :: (w: Win, from: Rect, to: Rect, zoom_in: bool) {
    desk.zoom_win = w;
    desk.zoom_from = from;
    desk.zoom_to = to;
    desk.zoom_in = zoom_in;
    desk.zoom_t = ifx reduced_motion || from.w <= 0 || to.w <= 0 then 1.0 else 0.0;
}

desk_minimize :: (w: Win) {
    if w == .CHAT  w = .LAUNCHER;
    d := dwin(w);
    if d.minimized  return;
    d.minimized = true;
    desk_zoom(w, d.home, d.task, false);
    if w == .NOTEPAD  notepad.focus = false;
}

desk_restore :: (w: Win) {
    if w == .CHAT  w = .LAUNCHER;
    d := dwin(w);
    if !d.minimized  return;
    d.minimized = false;
    desk_raise(w);
    desk_zoom(w, d.task, d.home, true);
    if w == .NOTEPAD  notepad.focus = true;
}

// Opens one of the desktop's windows (or brings it back), zooming out of
// `from` (the icon, or the start button).
desk_open_window :: (w: Win, from: Rect) {
    d := dwin(w);
    if d.open && d.minimized { desk_restore(w); return; }
    if d.open { desk_raise(w); if w == .NOTEPAD  notepad.focus = true; return; }
    d.open = true;
    d.maximized = false;
    desk_raise(w);
    d.home = desk_app_rect(w);
    desk_zoom(w, from, d.home, true);
    if w == .NOTEPAD  notepad_open();
}

desk_close_window :: (w: Win) {
    d := dwin(w);
    d.open = false;
    d.minimized = false;
    if w == .NOTEPAD  notepad_close();
}

// A taskbar button clicked: restore its window, raise it, or (when it's
// already the active one) minimize it, as Windows 95 does.
desk_task_click :: (w: Win) {
    d := dwin(w);
    top := desk_top();
    if d.minimized  desk_restore(w);
    else if top == w || (w == .LAUNCHER && top == .CHAT)  desk_minimize(w);
    else { desk_raise(w); if w == .NOTEPAD  notepad.focus = true; }
}

desk_do :: (action: Desk_Action, from := Rect.{}) {
    busy := native_busy();
    if action == {
      case .DISC;
        if busy  nat_say("Not right now, I'm busy! Let me finish first.");
        else     nat_browse();
      case .PLAY;
        if nat.play                     nat_say("The game's already running, in its own window ♥");
        else if nat.build               nat_say("Still building! Just a little longer.");
        else if !nat.has_check          nat_say("First I need your game: double-click the CD-ROM, or drop the disc image on me.");
        else if nat.state == .CURRENT   start_play();
        else                            start_build();
      case .BUILD; #through;
      case .REBUILD;
        if busy                 nat_say("Not right now, I'm busy! Let me finish first.");
        else if !nat.has_check  nat_say("First I need your game: double-click the CD-ROM, or drop the disc image on me.");
        else                    start_build(fresh = action == .REBUILD);
      case .SAVES;
        open_folder(nat.saves_dir);
      case .CARD;
        if !nat.dialog_task && !app.dialog_task
            nat.dialog_task = start_dialog_task(.CARD, "Choose a memory card file (.mcd, .mcr or .gme)", app.last_folder);
      case .PATCHER;   set_mode(.PATCH);
      case .WEB;       open_url(PROJECT_URL);
      case .SHUT_DOWN; input.closing = true;
      case .LETTER;
        if !dwin(.LETTER).open  nat_say("A love letter?! I won't read over your shoulder... Okay, maybe a little ♥");
        desk_open_window(.LETTER, from);
      case .PHOTO;
        if !dwin(.PHOTO).open  nat_say("The Legendary Tree behind the school. They say a confession made under it lasts forever ♥");
        desk_open_window(.PHOTO, from);
      case .NOTEPAD;   desk_open_window(.NOTEPAD, from);
      case .TRASH;     nat_say("The trash is empty. I keep this desktop tidy!");
    }
}

icon_tooltip :: (i: s64) -> string {
    if DESK_ICONS[i].action == {
      case .DISC;
        if nat.has_check  return "Tokimeki Memorial is in the drive. Open to choose another copy.";
        return "Open to choose your game's disc image (.cue or .bin).";
      case .PLAY;
        if nat.has_check && nat.state == .CURRENT  return "Open to play Tokimeki Memorial.";
        return "Open to build the PC version from your disc.";
      case .SAVES;   return "Your memory cards. Open to see the folder.";
      case .CARD;    return "Open to import a memory card file (.mcd, .mcr, .gme).";
      case .PATCHER; return "Shortcut to the English disc patcher.";
      case .WEB;     return "Shortcut to the project page.";
      case .NOTEPAD; return "Your notes. They're kept when you close the app.";
    }
    return "";
}

icon_label :: (i: s64) -> string {
    if DESK_ICONS[i].kind == .CDROM && nat.has_check  return "TOKIMEKI (D:)";
    return DESK_ICONS[i].label;
}

// --- The desktop ---

// Drawn over the whole window and cut to the PC side by the caller's clip,
// so nothing moves with the divider.
draw_desk_backdrop :: (area: Rect) {
    S := ui_scale();
    t := ui.time;
    W := cast(float) window_w;
    H := cast(float) window_h;
    old_alpha := global_alpha;
    defer global_alpha = old_alpha;
    draw_rect(area, Desk.wall_top, fill_bottom = Desk.wall_bottom);
    global_alpha = app.intro_backdrop;

    // The wallpaper: line art in pale cyan. A glare, rings like a logo's
    // with the game's name across them, a big heart, long sweeping curves.
    draw_shape(.ELLIPSE, .{W * 0.45, -H * 0.35, W * 0.8, H * 0.9}, .{fill = rgb(0xFFFFFF, 0.22), softness = 120 * S});
    rx := W * 0.62;
    ry := H * 0.47;
    R := min(W, H) * 0.31;
    draw_shape(.ELLIPSE, .{-W * 0.25, H * 0.28, W * 1.5, H * 0.95}, .{fill = TRANSPARENT, border = 1.5 * S, border_color = rgb(0xEFFFFF, 0.35), rotation = -0.13});
    draw_shape(.ELLIPSE, .{-W * 0.1, H * 0.40, W * 1.3, H * 0.8}, .{fill = TRANSPARENT, border = 1 * S, border_color = rgb(0xEFFFFF, 0.25), rotation = -0.18});
    hr := R * 0.95;
    draw_shape(.HEART, .{W * 0.30 - hr, H * 0.66 - hr * 0.9, 2 * hr, 2 * hr * 0.92},
               .{fill = rgb(0xFFFFFF, 0.07), border = 2 * S, border_color = rgb(0xFFFFFF, 0.32), rotation = -0.2});
    draw_circle(rx, ry, R, TRANSPARENT, border = 2.5 * S, border_color = rgb(0xF4FFFF, 0.45));
    draw_circle(rx, ry, R * 0.93, TRANSPARENT, border = 1 * S, border_color = rgb(0xF4FFFF, 0.35));
    draw_circle(rx + R * 0.55, ry - R * 0.1, R * 0.42, TRANSPARENT, border = 1.2 * S, border_color = rgb(0xF4FFFF, 0.3));
    mark := Text_Style.{font = .REGULAR, size = 40 * S, color = rgb(0xFFFFFF, 0.32), tracking = 12 * S};
    draw_text_centered("TOKIMEKI MEMORIAL", rx, ry - text_line_height(mark) / 2, mark);
    small := Text_Style.{font = .REGULAR, size = 15 * S, color = rgb(0xFFFFFF, 0.38), tracking = 6 * S};
    draw_text_centered("forever with you", rx, ry + 30 * S, small);

    // The monitor: scanlines, a slow bright band rolling down, dark corners.
    draw_shape(.SCANLINES, area, .{fill = TRANSPARENT, border_color = rgb(0x0B4E5E, 0.14), p1 = 3 * S});
    if !reduced_motion {
        band_h := 110 * S;
        by := fraction(t * 0.06) * (H + band_h * 2) - band_h;
        draw_rect(.{area.x, by, area.w, band_h / 2}, rgb(0xFFFFFF, 0), fill_bottom = rgb(0xFFFFFF, 0.07));
        draw_rect(.{area.x, by + band_h / 2, area.w, band_h / 2}, rgb(0xFFFFFF, 0.07), fill_bottom = rgb(0xFFFFFF, 0));
    }
    draw_shape(.ROUND_RECT, .{-40 * S, -40 * S, W + 80 * S, H + 80 * S},
               .{fill = TRANSPARENT, border = 150 * S, border_color = rgb(0x05303D, 0.30), radius = 120 * S, softness = 110 * S});

    draw_desktop_icons();
}

// The area icons may be in.
desk_area :: () -> Rect {
    S := ui_scale();
    caption := CAPTION_HEIGHT * S;
    return .{STRIP_WIDTH * S, caption, window_w - STRIP_WIDTH * S, window_h - caption - TASKBAR_H * S};
}

place_icons :: () {
    S := ui_scale();
    rows := max(1, cast(s64) ((desk_area().h / S - 16) / ICON_ROW));
    n := 0;
    corners := 0;
    for DESK_ICONS  if it.corner  corners += 1;
    c := 0;
    for DESK_ICONS {
        if it.corner {
            desk.icons[it_index] = .{ICON_CELL_W / 2 + 6, (corners - c) * ICON_ROW + 6, true, true};
            c += 1;
            continue;
        }
        column := n / rows;
        row := n % rows;
        desk.icons[it_index] = .{STRIP_WIDTH + 8 + ICON_CELL_W / 2 + column * ICON_CELL_W, CAPTION_HEIGHT + 8 + row * ICON_ROW, false, false};
        n += 1;
    }
    desk.icons_placed = true;
}

icon_position :: (i: s64) -> cx: float, top: float {
    S := ui_scale();
    p := desk.icons[i];
    a := desk_area();
    cx := ifx p.right then window_w - p.x * S else p.x * S;
    top := ifx p.bottom then a.y + a.h - p.y * S else p.y * S;
    cx = clamp(cx, a.x + ICON_CELL_W * S / 2, a.x + a.w - ICON_CELL_W * S / 2);
    top = clamp(top, a.y + 4 * S, a.y + a.h - ICON_CELL_H * S);
    return cx, top;
}

set_icon_position :: (i: s64, cx: float, top: float) {
    S := ui_scale();
    a := desk_area();
    p: Icon_Place;
    p.right = cx > window_w / 2.0;
    p.bottom = top > a.y + a.h / 2;
    p.x = (ifx p.right then window_w - cx else cx) / S;
    p.y = (ifx p.bottom then a.y + a.h - top else top) / S;
    desk.icons[i] = p;
}

icon_cell :: (cx: float, top: float) -> Rect {
    S := ui_scale();
    return .{cx - ICON_CELL_W * S / 2, top, ICON_CELL_W * S, ICON_CELL_H * S};
}

// Icons: a click selects one, a double click opens it, dragging moves it,
// a click on the bare desktop clears the selection; hovering a while shows
// what it does.
draw_desktop_icons :: () {
    S := ui_scale();
    if !desk.icons_placed  place_icons();
    m_x, m_y := input.mouse_x, input.mouse_y;
    live := desk_interactive() && !desk.start_open && !ui.blocked && input.mouse_inside;

    hover := -1;
    if live && !desk_covered(m_x, m_y) {
        for 0..ICON_COUNT - 1 {
            cx, top := icon_position(it);
            if contains(icon_cell(cx, top), m_x, m_y)  hover = it;
        }
    }
    if hover != desk.hover { desk.hover = hover; desk.hover_since = ui.time; }

    if live && input.mouse_pressed && !desk_covered(m_x, m_y) && contains(desk_area(), m_x, m_y) {
        if hover >= 0 {
            double := desk.last_click == hover && ui.time - desk.last_click_time < 0.45;
            desk.selected = hover;
            if double {
                desk.last_click = -1;
                desk.pressed = -1;
                cx, top := icon_position(hover);
                desk_do(DESK_ICONS[hover].action, .{cx - 17 * S, top + 3 * S, 34 * S, 34 * S});
            } else {
                desk.last_click = hover;
                desk.last_click_time = ui.time;
                desk.pressed = hover;
                cx, top := icon_position(hover);
                desk.grab = .{m_x - cx, m_y - top};
                desk.press_at = .{m_x, m_y};
            }
        } else {
            desk.selected = -1;
            desk.last_click = -1;
        }
    }
    if desk.pressed >= 0 {
        if !input.mouse_down || !desk_interactive() {
            desk.pressed = -1;
            desk.dragging = false;
        } else {
            if !desk.dragging && abs(m_x - desk.press_at.x) + abs(m_y - desk.press_at.y) > 5 * S  desk.dragging = true;
            if desk.dragging  set_icon_position(desk.pressed, m_x - desk.grab.x, m_y - desk.grab.y);
        }
    }

    for 0..ICON_COUNT - 1 {
        if desk.dragging && it == desk.pressed  continue;
        cx, top := icon_position(it);
        draw_desk_icon(cx, top, it, hovered = it == hover);
    }
    if desk.dragging && desk.pressed >= 0 {
        cx, top := icon_position(desk.pressed);
        draw_desk_icon(cx, top, desk.pressed, hovered = true);
    }

    if hover >= 0 && !desk.dragging && desk.pressed < 0 && ui.time - desk.hover_since > 0.7 {
        tip := icon_tooltip(hover);
        if tip.count { desk.tip = tip; desk.tip_x = m_x; desk.tip_y = m_y + 22 * S; }
    }
}

draw_desk_icon :: (cx: float, top: float, i: s64, hovered: bool) {
    S := ui_scale();
    icon := DESK_ICONS[i];
    selected := desk.selected == i && desk_interactive();
    size := 34 * S;
    if hovered && !selected  draw_rect(icon_cell(cx, top), rgb(0xFFFFFF, 0.14), 4 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.3));
    draw_icon_glyph(icon.kind, cx, top + 3 * S, size);
    if icon.shortcut  draw_shortcut_arrow(cx - size / 2, top + 3 * S + size - 11 * S, 11 * S);
    if selected  draw_rect(.{cx - size / 2 - 2 * S, top + 1 * S, size + 4 * S, size + 4 * S}, rgb(0x1A66A8, 0.38), 3 * S);

    // The label, wrapped onto two lines at most.
    style := Text_Style.{font = .BOLD, size = 11.5 * S, color = rgb(0xFFFFFF)};
    max_w := ICON_CELL_W * S - 6 * S;
    lines := wrap_text(icon_label(i), max_w, style);
    if lines.count > 2  lines.count = 2;
    lh := text_line_height(style);
    ty := top + size + 9 * S;
    if selected {
        w := 0.0;
        for lines  w = max(w, min(text_width(it, style), max_w));
        r := Rect.{cx - w / 2 - 3 * S, ty - 1 * S, w + 6 * S, lh * lines.count + 2 * S};
        draw_rect(r, Desk.aqua_dark);
        draw_shape(.DASHED, inset(r, -1 * S), .{fill = TRANSPARENT, border = 1 * S, border_color = rgb(0xFFFFFF, 0.8), p1 = 3 * S});
    }
    for lines {
        text := ellipsize_middle(it, max_w, style);
        w := text_width(text, style);
        y := ty + it_index * lh;
        if !selected {
            shadow := style;
            shadow.color = rgb(0x0B3440, 0.75);
            draw_text(text, cx - w / 2 + 1 * S, y + 1 * S, shadow);
        }
        draw_text(text, cx - w / 2, y, style);
    }
}

// An icon's picture in a `size` square whose top is at `gy`.
draw_icon_glyph :: (kind: Icon_Kind, cx: float, gy: float, size: float) {
    u := size / 34;   // the drawings are made for 34 units
    gx := cx - size / 2;
    if kind == {
      case .CDROM;
        if nat.has_check  draw_disc(cx, gy + 12 * u, 10 * u, spin = ui.time * 0.3);
        drive := Rect.{gx + 2 * u, gy + 18 * u, size - 4 * u, 13 * u};
        draw_shadow(drive, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(drive, rgb(0xEEF2F5), 2 * u, fill_bottom = rgb(0xBAC6D1), border = 1 * u, border_color = rgb(0x5A6B7C));
        draw_rect(.{drive.x + 4 * u, drive.y + 4 * u, drive.w - 8 * u, 2 * u}, rgb(0x5A6B7C));
        led := ifx nat.has_check then rgb(0x4CD964) else rgb(0x8FA0AE);
        draw_circle(drive.x + drive.w - 5 * u, drive.y + drive.h - 4 * u, 1.6 * u, led);
      case .APP;
        win := Rect.{gx + 1 * u, gy + 3 * u, size - 2 * u, size - 6 * u};
        draw_shadow(win, 3 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(win, rgb(0xFFFFFF), 3 * u, border = 1 * u, border_color = rgb(0x2B5568));
        draw_rect(.{win.x + 1 * u, win.y + 1 * u, win.w - 2 * u, 7 * u}, rgb(0x3E9BE0), 2 * u, fill_bottom = rgb(0x9AD6F7));
        draw_heart_small(cx, win.y + win.h * 0.62, 6.5 * u, Desk.heart);
      case .FOLDER; #through;
      case .FOLDER_TEAL;
        teal := kind == .FOLDER_TEAL;
        back := ifx teal then rgb(0x1E5B6E) else rgb(0xD9A936);
        top := ifx teal then rgb(0x3A8FA6) else rgb(0xFFE38A);
        bottom := ifx teal then rgb(0x1F6378) else rgb(0xEDBB45);
        draw_rect(.{gx + 2 * u, gy + 5 * u, size * 0.42, 8 * u}, back, 2 * u);
        draw_rect(.{gx + 2 * u, gy + 9 * u, size - 4 * u, size - 13 * u}, back, 2 * u);
        draw_rect(.{gx + 2 * u, gy + 12 * u, size - 4 * u, size - 16 * u}, top, 2 * u, fill_bottom = bottom,
                  border = 1 * u, border_color = with_alpha(back, 0.9));
        draw_rect(.{gx + 4 * u, gy + 13.5 * u, size - 8 * u, 1 * u}, rgb(0xFFFFFF, 0.45));
      case .IMAGE; #through;
      case .TEXT; #through;
      case .MUSIC;
        page := Rect.{gx + 6 * u, gy + 1 * u, size - 12 * u, size - 2 * u};
        paper := ifx kind == .MUSIC then rgb(0x2A3E66) else rgb(0xFFFFFF);
        draw_shadow(page, 1 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(page, paper, 1 * u, border = 1 * u, border_color = rgb(0x5A6B7C));
        {
            // The dog-ear: a square turned 45° on the corner, cut to the page.
            push_clip(page);
            f := 6 * u;
            draw_shape(.ROUND_RECT, .{page.x + page.w - f, page.y - f, 2 * f, 2 * f}, .{fill = rgb(0xC8D3DD), border = 1 * u, border_color = rgb(0x5A6B7C), rotation = PI / 4});
        }
        if kind == .TEXT {
            for k: 0..4  draw_rect(.{page.x + 4 * u, page.y + 9 * u + k * 4.5 * u, page.w - (ifx k == 4 then 12 else 8) * u, 1.5 * u}, rgb(0x8C9BAA));
        } else if kind == .IMAGE {
            pic := Rect.{page.x + 3 * u, page.y + 9 * u, page.w - 6 * u, page.h - 13 * u};
            draw_rect(pic, rgb(0x9ED8F5), 0, fill_bottom = rgb(0xE6F6FF));
            draw_circle(pic.x + pic.w * 0.72, pic.y + pic.h * 0.3, 2.6 * u, rgb(0xFF9EC4));
            draw_shape(.TRIANGLE, .{pic.x + 1 * u, pic.y + pic.h * 0.35, pic.w * 0.75, pic.h * 0.65}, .{fill = rgb(0x6CC08A), rotation = PI});
        } else {
            draw_text_centered("♪", page.x + page.w / 2, page.y + page.h * 0.22, Text_Style.{font = .BOLD, size = 17 * u, color = rgb(0xBFE8FF)});
        }
      case .MAIL;
        env := Rect.{gx + 2 * u, gy + 7 * u, size - 4 * u, size - 14 * u};
        draw_shadow(env, 1 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(env, rgb(0xFFFDF6), 1.5 * u, border = 1 * u, border_color = rgb(0x8C7B6A));
        flap := env.w * 0.55;
        for side: 0..1 {
            sx := ifx side then env.x + env.w * 0.75 else env.x + env.w * 0.25;
            draw_shape(.ROUND_RECT, .{sx - flap / 2, env.y + env.h * 0.27, flap, 1.2 * u}, .{fill = rgb(0x8C7B6A), rotation = ifx side then -0.62 else 0.62});
        }
        draw_shape(.HEART, .{cx - 5 * u, env.y + env.h * 0.42, 10 * u, 9.2 * u}, .{fill = rgb(0xFF6A8B), fill_bottom = rgb(0xE8445E)});
      case .TRASH;
        body := Rect.{gx + 7 * u, gy + 9 * u, size - 14 * u, size - 10 * u};
        draw_shadow(body, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(body, rgb(0xE7EDF2), 2 * u, fill_bottom = rgb(0xB9C6D2), border = 1 * u, border_color = rgb(0x5A6B7C));
        for k: 1..3  draw_rect(.{body.x + body.w * k / 4.0 - 0.5 * u, body.y + 4 * u, 1 * u, body.h - 7 * u}, rgb(0x7E8FA0));
        draw_rect(.{gx + 4 * u, gy + 5 * u, size - 8 * u, 4 * u}, rgb(0xF2F6F9), 1.5 * u, border = 1 * u, border_color = rgb(0x5A6B7C));
      case .CARD;
        // A PlayStation memory card: grey, a label at the top, contacts at the bottom.
        card := Rect.{gx + 8 * u, gy + 2 * u, size - 16 * u, size - 4 * u};
        draw_shadow(card, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(card, rgb(0xD5DAE0), 2 * u, fill_bottom = rgb(0xA9B2BC), border = 1 * u, border_color = rgb(0x5A6B7C));
        label := Rect.{card.x + 3 * u, card.y + 3 * u, card.w - 6 * u, card.h * 0.42};
        draw_rect(label, rgb(0xFFFFFF), 1 * u);
        draw_heart_small(label.x + label.w / 2, label.y + label.h / 2, 3.5 * u, Desk.pink);
        for k: 0..4  draw_rect(.{card.x + 3.5 * u + k * (card.w - 7 * u) / 5, card.y + card.h - 6 * u, 1.8 * u, 4 * u}, rgb(0xD9B64A));
      case .DISC;
        draw_disc(cx, gy + 17 * u, 15 * u, spin = 0);
        draw_heart_small(cx - 8 * u, gy + 10 * u, 4 * u, Desk.pink);
      case .WEB;
        r := 14 * u;
        cy := gy + 17 * u;
        draw_shadow(.{cx - r, cy - r, 2 * r, 2 * r}, r, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_shape(.ROUND_RECT, .{cx - r, cy - r, 2 * r, 2 * r}, .{fill = rgb(0x7CCBF5), fill_bottom = rgb(0x2C7FC8), radius = r});
        draw_shape(.ELLIPSE, .{cx - 7 * u, cy - 5 * u, 9 * u, 7 * u}, .{fill = rgb(0x6CC08A)});
        draw_shape(.ELLIPSE, .{cx + 2 * u, cy + 1 * u, 8 * u, 9 * u}, .{fill = rgb(0x6CC08A)});
        draw_shape(.ELLIPSE, .{cx - r * 0.45, cy - r, r * 0.9, 2 * r}, .{fill = TRANSPARENT, border = 1 * u, border_color = rgb(0xFFFFFF, 0.6)});
        draw_rect(.{cx - r, cy - 0.5 * u, 2 * r, 1 * u}, rgb(0xFFFFFF, 0.6));
        draw_rect(.{cx - r * 0.7, cy - r * 0.85, r * 1.1, r * 0.6}, rgb(0xFFFFFF, 0.45), r * 0.3, fill_bottom = rgb(0xFFFFFF, 0));
      case .POWER;
        r := 13 * u;
        cy := gy + 17 * u;
        draw_shape(.ROUND_RECT, .{cx - r, cy - r, 2 * r, 2 * r}, .{fill = rgb(0xF2797F), fill_bottom = rgb(0xC9343E), radius = r, border = 1 * u, border_color = rgb(0x8A1E26)});
        ring := 7 * u;
        draw_circle(cx, cy + 1 * u, ring, TRANSPARENT, border = 2.2 * u, border_color = rgb(0xFFFFFF));
        draw_rect(.{cx - 3 * u, cy - ring - 1 * u, 6 * u, 6 * u}, rgb(0xE65C64));
        draw_rect(.{cx - 1.1 * u, cy - ring - 1.5 * u, 2.2 * u, 8 * u}, rgb(0xFFFFFF), 1.1 * u);
    }
}

// The shortcut arrow in an icon's corner.
draw_shortcut_arrow :: (x: float, y: float, s: float) {
    S := ui_scale();
    r := Rect.{x, y, s, s};
    draw_rect(r, rgb(0xFFFFFF), 1 * S, border = 1 * S, border_color = Desk.ink);
    cx, cy := rect_center(r);
    k := s / 11;
    draw_shape(.TRIANGLE, .{cx - 1 * k, cy - 4.5 * k, 5 * k, 5 * k}, .{fill = Desk.ink, rotation = -PI * 0.75});
    draw_shape(.ROUND_RECT, .{cx - 3.5 * k, cy - 0.25 * k, 5.5 * k, 1.5 * k}, .{fill = Desk.ink, rotation = -PI / 4});
}

// --- The taskbar ---

// Along the bottom: the start button, a button for the launcher's window,
// the footer's line (draw_footer), and the tray with the clock (its heart
// beats while the game runs). Drawn over the windows, as a taskbar is.
draw_desk_taskbar :: (area: Rect) {
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    line := max(1.0, floor(S));
    live := desk_interactive();
    bar := Rect.{area.x, H - TASKBAR_H * S, area.w, TASKBAR_H * S};
    draw_rect(bar, rgb(0xF0F4F8, 0.97), fill_bottom = rgb(0xD0DAE3, 0.97));
    draw_rect(.{bar.x, bar.y, bar.w, line}, Desk.shade);
    draw_rect(.{bar.x, bar.y + line, bar.w, line}, rgb(0xFFFFFF));

    // Start.
    start := Rect.{STRIP_WIDTH * S + 5 * S, bar.y + 5 * S, 86 * S, bar.h - 9 * S};
    desk.start_button = start;
    clicked, a := interact(hash_id("desk-start"), ifx live then start else Rect.{}, focusable = false);
    if clicked { desk.start_open = !desk.start_open; if desk.start_open  desk.start_anim = 0; }
    down := desk.start_open || a.press.value > 0.5;
    draw_bevel(start, sunken = down);
    push := ifx down then 1 * S else 0.0;
    draw_heart_small(start.x + 15 * S + push, start.y + start.h / 2 + push, 6.5 * S, rgb(0xE8445E));
    start_style := Text_Style.{font = .HEAVY, size = 14 * S, color = Desk.ink};
    draw_text("start", start.x + 27 * S + push, start.y + (start.h - text_line_height(start_style)) / 2 + push, start_style);

    // A button for each window: pressed in while it's the active one. The
    // launcher's has its name (unless the window is narrow); the others
    // only their icon, with the name as a tooltip.
    x := start.x + start.w + 6 * S;
    top := desk_top();
    task_button :: (w: Win, r: Rect, kind: Icon_Kind, title: string, with_label: bool) #expand {
        d := dwin(w);
        d.task = r;
        if w == .LAUNCHER  dwin(.CHAT).task = r;
        active := app.mode == .NATIVE && desk_visible(w) && (top == w || (w == .LAUNCHER && top == .CHAT));
        clicked, a := interact(hash_id(title, hash_id("desk-task")), ifx `live then r else Rect.{}, focusable = false);
        if clicked  desk_task_click(w);
        down := active || a.press.value > 0.5;
        draw_bevel(r, sunken = down, face = ifx active then rgb(0xF4F7FA) else Desk.face);
        if with_label {
            draw_icon_glyph(kind, r.x + 14 * `S, r.y + (r.h - 16 * `S) / 2, 16 * `S);
            style := Text_Style.{font = ifx active then .HEAVY else .BOLD, size = 12.5 * `S, color = Desk.ink};
            draw_text(ellipsize_middle(title, r.w - 34 * `S, style), r.x + 26 * `S, r.y + (r.h - text_line_height(style)) / 2, style);
        } else {
            draw_icon_glyph(kind, r.x + r.w / 2, r.y + (r.h - 16 * `S) / 2, 16 * `S);
            if a.hover.value > 0.5 { desk.tip = title; desk.tip_x = r.x; desk.tip_y = r.y - 30 * `S; }
        }
    }
    compact := desk_compact();
    task_button(.LAUNCHER, .{x, start.y, ifx compact then start.h + 8 * S else 150 * S, start.h}, .APP, "ときめき.exe", !compact);
    x += dwin(.LAUNCHER).task.w + 4 * S;
    for w: APP_WINDOWS {
        if !dwin(w).open  continue;
        kind := ifx w == .LETTER then Icon_Kind.MAIL else ifx w == .PHOTO then Icon_Kind.IMAGE else .TEXT;
        task_button(w, .{x, start.y, start.h + 8 * S, start.h}, kind, desk_app_title(w), false);
        x += start.h + 8 * S + 4 * S;
    }
    desk.footer_left = x + 6 * S;

    // The clock (the real one), with the date when hovered.
    clock_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    now := to_calendar(current_time_consensus(), .LOCAL);
    clock := tprint("%:%", now.hour, formatInt(now.minute, minimum_digits = 2));
    tray := Rect.{W - 74 * S, bar.y + 6 * S, 68 * S, bar.h - 11 * S};
    draw_bevel(tray, sunken = true, face = rgb(0xE4EAF0));
    // The tray's one icon: a heart, beating while the game runs.
    beat := ifx nat.play && !reduced_motion then 1 + 0.25 * max(0.0, sin(ui.time * 6)) else 1.0;
    draw_heart_small(tray.x + 12 * S, tray.y + tray.h / 2, 4.5 * S * beat, ifx nat.play then rgb(0xE8445E) else Desk.pink);
    tw := text_width(clock, clock_style);
    draw_text(clock, tray.x + tray.w - tw - 8 * S, tray.y + (tray.h - text_line_height(clock_style)) / 2, clock_style);
    _, clock_anim := interact(hash_id("desk-clock"), ifx live then tray else Rect.{}, focusable = false);
    if clock_anim.hover.value > 0.5 {
        DAYS :: string.["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
        MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
        desk.tip = tprint("%, % %, %", DAYS[now.day_of_week_starting_at_0], MONTHS[now.month_starting_at_0], now.day_of_month_starting_at_0 + 1, now.year);
        if nat.play  desk.tip = tprint("Tokimeki Memorial is running  ·  %", desk.tip);
        desk.tip_x = W - 8 * S;
        desk.tip_y = bar.y - 30 * S;
    }
}

// The footer line's right end on the PC side: before the clock.
desk_footer_right :: () -> float { return window_w - 84 * ui_scale(); }

// A narrow window: the taskbar's button shows only its icon, and the
// footer leaves out the patch's id.
desk_compact :: () -> bool { return window_w / ui_scale() < 900; }

// --- On top of everything: the start menu, the tooltip, the zoom ---

Start_Item :: struct { label: string; kind: Icon_Kind; action: Desk_Action; enabled := true; }

draw_desk_overlay :: () {
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    dt := ui.dt;

    // Windows 95's minimize: outlines flying between the window and its button.
    if desk.zoom_t < 1 {
        desk.zoom_t = min(1.0, desk.zoom_t + dt / 0.24);
        for k: 0..2 {
            e := ease_in_out(clamp(desk.zoom_t * 1.3 - k * 0.15, 0, 1));
            r := lerp_rect(desk.zoom_from, desk.zoom_to, e);
            draw_rect(r, TRANSPARENT, 2 * S, border = 2 * S, border_color = rgb(0x1C2A3A, 0.7 - k * 0.2));
        }
    }

    if desk.start_open && desk_interactive()  draw_start_menu();
    else desk.last_menu = .{};

    if desk.tip.count {
        style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink};
        w := text_width(desk.tip, style) + 14 * S;
        h := text_line_height(style) + 8 * S;
        x := clamp(desk.tip_x, 4 * S, W - w - 4 * S);
        if desk.tip_x > W - 20 * S  x = W - w - 6 * S;
        y := clamp(desk.tip_y, CAPTION_HEIGHT * S, H - h - 4 * S);
        r := Rect.{x, y, w, h};
        draw_shadow(r, 0, 4 * S, rgb(0x05303D, 0.3), 2 * S);
        draw_rect(r, Desk.tooltip, 0, border = 1 * S, border_color = Desk.ink);
        draw_text(desk.tip, r.x + 7 * S, r.y + 4 * S, style);
    }
}

draw_start_menu :: () {
    S := ui_scale();
    H := cast(float) window_h;
    desk.start_anim = min(1.0, desk.start_anim + ui.dt / (ifx reduced_motion then 0.01 else 0.16));
    e := ease_out_cubic(desk.start_anim);

    built := nat.has_check && nat.state == .CURRENT;
    busy := native_busy();
    items: [..] Start_Item;
    items.allocator = temp;
    array_add(*items, .{"Play Tokimeki Memorial", .APP, .PLAY, built && !busy});
    array_add(*items, .{ifx built then "Rebuild the PC version" else "Build the PC version", .FOLDER, ifx built then Desk_Action.REBUILD else .BUILD, nat.has_check && !busy});
    array_add(*items, .{"Choose a disc...", .CDROM, .DISC, !busy});
    array_add(*items, .{"Import memory card...", .CARD, .CARD, !nat.dialog_task && !app.dialog_task});
    array_add(*items, .{"Saves folder", .FOLDER_TEAL, .SAVES, true});
    array_add(*items, .{"Notepad", .TEXT, .NOTEPAD, true});
    array_add(*items, .{"", .APP, .NONE, false});
    array_add(*items, .{"English disc patcher", .DISC, .PATCHER, true});
    array_add(*items, .{"Project page", .WEB, .WEB, true});
    array_add(*items, .{"", .APP, .NONE, false});
    array_add(*items, .{"Shut Down", .POWER, .SHUT_DOWN, true});

    item_h := 32 * S;
    sep_h := 9 * S;
    banner_w := 28 * S;
    w := 250 * S;
    h := 6 * S;
    for items  h += ifx it.action == .NONE then sep_h else item_h;
    bottom := H - TASKBAR_H * S + 2 * S;
    menu := Rect.{desk.start_button.x - 1 * S, bottom - h + (1 - e) * h, w, h};
    desk.last_menu = menu;

    push_clip(.{0, 0, xx window_w, bottom - 2 * S});
    draw_shadow(menu, 0, 10 * S, rgb(0x05303D, 0.35), 3 * S);
    draw_bevel(menu, face = Desk.face);
    // The banner down the side, its name reading upwards.
    banner := Rect.{menu.x + 3 * S, menu.y + 3 * S, banner_w, menu.h - 6 * S};
    draw_rect(banner, rgb(0x1A66A8), fill_bottom = rgb(0xE8558F));
    draw_rect(.{banner.x + banner.w * 0.5, banner.y, banner.w * 0.5, banner.h}, rgb(0xFFFFFF, 0.08));
    name := Text_Style.{font = .HEAVY, size = 15 * S, color = rgb(0xFFFFFF), tracking = 1 * S};
    label := "ときめき OS";
    lw := text_width(label, name);
    draw_text_rotated(label, banner.x + banner.w / 2, banner.y + banner.h - lw / 2 - 10 * S, name, -PI / 2);

    y := menu.y + 3 * S;
    x := banner.x + banner.w + 2 * S;
    iw := menu.x + menu.w - 3 * S - x;
    m_x, m_y := input.mouse_x, input.mouse_y;
    for items {
        if it.action == .NONE {
            draw_etched(x + 4 * S, x + iw - 4 * S, y + sep_h / 2 - 1 * S);
            y += sep_h;
            continue;
        }
        r := Rect.{x, y, iw, item_h};
        hovered := e > 0.99 && contains(r, m_x, m_y);
        if hovered && it.enabled  draw_rect(r, Desk.aqua_dark, 0, fill_bottom = rgb(0x2C8FD6));
        draw_icon_glyph(it.kind, r.x + 18 * S, r.y + (r.h - 22 * S) / 2, 22 * S);
        style := Text_Style.{font = .BOLD, size = 13.5 * S, color = ifx !it.enabled then Desk.ink_dim else ifx hovered then rgb(0xFFFFFF) else Desk.ink};
        draw_text(it.label, r.x + 38 * S, r.y + (r.h - text_line_height(style)) / 2, style);
        if hovered && it.enabled && input.mouse_released {
            desk.start_open = false;
            desk_do(it.action, desk.start_button);
        }
        y += item_h;
    }
    // A click anywhere else closes it (and does nothing else).
    if input.mouse_pressed && !contains(menu, m_x, m_y) && !contains(desk.start_button, m_x, m_y)  desk.start_open = false;
}

// --- Frames ---

// A Windows 95 bevel: light along the top and left, dark along the bottom
// and right (the other way round when sunken).
draw_bevel :: (r: Rect, sunken := false, face := Desk.face) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_rect(r, face);
    light := rgb(0xFFFFFF);
    lo := Desk.shade;
    outer := Desk.dark;
    if sunken {
        draw_rect(.{r.x, r.y, r.w, line}, outer);
        draw_rect(.{r.x, r.y, line, r.h}, outer);
        draw_rect(.{r.x + line, r.y + line, r.w - 2 * line, line}, lo);
        draw_rect(.{r.x + line, r.y + line, line, r.h - 2 * line}, lo);
        draw_rect(.{r.x, r.y + r.h - line, r.w, line}, light);
        draw_rect(.{r.x + r.w - line, r.y, line, r.h}, light);
        return;
    }
    draw_rect(.{r.x, r.y, r.w, line}, light);
    draw_rect(.{r.x, r.y, line, r.h}, light);
    draw_rect(.{r.x, r.y + r.h - line, r.w, line}, outer);
    draw_rect(.{r.x + r.w - line, r.y, line, r.h}, outer);
    draw_rect(.{r.x + line, r.y + r.h - 2 * line, r.w - 2 * line, line}, lo);
    draw_rect(.{r.x + r.w - 2 * line, r.y + line, line, r.h - 2 * line}, lo);
}

// A white field sunk into the frame (Windows 95's list and text boxes).
draw_field :: (r: Rect, fill := Desk.paper) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_rect(r, fill);
    draw_rect(.{r.x, r.y, r.w, line}, Desk.shade);
    draw_rect(.{r.x, r.y, line, r.h}, Desk.shade);
    draw_rect(.{r.x + line, r.y + line, r.w - 2 * line, line}, Desk.dark);
    draw_rect(.{r.x + line, r.y + line, line, r.h - 2 * line}, Desk.dark);
    draw_rect(.{r.x, r.y + r.h - line, r.w, line}, rgb(0xFFFFFF));
    draw_rect(.{r.x + r.w - line, r.y, line, r.h}, rgb(0xFFFFFF));
}

// Aqua's gel: the colour deepest under a bright gloss along the top,
// lighter towards the bottom, with a soft glow (the caustic) low inside.
draw_gel :: (r: Rect, radius: float, top: Color, bottom: Color, edge: Color, glow := 1.0) {
    S := ui_scale();
    draw_rect(r, top, radius, fill_bottom = bottom, border = 1 * S, border_color = edge);
    draw_shape(.ROUND_RECT, .{r.x + r.w * 0.1, r.y + r.h * 0.55, r.w * 0.8, r.h * 0.38},
               .{fill = rgb(0xFFFFFF, 0.28 * glow), radius = r.h * 0.19, softness = r.h * 0.22});
    gloss_r := min(radius, r.h * 0.24);
    inset_x := max(radius * 0.45, 2 * S);
    gloss := Rect.{r.x + inset_x, r.y + 1.5 * S, r.w - 2 * inset_x, r.h * 0.46};
    draw_rect(gloss, rgb(0xFFFFFF, 0.82), gloss_r, fill_bottom = rgb(0xFFFFFF, 0.12));
}

Title_Button :: enum s8 { NONE :: -1; CLOSE :: 0; MAXIMIZE; MINIMIZE; }

// A window: a bevelled frame, a gel title bar (blue when it's the active
// window) with the app's heart, its title and three square buttons, white
// pinstriped paper, and a status bar with two sunken panels. The title bar
// moves the window (`drag`). Returns its content rect (its height is the
// window's minus the insets) and the title button clicked.
draw_desk_window :: (card: Rect, title: string, status: string, status_right: string, active: bool, id: string, drag: *Desk_Offset, maximized: *bool = null) -> Rect, Title_Button {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_shadow(card, 8 * S, 22 * S, rgb(0x05303D, 0.42), 10 * S);
    draw_rect(card, Desk.face, 6 * S, border = line, border_color = rgb(0x2B5568, 0.8));
    draw_rect(inset(card, line), TRANSPARENT, 5 * S, border = line, border_color = rgb(0xFFFFFF, 0.95));

    f := DESK_FRAME * S;
    bar := Rect.{card.x + f, card.y + f, card.w - 2 * f, DESK_TITLE * S};
    pressed := draw_title_gel(bar, title, active, id, drag, buttons = true, maximized = maximized);

    body := desk_body(card);
    draw_field(body);
    draw_shape(.SCANLINES, inset(body, 2 * line), .{fill = TRANSPARENT, border_color = Desk.stripe, p1 = 4 * S});

    sb := Rect.{card.x + f, card.y + card.h - f - DESK_STATUS * S, card.w - 2 * f, DESK_STATUS * S};
    right_w := ifx status_right.count then 120 * S else 0.0;
    gap := 3 * S;
    left := Rect.{sb.x, sb.y + 2 * S, sb.w - right_w - (ifx right_w > 0 then gap else 0.0), sb.h - 2 * S};
    style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    draw_bevel(left, sunken = true);
    draw_text(ellipsize_middle(status, left.w - 16 * S, style), left.x + 8 * S, left.y + (left.h - text_line_height(style)) / 2, style);
    if right_w > 0 {
        right := Rect.{left.x + left.w + gap, left.y, right_w, left.h};
        draw_bevel(right, sunken = true);
        draw_text(ellipsize_middle(status_right, right.w - 16 * S, style), right.x + 8 * S, right.y + (right.h - text_line_height(style)) / 2, style);
    }
    return .{card.x + DESK_SIDE * S, card.y + DESK_TOP * S, card.w - 2 * DESK_SIDE * S, card.h - (DESK_TOP + DESK_BOTTOM) * S}, pressed;
}

// The paper of a window (between its title bar and status bar).
desk_body :: (card: Rect) -> Rect {
    S := ui_scale();
    f := DESK_FRAME * S;
    top := f + DESK_TITLE * S + 2 * S;
    return .{card.x + f, card.y + top, card.w - 2 * f, card.h - top - f - DESK_STATUS * S - 2 * S};
}

draw_title_gel :: (bar: Rect, title: string, active: bool, id := "", drag: *Desk_Offset = null, buttons := false, maximized: *bool = null) -> Title_Button {
    S := ui_scale();
    if active  draw_gel(bar, 4 * S, rgb(0x3E97DE), rgb(0xA6DCF8), rgb(0x1E6AA8, 0.9));
    else       draw_gel(bar, 4 * S, rgb(0xA9B7C4), rgb(0xE1E8EE), rgb(0x8193A4, 0.9), glow = 0.6);
    // The app's icon: a heart on a little white badge.
    ic := bar.h / 2;
    draw_circle(bar.x + 6 * S + ic * 0.62, bar.y + ic, ic * 0.62, rgb(0xFFFFFF, 0.95), border = 1 * S, border_color = rgb(0x1E6AA8, 0.5));
    draw_heart_small(bar.x + 6 * S + ic * 0.62, bar.y + ic + 0.5 * S, ic * 0.36, rgb(0xE8445E));
    style := Text_Style.{font = .HEAVY, size = 13.5 * S * bar.h / (DESK_TITLE * S), color = rgb(0xFFFFFF)};
    shadow := style;
    shadow.color = ifx active then rgb(0x0B3E66, 0.55) else rgb(0x3A4856, 0.4);
    bw := bar.h - 10 * S;
    buttons_w := ifx buttons then 3 * bw + 2 * 2 * S + 8 * S else 0.0;
    text := ellipsize_middle(title, bar.w - 2 * ic - 14 * S - buttons_w, style);
    tx := bar.x + 2 * ic + 8 * S;
    ty := bar.y + (bar.h - text_line_height(style)) / 2;
    draw_text(text, tx + 1 * S, ty + 1 * S, shadow);
    draw_text(text, tx, ty, style);

    if drag || maximized  desk_title_drag(.{bar.x, bar.y, bar.w - buttons_w, bar.h}, hash_id(id, hash_id("desk-title")), drag, maximized);

    // Close, maximize, minimize: Windows 95's square buttons.
    result := Title_Button.NONE;
    if buttons  for k: 0..2 {
        r := Rect.{bar.x + bar.w - 5 * S - (k + 1) * bw - k * 2 * S, bar.y + 5 * S, bw, bar.h - 10 * S};
        clicked, a := interact(hash_id(tprint("%", k), hash_id(id, hash_id("desk-button"))), r, focusable = false);
        down := a.press.value > 0.5;
        draw_bevel(r, sunken = down);
        cx, cy := rect_center(r);
        if down { cx += 1 * S; cy += 1 * S; }
        g := r.h * 0.28;
        if k == 0      draw_shape(.CROSS, .{cx - g, cy - g, 2 * g, 2 * g}, .{fill = Desk.ink, p1 = 0.9 * S});
        else if k == 1 { draw_rect(.{cx - g, cy - g, 2 * g, 2 * g}, TRANSPARENT, border = 1 * S, border_color = Desk.ink); draw_rect(.{cx - g, cy - g, 2 * g, 2 * S}, Desk.ink); }
        else           draw_rect(.{cx - g, cy + g - 2 * S, g * 1.4, 2 * S}, Desk.ink);
        if clicked  result = cast(Title_Button) k;
    }
    return result;
}

// Dragging a title bar moves its window (`offset`; none while maximized);
// a double click maximizes it (`maximized`), or else the real window.
desk_title_drag :: (r: Rect, id: u64, offset: *Desk_Offset, maximized: *bool = null) {
    S := ui_scale();
    if !desk_interactive()  return;
    _, a := interact(id, r, focusable = false);
    if ui.active_id != id || !input.mouse_down  return;
    if input.mouse_pressed {
        if desk.title_click_id == id && ui.time - desk.title_click_time < 0.4 {
            desk.title_click_id = 0;
            ui.active_id = 0;   // no drag: the window changes size under the mouse
            if maximized  maximized.* = !maximized.*;
            else          window_toggle_maximize();
            return;
        }
        desk.title_click_id = id;
        desk.title_click_time = ui.time;
        if offset  desk.grab = .{input.mouse_x - offset.x * S, input.mouse_y - offset.y * S};
        return;
    }
    if !offset  return;
    offset.x = (input.mouse_x - desk.grab.x) / S;
    offset.y = (input.mouse_y - desk.grab.y) / S;
}

// A window laid out at `base`, moved by its offset and kept where its
// title bar can still be grabbed (the offset is corrected to match).
desk_place :: (base: Rect, offset: *Desk_Offset) -> Rect {
    S := ui_scale();
    a := desk_area();
    r := base;
    r.x = clamp(base.x + offset.x * S, a.x - r.w + 120 * S, a.x + a.w - 120 * S);
    r.y = clamp(base.y + offset.y * S, a.y, a.y + a.h - (DESK_TITLE + DESK_FRAME + 6) * S);
    offset.x = (r.x - base.x) / S;
    offset.y = (r.y - base.y) / S;
    return r;
}

// The PC side's windows: the launcher, its chat window, and the note with
// the version stuck on the desktop beside where the launcher opens. Each
// slides in from the right in turn (`since`, `dir`; see slide_in).
draw_native_windows :: (area: Rect, alpha: float, since: float, dir: float) {
    S := ui_scale();
    dt := ui.dt;
    caption := CAPTION_HEIGHT * S;
    footer_h := (TASKBAR_H + 6) * S;
    gap := 18 * S;
    card_w := min(area.w - 2 * 40 * S, CARD_MAX_WIDTH * S);
    show_note := area.w - card_w >= 2 * 100 * S;
    if show_note  card_w = min(card_w, area.w - 2 * 104 * S);

    distance := area.w * 0.6;
    card_dx, card_sa := slide_in(since, 0.04, dir, distance);
    inner_dx, inner_sa := slide_in(since, 0.16, dir, 110 * S);
    dlg_dx, dlg_sa := slide_in(since, 0.11, dir, distance);
    tag_dx, tag_sa := slide_in(since, 0.22, dir, distance * 0.6);

    dialogue_h := dialogue_height(card_w, nat.dialogue);
    spring_update(*nat.panel_height, dt, 220, 26);
    card_h := nat.panel_height.value + (DESK_TOP + DESK_BOTTOM) * S;
    stack_h := 10 * S + card_h + gap + dialogue_h;
    room := area.h - caption - footer_h;
    top := caption + max(8 * S, (room - stack_h) / 2) + 10 * S;
    if stack_h > room { top = caption + 4 * S; gap = 6 * S; }
    base := Rect.{area.x + (area.w - card_w) / 2, top, card_w, card_h};
    card := desk_place(base, *dwin(.LAUNCHER).offset);
    card.x += card_dx;
    card.y += intro.card_dy;
    // In a short window the chat tucks under the launcher's bottom edge.
    chat_y := min(base.y + card_h + gap, area.h - footer_h - dialogue_h);
    chat := desk_place(.{base.x, chat_y, card_w, dialogue_h}, *dwin(.CHAT).offset);
    chat.x += dlg_dx;
    chat.y += intro.dlg_dy;
    dwin(.LAUNCHER).home = card;
    dwin(.CHAT).home = chat;
    for w: APP_WINDOWS  if dwin(w).open  dwin(w).home = desk_app_rect(w);

    // The note is on the desktop: it stays when the windows move or minimize.
    if show_note {
        global_alpha = intro.tag_a * alpha * tag_sa;
        note_card := Rect.{base.x + tag_dx + intro.tag_dx, base.y, base.w, base.h};
        desk.note_rect = draw_desk_version_tag(note_card);
    }

    // The windows, back to front. The mouse belongs to the topmost one under
    // it (desk.owner): the others' widgets don't see it.
    front := desk_top();
    was_blocked := ui.blocked;
    for w: desk.order {
        if !desk_visible(w)  continue;
        ui.blocked = was_blocked || (desk.owner >= 0 && desk.owner != cast(s64) w);
        if w == {
          case .LAUNCHER; draw_launcher_window(card, alpha * card_sa, inner_dx, inner_sa, active = front == .LAUNCHER);
          case .CHAT;     draw_chat_window(chat, alpha * dlg_sa, active = front == .CHAT);
          case;
            r := dwin(w).home;
            r.x += card_dx;
            global_alpha = intro.card_a * alpha * card_sa;
            draw_app_window(w, r, active = front == w);
        }
    }
    ui.blocked = was_blocked;
    global_alpha = 1;
    ui.text_capture = notepad.focus && desk_visible(.NOTEPAD) && front == .NOTEPAD;
}

draw_launcher_window :: (card: Rect, alpha: float, inner_dx: float, inner_sa: float, active: bool) {
    S := ui_scale();
    card_a := intro.card_a * alpha;
    global_alpha = card_a;
    was_blocked := ui.blocked;
    right := tprint("% cores", processor_count());
    inner, pressed := draw_desk_window(card, tprint("ときめき.exe  -  %", native_tab_label()), native_status_text(), right, active, "main", *dwin(.LAUNCHER).offset);
    dwin(.LAUNCHER).rect = card;
    if pressed == {
      case .CLOSE;    set_mode(.SPLIT);
      case .MAXIMIZE; window_toggle_maximize();
      case .MINIMIZE; desk_minimize(.LAUNCHER);
    }

    // Content, sliding with the screen transition (and in after the window).
    transition := nat.transition;
    phase := ifx transition < 0.5 then transition * 2 else (transition - 0.5) * 2;
    content_alpha: float;
    offset: float;
    if transition >= 1 { content_alpha = 1; offset = 0; }
    else if transition < 0.5 { content_alpha = 1 - ease_in_out(phase); offset = -26 * S * ease_in_out(phase); }
    else { content_alpha = ease_out_cubic(phase); offset = 26 * S * (1 - ease_out_cubic(phase)); }
    if reduced_motion  offset = 0;
    content := Rect.{inner.x + offset + inner_dx, inner.y, inner.w, 0};

    ui.blocked = ui.blocked || transition < 0.5 || card_a * inner_sa < 0.9;
    global_alpha = content_alpha * card_a * inner_sa;
    used: float;
    {
        push_clip(inset(desk_body(card), 2 * S));
        used = native_screen(content);
    }
    if !active  ui.hand_target_set = false;   // the hand points only into the active window
    global_alpha = card_a;
    ui.blocked = was_blocked;
    nat.panel_height.target = used;
}

draw_chat_window :: (r: Rect, alpha: float, active: bool) {
    global_alpha = intro.dlg_a * alpha;
    draw_desk_chat(r, "Launcher", nat.dialogue, nat.dialogue_start, active);
    dwin(.CHAT).rect = r;
}

native_status_text :: () -> string {
    if nat.shown_screen == {
      case .SELECT;   return ifx nat.check_task then "Checking the disc..." else "Waiting for your game";
      case .BUILD;    return ifx nat.state == .OUT_OF_DATE then "game.dll: out of date" else "game.dll: not built yet";
      case .BUILDING; return ifx nat.build then tprint("Building... %1%2", cast(s64) (build_fraction(nat.build) * 100), "%") else "Building...";
      case .PLAY;     return "Ready";
      case .PLAYING;  return "Running";
      case .FAILED;   return "Error";
    }
    return "";
}

// The dialogue box as a little chat window: the speaker's name in pink,
// the line typing itself out, and a blinking text cursor.
draw_desk_chat :: (r: Rect, speaker_name: string, dialogue: string, start: float, active: bool) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_shadow(r, 8 * S, 18 * S, rgb(0x05303D, 0.4), 8 * S);
    draw_rect(r, Desk.face, 6 * S, border = line, border_color = rgb(0x2B5568, 0.8));
    draw_rect(inset(r, line), TRANSPARENT, 5 * S, border = line, border_color = rgb(0xFFFFFF, 0.95));
    f := DESK_FRAME * S;
    bar := Rect.{r.x + f, r.y + f, r.w - 2 * f, 22 * S};
    draw_title_gel(bar, tprint("Chat  -  %", speaker_name), active, "chat", *dwin(.CHAT).offset);
    body := Rect.{r.x + f, bar.y + bar.h + 2 * S, r.w - 2 * f, r.h - (bar.y + bar.h + 2 * S - r.y) - f};
    draw_field(body);
    draw_shape(.SCANLINES, inset(body, 2 * line), .{fill = TRANSPARENT, border_color = Desk.stripe, p1 = 4 * S});

    _, text_style := dialogue_styles();
    text_style.color = Desk.ink;
    y := body.y + 10 * S;
    tag_style := Text_Style.{font = .HEAVY, size = text_style.size, color = Desk.pink};
    draw_text(tprint("%:", speaker_name), body.x + 12 * S, y, tag_style);
    tx, text_w := dialogue_text_area(r.x, r.w);

    chars_per_second :: 55.0;
    elapsed := max(0.0, ui.time - max(start, 0.3));
    reveal := ifx reduced_motion then -1 else cast(s64) (elapsed * chars_per_second);
    lines := wrap_text(dialogue, text_w - 10 * S, text_style);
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
    if blink > 0  draw_rect(.{cursor_x + 3 * S, cursor_y + 2 * S, 1.6 * S, text_line_height(text_style) - 3 * S}, Desk.ink);
}

// The version, on a sticky note stuck to the desktop beside the window.
// Returns the note's rect.
draw_desk_version_tag :: (card: Rect) -> Rect {
    S := ui_scale();
    size := 68 * S;
    r := Rect.{card.x + card.w + 18 * S, card.y + 30 * S, size, size};
    angle := 0.07;
    cx, cy := rect_center(r);
    draw_shape(.ROUND_RECT, .{r.x + 2 * S, r.y + 5 * S, r.w, r.h}, .{fill = rgb(0x05303D, 0.28), radius = 2 * S, softness = 7 * S, rotation = angle});
    draw_shape(.ROUND_RECT, r, .{fill = rgb(0xFFF6A6), fill_bottom = rgb(0xFFE871), radius = 1.5 * S, rotation = angle});
    draw_shape(.ROUND_RECT, .{cx - 19 * S, r.y - 6 * S, 38 * S, 13 * S}, .{fill = rgb(0xFFB3D1, 0.8), radius = 1 * S, rotation = angle - 0.12});
    pen := rgb(0x2F3A86);
    at :: (dy: float) -> float, float #expand {
        return cx - sin(angle) * dy, cy + cos(angle) * dy;
    }
    x1, y1 := at(-13 * S);
    draw_text_rotated("ver.", x1, y1, Text_Style.{font = .HEAVY, size = 13 * S, color = pen}, angle);
    big := Text_Style.{font = .HEAVY, size = 17 * S, color = pen};
    if text_width(APP_VERSION, big) > size - 10 * S  big.size = 14 * S;
    x2, y2 := at(9 * S);
    draw_text_rotated(APP_VERSION, x2, y2, big, angle);
    hx, hy := at(24 * S);
    draw_heart_small(hx + 20 * S, hy, 4 * S, Desk.pink);
    return inset(r, -4 * S);
}

// --- Pieces of the PC side's screens ---

// A keyboard key (a beige 90s one) with its label, and what it does after
// it. Returns the width used.
draw_keycap :: (x: float, y: float, key: string, what: string) -> float {
    S := ui_scale();
    key_style := Text_Style.{font = .HEAVY, size = 12 * S, color = rgb(0x3A3226)};
    what_style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    kw := max(28 * S, text_width(key, key_style) + 16 * S);
    cap := Rect.{x, y, kw, 25 * S};
    draw_rect(.{cap.x, cap.y + 1 * S, cap.w, cap.h + 2 * S}, rgb(0x9C8E74), 4 * S);   // its sides
    draw_rect(cap, rgb(0xF4EEDF), 4 * S, fill_bottom = rgb(0xDCD1BA), border = 1 * S, border_color = rgb(0xB9AB8F));
    draw_label_centered(key, cap, key_style);
    ww := text_width(what, what_style);
    draw_text(what, x + kw + 7 * S, y + 3 * S, what_style);
    return kw + 7 * S + ww;
}

// A step's mark: a Windows 95 check box, ticked when done, and while the
// step runs Aqua's spinner instead.
Step_State :: enum u8 { TODO; RUNNING; DONE; }

draw_step_mark :: (cx: float, cy: float, state: Step_State, on_dark := false) {
    S := ui_scale();
    if state == .RUNNING {
        draw_spinner(cx, cy, 8 * S, ifx on_dark then rgb(0xFFFFFF) else Desk.ink);
        return;
    }
    box := Rect.{cx - 7.5 * S, cy - 7.5 * S, 15 * S, 15 * S};
    draw_field(box, rgb(0xFFFFFF));
    if state == .DONE  draw_shape(.CHECK, inset(box, 2.5 * S), .{fill = Desk.ink, p1 = 1.2 * S});
}

// Aqua's spinner: twelve spokes, the darkest one going round.
draw_spinner :: (cx: float, cy: float, r: float, color: Color) {
    S := ui_scale();
    turn := ifx reduced_motion then 0.0 else ui.time * 1.1;
    for k: 0..11 {
        a := k * TAU / 12;
        age := fraction(turn - k / 12.0);   // 0 = the leading spoke
        len := r * 0.55;
        mid := r - len / 2;
        draw_shape(.ROUND_RECT, .{cx + cos(a) * mid - len / 2, cy + sin(a) * mid - 1 * S, len, 2 * S},
                   .{fill = with_alpha(color, 0.15 + 0.85 * (1 - age)), radius = 1 * S, rotation = a});
    }
}

// Aqua's progress bar: a sunken pill with a blue gel bar in it, its
// diagonal stripes moving. Returns the height used.
draw_aqua_progress :: (r: Rect, progress: float) -> float {
    S := ui_scale();
    radius := r.h / 2;
    draw_rect(r, rgb(0xD2DDE7), radius, fill_bottom = rgb(0xF5F9FC), border = 1 * S, border_color = rgb(0x8EA2B4));
    draw_rect(.{r.x + 3 * S, r.y + 1.5 * S, r.w - 6 * S, r.h * 0.35}, rgb(0x5A7086, 0.16), r.h * 0.17, fill_bottom = rgb(0x5A7086, 0));
    fill := Rect.{r.x, r.y, max(r.h, r.w * clamp(progress, 0, 1)), r.h};
    draw_shape(.STRIPES, fill, .{fill = rgb(0x2F8ADB), fill_bottom = rgb(0x9CD4FA), border_color = rgb(0xFFFFFF, 0.32),
                                 radius = radius, p1 = 16 * S, p2 = ifx reduced_motion then 0.0 else 1.0});
    gloss := Rect.{fill.x + radius * 0.5, fill.y + 1.5 * S, fill.w - radius, r.h * 0.44};
    if gloss.w > 2 * S  draw_rect(gloss, rgb(0xFFFFFF, 0.75), gloss.h / 2, fill_bottom = rgb(0xFFFFFF, 0.1));
    draw_rect(fill, TRANSPARENT, radius, border = 1 * S, border_color = rgb(0x1F6FB3, 0.85));
    return r.h;
}

// A heartbeat line across `r`, scrolling, on a little dark monitor.
draw_heartbeat :: (r: Rect) {
    S := ui_scale();
    draw_field(r, rgb(0x0D2633));
    inner := inset(r, 2 * S);
    {
        push_clip(inner);
        step := 14 * S;
        x := inner.x + step;
        while x < inner.x + inner.w { draw_rect(.{x, inner.y, 1 * S, inner.h}, rgb(0x7DE8FF, 0.10)); x += step; }
        y := inner.y + step / 2;
        while y < inner.y + inner.h { draw_rect(.{inner.x, y, inner.w, 1 * S}, rgb(0x7DE8FF, 0.10)); y += step; }
        draw_shape(.SCANLINES, inner, .{fill = TRANSPARENT, border_color = rgb(0x000000, 0.25), p1 = 3 * S});
    }
    trace := inset(r, 10 * S);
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
    mid := trace.y + trace.h * 0.62;
    amp := trace.h * 0.55;
    steps := 90;
    prev_x, prev_y: float;
    for k: 0..steps {
        f := cast(float) k / steps;
        x := trace.x + f * trace.w;
        y := mid - beat(f * beats - t * 1.1) * amp;
        if k > 0 {
            dx := x - prev_x;
            dy := y - prev_y;
            len := sqrt(dx * dx + dy * dy);
            fade := smoothstep(0.0, 0.12, f) * (1 - smoothstep(0.88, 1.0, f));
            seg := Rect.{(prev_x + x) / 2 - len / 2 - 0.5 * S, (prev_y + y) / 2 - 1.3 * S, len + 1 * S, 2.6 * S};
            draw_shape(.ROUND_RECT, seg, .{fill = with_alpha(Desk.heart, 0.95 * fade), radius = 1.3 * S, rotation = atan2(dy, dx)});
            glow := inset(seg, -3 * S);
            draw_shape(.ROUND_RECT, glow, .{fill = with_alpha(Desk.heart, 0.18 * fade), radius = 4 * S, softness = 4 * S, rotation = atan2(dy, dx)});
        }
        prev_x = x;
        prev_y = y;
    }
}

// A small heading in the windows' blue, letter-spaced, with an etched line
// after it to `right` (Windows 95's group boxes).
desk_heading :: (text: string, x: float, y: float, right: float = -1) {
    S := ui_scale();
    style := Text_Style.{font = .HEAVY, size = 11.5 * S, color = Desk.aqua_dark, tracking = 1.6 * S};
    w := draw_text(text, x, y, style);
    if right > x + w + 20 * S  draw_etched(x + w + 10 * S, right, y + text_line_height(style) / 2);
}

draw_etched :: (x0: float, x1: float, y: float) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_rect(.{x0, y, x1 - x0, line}, rgb(0xB4C1CD));
    draw_rect(.{x0, y + line, x1 - x0, line}, rgb(0xFFFFFF));
}
