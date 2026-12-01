// The PC side's desktop at work (its look is desk.jai): the windows and
// their order, the icons (desk_files.jai has what they are), the taskbar,
// the keyboard, and what each action does. Menus are desk_menu.jai; the
// windows other than the launcher's are desk_apps.jai.

Desk_Offset :: struct { x, y: float; }

// Where an icon sits, in logical pixels: its cell's center from the left
// (or the right) edge, and its top from the top (or the taskbar).
Icon_Place :: struct { x, y: float; right, bottom: bool; set: bool; }

ICON_CELL_W :: 78.0;
ICON_CELL_H :: 74.0;   // the glyph and two lines of label

Win_Kind :: enum u8 { LAUNCHER; CHAT; LETTER; PHOTO; NOTEPAD; PROPERTIES; TRASH; DISPLAY; MESSAGE; MUSIC; }

Msg_Kind :: enum u8 { NONE; ERROR; EMPTY_TRASH; DELETE_FOR_GOOD; SHUT_DOWN; SAVE_CHANGES; SAVE_ON_EXIT; }

Answer :: enum u8 { CANCEL; YES; NO; }

Desk_Win :: struct {
    id:        s64;
    kind:      Win_Kind;
    item:      s64;            // the desktop item it shows (by uid): a note, a Properties sheet
    minimized: bool;           // the chat goes with the launcher
    maximized: bool;           // fills the desktop (the launcher maximizes the real window instead)
    closed:    bool;           // let go of at the next frame's start
    offset:    Desk_Offset;    // moved by its title bar (logical pixels)
    frame:     Rect;           // logical, from the desktop's corner: where it was put
    rect:      Rect;           // this frame (zero when not drawn)
    last:      Rect;           // last frame's, for hit tests made before the windows are drawn
    home:      Rect;           // where it is, even while minimized
    task:      Rect;           // its taskbar button

    edit:      Text_Edit;      // the notepad's text
    scroll:    float;
    grab:      float;          // the scrollbar's thumb, grabbed here
    scroll_line, scroll_column: s64;   // the caret's, for the status bar
    modified:  bool;           // the note has changes not saved yet (Save, Ctrl+S)
    save:      *Settings_Task;

    selected:  s64;            // the Trash window's selected item (uid)

    msg:       Msg_Kind;       // a message box: what it asks, and about what
    msg_title: string;         // heap
    msg_text:  string;         // heap
    msg_target: s64;

    opened_at: float;          // the frame it opened in: that frame's keys (the Enter that opened it) aren't its

    display:   Display_Settings;   // Display Properties: the settings being tried
}

desk: struct {
    open:          float;          // how far the PC side is open (0..1), for the footer

    wins:          [..] *Desk_Win; // back to front
    next_id:       s64 = 1;
    launcher:      *Desk_Win;
    chat:          *Desk_Win;
    owner:         s64;            // the window under the mouse (the topmost), 0 for none
    focus:         s64 = -1;       // the window with the keyboard; 0 = the desktop
    modal:         s64;            // a message box: it alone takes the mouse and the keyboard
    flash_until:   float;          // a click outside the message box makes it flash

    // The icons.
    pressed_item:  s64;
    dragging:      bool;
    drag_last:     Desk_Offset;
    press_at:      Desk_Offset;
    drop_trash:    bool;           // dragging over the Trash
    last_click_item: s64;
    last_click_time: float;
    hover_item:    s64;
    hover_since:   float;
    band:          bool;           // selecting with a rubber band
    band_from:     Desk_Offset;
    renaming:      s64;            // the note whose name is being edited
    rename:        Text_Edit;
    rename_box:    Rect;

    tip:           string;         // temporary: this frame's tooltip
    tip_x, tip_y:  float;

    start_button:  Rect;
    title_click_time: float;
    title_click_id: u64;
    grab:          Desk_Offset;    // where a title bar was grabbed (physical pixels)

    // Windows 95's zoom: outlines flying between a window and its button
    // (or the icon it was opened from). `zoom_in`: the window appears at the end.
    zoom_t:        float = 1;
    zoom_from:     Rect;
    zoom_to:       Rect;
    zoom_win:      s64;
    zoom_in:       bool;

    footer_left:   float;          // where the footer line may start (after the taskbar's buttons)
    note_rect, last_note: Rect;
    cascade_launcher: bool;        // Cascade Windows: put the launcher and the chat in the cascade too
}

desk_interactive :: () -> bool { return app.mode == .NATIVE && app.split_fade < 0.01; }

// The area icons may be in.
desk_area :: () -> Rect {
    S := ui_scale();
    caption := CAPTION_HEIGHT * S;
    return .{STRIP_WIDTH * S, caption, window_w - STRIP_WIDTH * S, window_h - caption - TASKBAR_H * S};
}

// A narrow window: the footer leaves out the patch's id.
desk_compact :: () -> bool { return window_w / ui_scale() < 900; }

// The footer line's right end on the PC side: before the clock.
desk_footer_right :: () -> float { return window_w - 84 * ui_scale(); }

// --- Windows ---

desk_find :: (id: s64) -> *Desk_Win {
    if id <= 0  return null;
    for desk.wins  if it.id == id && !it.closed  return it;
    return null;
}

desk_find_kind :: (kind: Win_Kind, item := -1) -> *Desk_Win {
    for desk.wins  if it.kind == kind && !it.closed && (item < 0 || it.item == item)  return it;
    return null;
}

DEFAULT_SIZES :: struct { kind: Win_Kind; w, h: float; }.[
    .{.LETTER, 440, 440}, .{.PHOTO, 540, 450}, .{.NOTEPAD, 480, 380}, .{.PROPERTIES, 360, 430},
    .{.TRASH, 500, 360}, .{.DISPLAY, 470, 500}, .{.MESSAGE, 400, 190}, .{.MUSIC, 480, 460},
];

desk_new_window :: (kind: Win_Kind, item := 0) -> *Desk_Win {
    S := ui_scale();
    w := New(Desk_Win);
    w.id = desk.next_id;
    desk.next_id += 1;
    w.kind = kind;
    w.item = item;
    w.edit.multiline = true;
    w.opened_at = ui.time;
    size_w, size_h := 400.0, 300.0;
    for DEFAULT_SIZES  if it.kind == kind { size_w = it.w; size_h = it.h; }
    // Cascaded from the middle, each new one a step down and right.
    a := desk_area();
    step := 0;
    for desk.wins  if !it.closed && it.kind != .LAUNCHER && it.kind != .CHAT && it.kind != .MESSAGE  step += 1;
    step %= 6;
    aw, ah := a.w / S, a.h / S;
    size_w = min(size_w, aw - 20);
    size_h = min(size_h, ah - 10);
    shift := (step - 2) * 26.0;
    if kind == .MESSAGE  shift = 0;
    w.frame = .{clamp((aw - size_w) / 2 + shift, 0, aw - size_w), clamp((ah - size_h) / 2 + shift - 10, 0, ah - size_h), size_w, size_h};
    array_add(*desk.wins, w);
    desk.focus = w.id;
    return w;
}

desk_free_window :: (w: *Desk_Win) {
    te_free(*w.edit);
    free(w.msg_title);
    free(w.msg_text);
    free(w);
}

desk_visible :: (w: *Desk_Win) -> bool {
    if !w || w.closed  return false;
    if w.kind == .CHAT  return desk_visible(desk.launcher);
    if w.minimized  return false;
    if desk.zoom_t < 1 && desk.zoom_in && desk.zoom_win == w.id  return false;
    return true;
}

// The topmost window shown (the active one).
desk_top :: () -> *Desk_Win {
    top: *Desk_Win;
    for desk.wins  if desk_visible(it)  top = it;
    return top;
}

desk_raise :: (w: *Desk_Win) {
    array_ordered_remove_by_value(*desk.wins, w);
    array_add(*desk.wins, w);
    // A message box stays in front of everything.
    modal := desk_find(desk.modal);
    if modal && modal != w { array_ordered_remove_by_value(*desk.wins, modal); array_add(*desk.wins, modal); }
}

desk_window_under :: (x: float, y: float) -> *Desk_Win {
    under: *Desk_Win;
    for desk.wins  if desk_visible(it) && contains(it.last, x, y)  under = it;
    return under;
}

desk_zoom :: (w: *Desk_Win, from: Rect, to: Rect, zoom_in: bool) {
    desk.zoom_win = w.id;
    desk.zoom_from = from;
    desk.zoom_to = to;
    desk.zoom_in = zoom_in;
    desk.zoom_t = ifx reduced_motion || from.w <= 0 || to.w <= 0 then 1.0 else 0.0;
}

desk_minimize :: (w: *Desk_Win) {
    if w.kind == .CHAT  w = desk.launcher;
    if w.minimized || w.kind == .MESSAGE  return;
    w.minimized = true;
    desk_zoom(w, w.home, w.task, false);
    if desk.focus == w.id  desk.focus = -1;
}

desk_restore :: (w: *Desk_Win) {
    if w.kind == .CHAT  w = desk.launcher;
    if !w.minimized  return;
    w.minimized = false;
    desk_raise(w);
    desk_zoom(w, w.task, w.home, true);
    desk.focus = w.id;
}

desk_toggle_maximize :: (w: *Desk_Win) {
    if w.kind == .LAUNCHER { window_toggle_maximize(); return; }
    if w.kind == .CHAT || w.kind == .MESSAGE  return;
    w.maximized = !w.maximized;
}

desk_close :: (w: *Desk_Win) {
    if w.kind == .LAUNCHER { set_mode(.SPLIT); return; }
    if w.kind == .CHAT  return;
    if w.kind == .MUSIC  music_window_closed();
    if w.kind == .NOTEPAD {
        notepad_wait(w);
        if w.edit.changed { w.edit.changed = false; w.modified = true; }
        if w.modified {
            // As Notepad asks.
            it := find_item(w.item);
            desk_raise(w);
            desk_message(.SAVE_CHANGES, "Notepad", tprint("The text in \"%\" has changed.\n\nDo you want to save the changes?", ifx it then it.name else "Untitled"), w.id);
            return;
        }
    }
    w.closed = true;
    if desk.modal == w.id  desk.modal = 0;
    if desk.focus == w.id  desk.focus = -1;
}

// Opens one of the desktop's windows (or brings it forward), zooming out of `from`.
desk_open_window :: (kind: Win_Kind, item := 0, from := Rect.{}) -> *Desk_Win {
    w := desk_find_kind(kind, ifx kind == .NOTEPAD || kind == .PROPERTIES then item else -1);
    if w {
        if w.minimized  desk_restore(w);
        else { desk_raise(w); desk.focus = w.id; }
        return w;
    }
    w = desk_new_window(kind, item);
    w.home = desk_app_rect(w);
    desk_zoom(w, from, w.home, true);
    if kind == .NOTEPAD {
        it := find_item(item);
        if it { text := note_read(it); te_set(*w.edit, text); if files.folder.count  free(text); }
        te_select(*w.edit, 0, 0);
    }
    if kind == .DISPLAY  w.display = files.display;
    return w;
}

// A taskbar button clicked: restore its window, raise it, or (when it's
// already the active one) minimize it, as Windows 95 does.
desk_task_click :: (w: *Desk_Win) {
    top := desk_top();
    if w.minimized  desk_restore(w);
    else if top == w || (w == desk.launcher && top == desk.chat)  desk_minimize(w);
    else { desk_raise(w); desk.focus = w.id; }
}

// The windows showing a desktop item, closed: it's gone (deleted for good,
// or deleted outside). Unsaved changes go with it, as they would.
close_item_windows :: (uid: s64) {
    for desk.wins  if it.item == uid && !it.closed && (it.kind == .NOTEPAD || it.kind == .PROPERTIES) {
        if it.kind == .NOTEPAD  notepad_wait(it);
        it.closed = true;
    }
}

// Before an item's file is renamed or moved: its saves still being written finish first.
flush_item_windows :: (uid: s64) {
    for desk.wins  if it.item == uid && it.kind == .NOTEPAD && !it.closed  notepad_wait(it);
}

// Closing the app (its close button, Alt+F4, the taskbar, Shut Down):
// notes with unsaved changes are asked about first. Returns true when it
// may close now.
app_request_close :: () -> bool {
    unsaved := 0;
    for desk.wins  if it.kind == .NOTEPAD && !it.closed {
        if it.edit.changed { it.edit.changed = false; it.modified = true; }
        if it.modified  unsaved += 1;
    }
    if !unsaved  return true;
    asking := desk_find(desk.modal);
    if asking && asking.msg == .SAVE_ON_EXIT { desk_raise(asking); return false; }
    if window_minimized  window_restore();
    set_mode(.NATIVE);
    desk_message(.SAVE_ON_EXIT, "Notepad", tprint("% note% unsaved changes.\n\nSave before closing?",
                 unsaved, ifx unsaved == 1 then " has" else "s have"));
    return false;
}

// A Windows 95 message box. It's modal: nothing else takes the mouse or
// the keyboard until it's answered.
desk_message :: (kind: Msg_Kind, title: string, text: string, target := 0) {
    w := desk_new_window(.MESSAGE);
    w.msg = kind;
    w.msg_title = copy_string(title);
    w.msg_text = copy_string(text);
    w.msg_target = target;
    desk.modal = w.id;
    w.home = desk_app_rect(w);
}

// Where a window opened from the desktop is: where it was put, moved by its
// title bar; or the whole desktop when maximized.
desk_app_rect :: (w: *Desk_Win) -> Rect {
    S := ui_scale();
    a := desk_area();
    if w.maximized  return a;
    f := w.frame;
    if w.kind == .MESSAGE  f.h = message_height(w);
    base := Rect.{a.x + f.x * S, a.y + f.y * S, min(f.w * S, a.w), min(f.h * S, a.h)};
    return desk_place(base, *w.offset);
}

// Cascade Windows, Tile Windows, Minimize All Windows (the taskbar's menu).
desk_arrange_windows :: (tile: bool, vertical := false) {
    S := ui_scale();
    a := desk_area();
    list: [..] *Desk_Win;
    list.allocator = temp;
    for desk.wins  if !it.closed && it.kind != .LAUNCHER && it.kind != .CHAT && it.kind != .MESSAGE { it.minimized = false; it.maximized = false; array_add(*list, it); }
    aw, ah := a.w / S, a.h / S;
    if tile {
        n := list.count;
        if !n  return;
        for list {
            it.offset = .{};
            if vertical  it.frame = .{it_index * aw / n, 0, aw / n, ah};
            else         it.frame = .{0, it_index * ah / n, aw, ah / n};
        }
        return;
    }
    desk.launcher.minimized = false;
    desk.cascade_launcher = true;
    for list {
        k := it_index + 2;
        it.offset = .{};
        size_w, size_h := it.frame.w, it.frame.h;
        for d: DEFAULT_SIZES  if d.kind == it.kind { size_w = min(d.w, aw - 20); size_h = min(d.h, ah - 10); }
        it.frame = .{min(12 + k * 28.0, aw - size_w), min(8 + k * 28.0, ah - size_h), size_w, size_h};
        desk_raise(it);
    }
}

desk_minimize_all :: () {
    for desk.wins  if desk_visible(it) && it.kind != .CHAT && it.kind != .MESSAGE  { it.minimized = true; }
    desk.focus = 0;
}

desk_reset_for_open :: () {
    if desk.launcher  desk.launcher.minimized = false;
    desk.zoom_t = 1;
    menu_close();
}

// --- Each frame ---

// The start of a frame: closed windows go, last frame's windows become the
// hit-test shapes, the topmost one under the mouse owns it, and a click
// raises it and gives it the keyboard.
desk_begin_frame :: () {
    if !desk.launcher {
        desk.chat = desk_new_window(.CHAT);
        desk.launcher = desk_new_window(.LAUNCHER);   // in front
        desk.focus = desk.launcher.id;
    }
    files_load();
    files_poll();
    i := 0;
    while i < desk.wins.count {
        w := desk.wins[i];
        if w.closed && !w.save { array_ordered_remove_by_index(*desk.wins, i); desk_free_window(w); continue; }
        if w.save && task_finished(w.save) { free_settings_task(w.save); w.save = null; }
        i += 1;
    }
    for desk.wins { it.last = it.rect; it.rect = .{}; }
    desk.last_note = desk.note_rect;
    desk.note_rect = .{};
    desk.tip = "";
    for desk.wins  if it.kind == .NOTEPAD && !it.closed  notepad_poll(it);
    if !desk_interactive() {
        menu_close();
        desk.pressed_item = 0;
        desk.dragging = false;
        desk.band = false;
        desk.owner = 0;
        ui.keyboard_taken = false;
        return;
    }
    under := desk_window_under(input.mouse_x, input.mouse_y);
    desk.owner = ifx under then under.id else 0;
    if desk.modal && !desk_find(desk.modal)  desk.modal = 0;
    if desk.modal {
        // Only the message box: a click anywhere else makes it flash.
        if (input.mouse_pressed || input.right_pressed) && desk.owner != desk.modal  desk.flash_until = ui.time + 0.45;
        desk.owner = ifx desk.owner == desk.modal then desk.modal else -1;
        return;
    }
    if (input.mouse_pressed || input.right_pressed) && !menu_is_open() {
        if under { desk_raise(under); desk.focus = under.id; }
        else if contains(desk_area(), input.mouse_x, input.mouse_y)  desk.focus = 0;
    }
}

// Something covers this point (a window, the note, the taskbar).
desk_covered :: (x: float, y: float) -> bool {
    S := ui_scale();
    if y >= window_h - TASKBAR_H * S  return true;
    return desk_window_under(x, y) != null || contains(desk.last_note, x, y);
}

// Who gets the keyboard next frame. As on a real desktop it goes to what
// has the focus: the launcher's widgets (Tab, Enter, Esc...) only while
// the launcher is the focused window; otherwise a menu, a message box, the
// rename field, the desktop's icons or another window take it.
desk_end_frame :: () {
    launcher_focused := desk.launcher && (desk.focus == desk.launcher.id || desk.focus == desk.chat.id || desk.focus < 0);
    ui.keyboard_taken = desk_interactive() && (menu_is_open() || desk.modal != 0 || desk.renaming != 0 || !launcher_focused);
}


window_title :: (w: *Desk_Win) -> string {
    if w.kind == {
      case .LAUNCHER;   return "ときめき.exe";
      case .CHAT;       return "Chat - Launcher";
      case .LETTER;     return "love-letter - Letter";
      case .PHOTO;      return "tree.jpg - Picture Viewer";
      case .NOTEPAD;
        it := find_item(w.item);
        return tprint("%1% - Notepad", ifx w.modified || w.edit.changed then "*" else "", ifx it then it.name else "Untitled");
      case .PROPERTIES;
        it := find_item(w.item);
        return tprint("% Properties", ifx it then item_label(it) else "");
      case .TRASH;      return "Trash";
      case .DISPLAY;    return "Display Properties";
      case .MESSAGE;    return w.msg_title;
      case .MUSIC;      return music_window_title();
    }
    return "";
}

window_icon :: (w: *Desk_Win) -> Icon_Kind {
    if w.kind == {
      case .LETTER;     return .MAIL;
      case .PHOTO;      return .IMAGE;
      case .NOTEPAD;    return .TEXT;
      case .PROPERTIES; it := find_item(w.item); return ifx it then item_icon(it) else .TEXT;
      case .TRASH;      return ifx trash_count() then Icon_Kind.TRASH_FULL else .TRASH;
      case .DISPLAY;    return .MONITOR;
      case .MUSIC;      return .MUSIC;
    }
    return .APP;
}

// --- On top of everything: the zoom, the menus, the tooltip ---

draw_desk_overlay :: () {
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    dt := ui.dt;

    // Windows 95's zoom: outlines flying between a window and its button.
    if desk.zoom_t < 1 {
        desk.zoom_t = min(1.0, desk.zoom_t + dt / 0.24);
        for k: 0..2 {
            e := ease_in_out(clamp(desk.zoom_t * 1.3 - k * 0.15, 0, 1));
            r := lerp_rect(desk.zoom_from, desk.zoom_to, e);
            draw_rect(r, TRANSPARENT, 2 * S, border = 2 * S, border_color = rgb(0x1C2A3A, 0.7 - k * 0.2));
        }
    }

    if desk_interactive()  draw_menus();
    else menu_close();

    if desk.tip.count && !menu_is_open() {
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
    desk_end_frame();
}


// A title button, the title's menu, or a double click, for any window.
handle_title :: (w: *Desk_Win, pressed: Title_Button) {
    if pressed == {
      case .CLOSE;    desk_close(w);
      case .MAXIMIZE; desk_toggle_maximize(w);
      case .MINIMIZE; desk_minimize(w);
      case .MENU;     menu_open(.WINDOW, w.id, input.mouse_x, input.mouse_y);
    }
}
