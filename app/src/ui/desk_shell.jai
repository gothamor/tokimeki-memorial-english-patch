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

// --- What things do ---

Desk_Action :: enum u8 {
    NONE;
    // The launcher's
    DISC; EJECT; PLAY; BUILD; REBUILD; SAVES; CARD; PATCHER; WEB; SHUT_DOWN; CONFIRM_SHUT_DOWN;
    // Desktop items
    OPEN_ITEM; RENAME; DELETE; PROPERTIES; EMPTY_TRASH; RESTORE; DELETE_FOR_GOOD;
    NEW_NOTE; NOTEPAD; PICTURES; MUSIC; MUSIC_EXTRACT;
    ARRANGE_NAME; ARRANGE_TYPE; AUTO_ARRANGE; LINE_UP; REFRESH; UNDO_DELETE; DISPLAY_PROPERTIES; SELECT_ALL;
    // Windows
    WIN_RESTORE; WIN_MINIMIZE; WIN_MAXIMIZE; WIN_CLOSE;
    CASCADE; TILE_H; TILE_V; MINIMIZE_ALL;
    // Text
    TEXT_UNDO; TEXT_CUT; TEXT_COPY; TEXT_PASTE; TEXT_DELETE; TEXT_SELECT_ALL;
    NEW_NOTE_WINDOW; SAVE_NOTE;
    SUBMENU;
}

// Does an action. `target`: an item's uid or a window's id; `from`: where a
// window opens from; `at`: where on the desktop (a new note).
desk_do :: (action: Desk_Action, target := 0, from := Rect.{}, at_x := -1.0, at_y := -1.0) {
    busy := native_busy();
    need_disc :: () #expand { nat_say("First I need your game: double-click the CD-ROM, or drop the disc image on me."); }
    item := find_item(target);
    w := desk_find(target);
    if action == {
      case .DISC;
        if nat.build  nat_say("Not right now, I'm building! Let me finish first.");
        else          nat_browse();
      case .EJECT;
        if nat.build || !nat.has_check  return;
        disc_check_free(*nat.check);
        nat.has_check = false;
        free(nat.disc_path);
        nat.disc_path = "";
        save_settings();
        native_go(.SELECT);
        nat_say("Ejected! Put in a disc whenever you like.");
      case .PLAY;
        if nat.play                     nat_say("The game's already running, in its own window ♥");
        else if nat.build               nat_say("Still building! Just a little longer.");
        else if !nat.has_check          need_disc();
        else if nat.state == .CURRENT   start_play();
        else                            start_build();
      case .BUILD; #through;
      case .REBUILD;
        if busy                 nat_say("Not right now, I'm busy! Let me finish first.");
        else if !nat.has_check  need_disc();
        else                    start_build(fresh = action == .REBUILD);
      case .SAVES;   open_folder(nat.saves_dir);
      case .CARD;
        if nat.play  nat_say("The game is using the memory cards right now. Import one after you quit it.");
        else if nat.dialog_task || app.dialog_task  window_focus_popup();
        else nat.dialog_task = start_dialog_task(.CARD, "Choose a memory card file (.mcd, .mcr or .gme)", app.last_folder);
      case .PATCHER; set_mode(.PATCH);
      case .WEB;     open_url(PROJECT_URL);
      case .SHUT_DOWN;
        desk_message(.SHUT_DOWN, "Shut Down ときめき OS", "Are you sure you want to shut down?");
      case .CONFIRM_SHUT_DOWN;
        input.close_requested = true;

      case .OPEN_ITEM;
        if item  open_item(item, from);
      case .RENAME;
        if item && item_renamable(item)  start_rename(item);
      case .DELETE;
        trash_selected();
      case .PROPERTIES;
        if item  desk_open_window(.PROPERTIES, item.uid, from);
      case .EMPTY_TRASH;
        n := trash_count();
        if n  desk_message(.EMPTY_TRASH, "Confirm Delete", tprint("Are you sure you want to delete % item% for good?\nThey can't be brought back.", n, ifx n == 1 then "" else "s"));
      case .RESTORE;
        if item  restore_item(item);
      case .DELETE_FOR_GOOD;
        if item  desk_message(.DELETE_FOR_GOOD, "Confirm Delete", tprint("Are you sure you want to delete \"%\" for good?", item_label(item)), item.uid);
      case .NEW_NOTE;
        x, y := at_x, at_y;
        if x < 0 { a := desk_area(); x = a.x + a.w / 2; y = a.y + a.h / 2; }
        it := create_note(x, y);
        if it { deselect_all(); it.selected = true; desk.focus = 0; start_rename(it); }
        else desk_message(.ERROR, "Error", "Couldn't create a note in the Desktop folder.");
      case .NEW_NOTE_WINDOW;
        // Notepad's New: a new note on the desktop (near the others), open at once.
        a := desk_area();
        it := create_note(a.x + a.w, a.y + a.h * 0.6);
        if it  open_item(it, from);
        else desk_message(.ERROR, "Error", "Couldn't create a note in the Desktop folder.");
      case .SAVE_NOTE;
        if w && w.kind == .NOTEPAD  notepad_save(w);
      case .NOTEPAD;
        memo: *Desk_Item;
        for files.items  if it.kind == .NOTE && item_on_desk(it) && equal_nocase(it.name, "memo.txt")  memo = it;
        if !memo  for files.items  if it.kind == .NOTE && item_on_desk(it) { memo = it; break; }
        if memo  open_item(memo, from);
        else desk_do(.NEW_NOTE);
      case .PICTURES;
        for files.items  if it.kind == .PHOTO && item_on_desk(it)  open_item(it, from);
      case .MUSIC;
        desk_open_window(.MUSIC, from = from);
      case .MUSIC_EXTRACT;
        music_extract_after(music_known_disc());
        desk_open_window(.MUSIC, from = from);
      case .ARRANGE_NAME; arrange_icons(by_type = false);
      case .ARRANGE_TYPE; arrange_icons(by_type = true);
      case .AUTO_ARRANGE;
        files.display.auto_arrange = !files.display.auto_arrange;
        if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
        files_changed();
      case .LINE_UP;      line_up_icons();
      case .REFRESH;      files_refresh();
      case .UNDO_DELETE;  undo_delete();
      case .SELECT_ALL;   for files.items  if item_on_desk(it)  it.selected = true;
      case .DISPLAY_PROPERTIES; desk_open_window(.DISPLAY, from = from);

      case .WIN_RESTORE;
        if !w  return;
        if w.minimized  desk_restore(w);
        else if w.kind == .LAUNCHER && window_maximized  window_toggle_maximize();
        else w.maximized = false;
      case .WIN_MINIMIZE; if w  desk_minimize(w);
      case .WIN_MAXIMIZE;
        if !w  return;
        if w.minimized  desk_restore(w);
        if !w.maximized  desk_toggle_maximize(w);
      case .WIN_CLOSE;    if w  desk_close(w);
      case .CASCADE;      desk_arrange_windows(tile = false);
      case .TILE_H;       desk_arrange_windows(tile = true, vertical = false);
      case .TILE_V;       desk_arrange_windows(tile = true, vertical = true);
      case .MINIMIZE_ALL; desk_minimize_all();

      case .TEXT_UNDO;       if w { te_undo(*w.edit); desk.focus = w.id; }
      case .TEXT_CUT;        if w { te_cut(*w.edit); desk.focus = w.id; }
      case .TEXT_COPY;       if w  te_copy(*w.edit);
      case .TEXT_PASTE;      if w { te_paste(*w.edit); desk.focus = w.id; }
      case .TEXT_DELETE;     if w { te_replace(*w.edit, ""); desk.focus = w.id; }
      case .TEXT_SELECT_ALL; if w { te_select_all(*w.edit); desk.focus = w.id; }
    }
}

// Double click (or Open): what each icon does.
open_item :: (it: *Desk_Item, from: Rect) {
    if it.kind == {
      case .CDROM;  desk_do(.DISC);
      case .APP;    desk_do(.PLAY);
      case .SAVES;  desk_do(.SAVES);
      case .CARD;   desk_do(.CARD);
      case .PATCH;  desk_do(.PATCHER);
      case .WEB;    desk_do(.WEB);
      case .LETTER;
        if !desk_find_kind(.LETTER)  nat_say("A love letter?! I won't read over your shoulder... Okay, maybe a little ♥");
        desk_open_window(.LETTER, it.uid, from);
      case .PHOTO;
        if !desk_find_kind(.PHOTO)  nat_say("The Legendary Tree behind the school. They say a confession made under it lasts forever ♥");
        desk_open_window(.PHOTO, it.uid, from);
      case .TRASH;  desk_open_window(.TRASH, it.uid, from);
      case .NOTE;   desk_open_window(.NOTEPAD, it.uid, from);
      case .MUSIC;
        if !desk_find_kind(.MUSIC) && music.lib.ok && music.current < 0  nat_say("The game's music! Double-click a piece to play it. My favourite is Spring ♥");
        desk_open_window(.MUSIC, it.uid, from);
    }
}

item_tooltip :: (it: *Desk_Item) -> string {
    if it.kind == {
      case .CDROM;
        if nat.has_check  return "Tokimeki Memorial is in the drive. Open to choose another copy.";
        return "Open to choose your game's disc image (.cue or .bin).";
      case .APP;
        if nat.has_check && nat.state == .CURRENT  return "Open to play Tokimeki Memorial.";
        return "Open to build the PC version from your disc.";
      case .SAVES;  return "Your memory cards. Open to see the folder.";
      case .CARD;   return "Open to import a memory card file (.mcd, .mcr, .gme).";
      case .PATCH;  return "Shortcut to the English disc patcher.";
      case .WEB;    return "Shortcut to the project page.";
      case .TRASH;
        n := trash_count();
        if !n  return "The Trash is empty.";
        return tprint("% item% in the Trash.", n, ifx n == 1 then "" else "s");
      case .NOTE;   return tprint("Text Document. Right-click for more.");
      case .MUSIC;
        if !music.lib.loaded  music_library_load(*music.lib);
        if music.extract  return "Copying the music from your disc...";
        if music.lib.ok  return "Open to listen to the game's music.";
        return "The game's music comes from your disc: patch it or build the PC version first.";
    }
    return "";
}

deselect_all :: () { for files.items  it.selected = false; }

selection_count :: () -> s64 {
    n := 0;
    for files.items  if it.selected && item_on_desk(it)  n += 1;
    return n;
}

// --- Icons ---

icon_position :: (it: *Desk_Item) -> cx: float, top: float {
    S := ui_scale();
    p := it.place;
    a := desk_area();
    cx := ifx p.right then window_w - p.x * S else a.x + (p.x - STRIP_WIDTH) * S;
    top := ifx p.bottom then a.y + a.h - p.y * S else p.y * S;
    cx = clamp(cx, a.x + ICON_CELL_W * S / 2, a.x + a.w - ICON_CELL_W * S / 2);
    top = clamp(top, a.y + 4 * S, a.y + a.h - ICON_CELL_H * S);
    return cx, top;
}

// Keeps an icon's distance from the nearer edges, so it stays put when the
// window is resized.
set_icon_position :: (it: *Desk_Item, cx: float, top: float) {
    S := ui_scale();
    a := desk_area();
    p: Icon_Place;
    p.right = cx > window_w / 2.0;
    p.bottom = top > a.y + a.h / 2;
    p.x = ifx p.right then (window_w - cx) / S else (cx - a.x) / S + STRIP_WIDTH;
    p.y = ifx p.bottom then (a.y + a.h - top) / S else top / S;
    p.set = true;
    it.place = p;
}

icon_cell :: (cx: float, top: float) -> Rect {
    S := ui_scale();
    return .{cx - ICON_CELL_W * S / 2, top, ICON_CELL_W * S, ICON_CELL_H * S};
}

// The icons: click to select (Ctrl+click adds), double-click to open, drag
// to move (all the selected ones; onto the Trash to delete), a rubber band
// on the bare desktop to select several; right-click for a menu. With the
// desktop's keyboard: Delete, F2 (rename), Enter (open), Ctrl+A, the menu key.
draw_desktop_icons :: () {
    S := ui_scale();
    files_load();
    m_x, m_y := input.mouse_x, input.mouse_y;
    live := desk_interactive() && !menu_is_open() && !desk.modal && !ui.blocked && input.mouse_inside;
    covered := desk_covered(m_x, m_y);
    on_desk := contains(desk_area(), m_x, m_y) && !covered;

    hover: *Desk_Item;
    if live && on_desk  for files.items {
        if !item_on_desk(it)  continue;
        cx, top := icon_position(it);
        if contains(icon_cell(cx, top), m_x, m_y)  hover = it;
    }
    hover_uid := ifx hover then hover.uid else 0;
    if hover_uid != desk.hover_item { desk.hover_item = hover_uid; desk.hover_since = ui.time; }

    // The rename field takes clicks inside it; a click elsewhere ends it.
    renaming := find_item(desk.renaming);
    in_rename := renaming && contains(desk.rename_box, m_x, m_y);
    if renaming && live && (input.mouse_pressed || input.right_pressed) && !in_rename  commit_rename();

    if live && on_desk && input.mouse_pressed && !in_rename {
        if hover {
            double := desk.last_click_item == hover.uid && ui.time - desk.last_click_time < 0.45;
            if input.ctrl  hover.selected = !hover.selected;
            else if !hover.selected { deselect_all(); hover.selected = true; }
            if double {
                desk.last_click_item = 0;
                cx, top := icon_position(hover);
                for files.items  if it.selected && item_on_desk(it) { ix, itop := icon_position(it); open_item(it, .{ix - 17 * S, itop + 3 * S, 34 * S, 34 * S}); }
            } else {
                desk.last_click_item = hover.uid;
                desk.last_click_time = ui.time;
                desk.pressed_item = hover.uid;
                desk.press_at = .{m_x, m_y};
                desk.drag_last = desk.press_at;
            }
        } else {
            if !input.ctrl  deselect_all();
            desk.band = true;
            desk.band_from = .{m_x, m_y};
            desk.last_click_item = 0;
        }
    }
    if live && on_desk && input.right_released && !in_rename {
        if hover {
            if !hover.selected { deselect_all(); hover.selected = true; }
            menu_open(.ICON, hover.uid, m_x, m_y);
        } else {
            deselect_all();
            menu_open(.DESKTOP, 0, m_x, m_y);
        }
    }

    // Dragging the selected icons.
    if desk.pressed_item {
        if !input.mouse_down || !desk_interactive() {
            if desk.dragging  drop_icons();
            desk.pressed_item = 0;
            desk.dragging = false;
            desk.drop_trash = false;
        } else {
            if !desk.dragging && abs(m_x - desk.press_at.x) + abs(m_y - desk.press_at.y) > 5 * S {
                desk.dragging = true;
                for files.items  if it.selected  it.before_drag = it.place;
            }
            if desk.dragging {
                dx, dy := m_x - desk.drag_last.x, m_y - desk.drag_last.y;
                for files.items  if it.selected && item_on_desk(it) {
                    cx, top := icon_position(it);
                    set_icon_position(it, cx + dx, top + dy);
                }
                desk.drag_last = .{m_x, m_y};
                desk.drop_trash = false;
                for files.items  if it.kind == .TRASH && item_on_desk(it) && !it.selected {
                    cx, top := icon_position(it);
                    if contains(icon_cell(cx, top), m_x, m_y)  desk.drop_trash = true;
                }
            }
        }
    }

    // The rubber band.
    band: Rect;
    if desk.band {
        x0, y0 := min(desk.band_from.x, m_x), min(desk.band_from.y, m_y);
        band = .{x0, y0, abs(m_x - desk.band_from.x), abs(m_y - desk.band_from.y)};
        if !input.mouse_down  desk.band = false;
        else if band.w + band.h > 3 * S  for files.items  if item_on_desk(it) {
            cx, top := icon_position(it);
            c := icon_cell(cx, top);
            it.selected = c.x < band.x + band.w && c.x + c.w > band.x && c.y < band.y + band.h && c.y + c.h > band.y;
        }
    }

    if desk.focus == 0 && desk_interactive() && !menu_is_open() && !desk.modal  desktop_keys();

    // Drawn: the icons (the dragged ones last), the band.
    for files.items  if item_on_desk(it) && !(desk.dragging && it.selected) {
        cx, top := icon_position(it);
        draw_desk_icon(cx, top, it, hovered = it == hover || (desk.drop_trash && it.kind == .TRASH));
    }
    if desk.dragging  for files.items  if item_on_desk(it) && it.selected {
        cx, top := icon_position(it);
        draw_desk_icon(cx, top, it, hovered = false, ghost = true);
    }
    if desk.band && band.w + band.h > 3 * S
        draw_shape(.DASHED, band, .{fill = rgb(0xFFFFFF, 0.08), border = 1 * S, border_color = rgb(0xFFFFFF, 0.95), p1 = 3 * S});

    if hover && !desk.dragging && !desk.pressed_item && ui.time - desk.hover_since > 0.7 && !renaming {
        tip := item_tooltip(hover);
        if tip.count { desk.tip = tip; desk.tip_x = m_x; desk.tip_y = m_y + 22 * S; }
    }
}

// Dropped: on the Trash, they go to the Trash; anywhere else they snap to
// the grid (or the icons are arranged again, with Auto Arrange).
drop_icons :: () {
    if desk.drop_trash {
        for files.items  if it.selected && item_deletable(it)  it.place = it.before_drag;   // Undo puts them back where they were
        n := trash_selected();
        if !n  nat_say("Those can't go in the Trash. They're part of the computer!");
    } else if files.display.auto_arrange {
        arrange_icons(by_type = false, keep_order = true);
    } else {
        for files.items  if it.selected && item_on_desk(it) {
            cx, top := icon_position(it);
            col, row := nearest_free_cell(cx, top + 30 * ui_scale(), except = it);
            place_at_cell(it, col, row);
        }
    }
    files_changed();
}

desktop_keys :: () {
    for k: 0..input.key_count - 1 {
        key := input.keys[k];
        if desk.renaming  return;
        if key == {
          case .DELETE; if selection_count()  trash_selected();
          case .F2;
            for files.items  if it.selected && item_on_desk(it) && item_renamable(it) && selection_count() == 1  start_rename(it);
          case .ENTER;
            for files.items  if it.selected && item_on_desk(it)  open_item(it, .{});
          case .A; if input.ctrl  desk_do(.SELECT_ALL);
          case .Z; if input.ctrl  undo_delete();
          case .MENU;
            first: *Desk_Item;
            for files.items  if it.selected && item_on_desk(it) { first = it; break; }
            if first { cx, top := icon_position(first); menu_open(.ICON, first.uid, cx, top + 40 * ui_scale()); }
            else { a := desk_area(); menu_open(.DESKTOP, 0, a.x + a.w / 2, a.y + a.h / 2); }
          case .ESCAPE; deselect_all();
        }
    }
}

// --- Renaming a note, in place ---

start_rename :: (it: *Desk_Item) {
    desk.renaming = it.uid;
    desk.rename.multiline = false;
    desk.rename.max = 120;
    te_set(*desk.rename, it.name);
    stem := ifx ends_with_nocase(it.name, ".txt") then it.name.count - 4 else it.name.count;
    te_select(*desk.rename, 0, stem);   // the name without its extension, as Windows does
    desk.focus = 0;
}

commit_rename :: () {
    it := find_item(desk.renaming);
    desk.renaming = 0;
    if !it  return;
    flush_item_windows(it.uid);
    error := rename_note(it, te_string(*desk.rename));
    if error.count {
        desk_message(.ERROR, "Error Renaming File", error);
        desk.renaming = it.uid;   // back to renaming once it's answered
    }
}

cancel_rename :: () { desk.renaming = 0; }

draw_desk_icon :: (cx: float, top: float, it: *Desk_Item, hovered: bool, ghost := false) {
    S := ui_scale();
    selected := it.selected && desk_interactive();
    size := 34 * S;
    old_alpha := global_alpha;
    defer global_alpha = old_alpha;
    if ghost  global_alpha *= 0.65;
    if hovered && !selected  draw_rect(icon_cell(cx, top), rgb(0xFFFFFF, 0.14), 4 * S, border = 1 * S, border_color = rgb(0xFFFFFF, 0.3));
    draw_icon_glyph(item_icon(it), cx, top + 3 * S, size);
    if item_shortcut(it)  draw_shortcut_arrow(cx - size / 2, top + 3 * S + size - 11 * S, 11 * S);
    if selected  draw_rect(.{cx - size / 2 - 2 * S, top + 1 * S, size + 4 * S, size + 4 * S}, rgb(0x1A66A8, 0.38), 3 * S);

    style := Text_Style.{font = .BOLD, size = 11.5 * S, color = rgb(0xFFFFFF)};
    ty := top + size + 9 * S;
    lh := text_line_height(style);

    // The rename field, in place of the label.
    if desk.renaming == it.uid && !ghost {
        e := *desk.rename;
        field_style := style;
        field_style.color = Desk.ink;
        lines := te_layout(e, 1000 * S, field_style);
        w := max(ICON_CELL_W * S - 8 * S, text_width(te_string(e), field_style) + 10 * S);
        a := desk_area();
        box := Rect.{clamp(cx - w / 2, a.x + 2 * S, a.x + a.w - w - 2 * S), ty - 2 * S, w, lh + 4 * S};   // kept on the screen
        desk.rename_box = box;
        draw_rect(box, rgb(0xFFFFFF), 0, border = 1 * S, border_color = Desk.ink);
        origin_x := box.x + 5 * S;
        te_mouse(e, box, lines, origin_x, box.y + 2 * S, lh, field_style);
        if !desk.modal && !menu_is_open() {
            r := te_keys(e, 1000 * S, field_style);
            if r.enter  commit_rename();
            else if r.escape  cancel_rename();
            if desk.renaming && input.right_released && contains(box, input.mouse_x, input.mouse_y)  {}
        }
        {
            push_clip(box);
            te_draw(e, te_layout(e, 1000 * S, field_style), origin_x, box.y + 2 * S, lh, field_style, box, focused = true);
        }
        return;
    }

    // The label, wrapped onto two lines at most.
    max_w := ICON_CELL_W * S - 6 * S;
    lines := wrap_text(item_label(it), max_w, style);
    if lines.count > 2  lines.count = 2;
    if selected {
        w := 0.0;
        for lines  w = max(w, min(text_width(it, style), max_w));
        r := Rect.{cx - w / 2 - 3 * S, ty - 1 * S, w + 6 * S, lh * lines.count + 2 * S};
        draw_rect(r, Desk.aqua_dark);
        if desk.focus == 0  draw_shape(.DASHED, inset(r, -1 * S), .{fill = TRANSPARENT, border = 1 * S, border_color = rgb(0xFFFFFF, 0.8), p1 = 3 * S});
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

// --- The taskbar ---

// Along the bottom: the start button, a button for each window (sharing the
// room, as Windows' do: their titles when there's space, else their icons),
// the footer's line (draw_footer) and the tray with the clock. Drawn over
// the windows, as a taskbar is.
draw_desk_taskbar :: (area: Rect) {
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    line := max(1.0, floor(S));
    live := desk_interactive() && !desk.modal;
    bar := Rect.{area.x, H - TASKBAR_H * S, area.w, TASKBAR_H * S};
    draw_rect(bar, rgb(0xF0F4F8, 0.97), fill_bottom = rgb(0xD0DAE3, 0.97));
    draw_rect(.{bar.x, bar.y, bar.w, line}, Desk.shade);
    draw_rect(.{bar.x, bar.y + line, bar.w, line}, rgb(0xFFFFFF));
    m_x, m_y := input.mouse_x, input.mouse_y;
    over_bar := live && input.mouse_inside && contains(bar, m_x, m_y);
    handled_right := false;

    // Start.
    start := Rect.{STRIP_WIDTH * S + 5 * S, bar.y + 5 * S, 86 * S, bar.h - 9 * S};
    desk.start_button = start;
    clicked, a := interact(hash_id("desk-start"), ifx live then start else Rect.{}, focusable = false);
    start_open := menu.open && menu.ctx == .START;
    if clicked || (over_bar && input.right_released && contains(start, m_x, m_y)) {
        if start_open  menu_close(); else menu_open(.START, 0, start.x, start.y);
        handled_right = true;
    }
    down := start_open || a.press.value > 0.5;
    draw_bevel(start, sunken = down);
    push := ifx down then 1 * S else 0.0;
    draw_heart_small(start.x + 15 * S + push, start.y + start.h / 2 + push, 6.5 * S, rgb(0xE8445E));
    start_style := Text_Style.{font = .HEAVY, size = 14 * S, color = Desk.ink};
    draw_text("start", start.x + 27 * S + push, start.y + (start.h - text_line_height(start_style)) / 2 + push, start_style);

    // The windows' buttons share the room left of the shortest footer line.
    shortest := text_width("Fan translation, not affiliated with Konami  ·  Project page", Text_Style.{font = .BOLD, size = 12 * S});
    x := start.x + start.w + 6 * S;
    room := max(0.0, desk_footer_right() - 12 * S - shortest - 8 * S - x);
    tasks: [..] *Desk_Win;
    tasks.allocator = temp;
    for desk.wins  if !it.closed && it.kind != .CHAT && it.kind != .MESSAGE  array_add(*tasks, it);
    // In the order they were opened (by id), as a taskbar keeps them.
    quick_sort(tasks, (a: *Desk_Win, b: *Desk_Win) -> s64 { return a.id - b.id; });
    gap := 4 * S;
    bw := ifx tasks.count then clamp((room - gap * (tasks.count - 1)) / tasks.count, 24 * S, 150 * S) else 0.0;
    if desk_compact()  bw = min(bw, start.h + 8 * S);
    top := desk_top();
    for w: tasks {
        if app.mode != .NATIVE  break;   // (on the split screen the buttons would run into the footer)
        r := Rect.{x, start.y, bw, start.h};
        w.task = r;
        if w == desk.launcher  desk.chat.task = r;
        active := app.mode == .NATIVE && desk_visible(w) && (top == w || (w == desk.launcher && top == desk.chat));
        title := window_title(w);
        b_clicked, ba := interact(hash_id(tprint("%", w.id), hash_id("desk-task")), ifx live && !menu_is_open() then r else Rect.{}, focusable = false);
        if b_clicked  desk_task_click(w);
        if over_bar && input.right_released && contains(r, m_x, m_y) { menu_open(.WINDOW, w.id, m_x, m_y); handled_right = true; }
        pressed := active || ba.press.value > 0.5;
        draw_bevel(r, sunken = pressed, face = ifx active then rgb(0xF4F7FA) else Desk.face);
        kind := window_icon(w);
        if bw >= 80 * S {
            draw_icon_glyph(kind, r.x + 14 * S, r.y + (r.h - 16 * S) / 2, 16 * S);
            style := Text_Style.{font = ifx active then .HEAVY else .BOLD, size = 12.5 * S, color = Desk.ink};
            draw_text(ellipsize_middle(title, r.w - 34 * S, style), r.x + 26 * S, r.y + (r.h - text_line_height(style)) / 2, style);
        } else {
            draw_icon_glyph(kind, r.x + r.w / 2, r.y + (r.h - 16 * S) / 2, 16 * S);
        }
        if ba.hover.value > 0.5 && bw < 80 * S { desk.tip = title; desk.tip_x = r.x; desk.tip_y = r.y - 30 * S; }
        x += bw + gap;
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

    // A right click anywhere else on the taskbar: its own menu.
    if over_bar && input.right_released && !handled_right && !menu_is_open()  menu_open(.TASKBAR, 0, m_x, m_y);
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

// --- The launcher, its chat, and the other windows ---

// The PC side's windows, back to front, and the note with the version stuck
// on the desktop beside where the launcher opens. The launcher, the chat
// and the note slide in from the right in turn (`since`, `dir`; slide_in).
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
    chat_base := Rect.{base.x, min(base.y + card_h + gap, area.h - footer_h - dialogue_h), card_w, dialogue_h};
    if desk.cascade_launcher {
        // Cascade Windows: the launcher first, the chat after it.
        a := desk_area();
        desk.launcher.offset = .{(a.x + 12 * S - base.x) / S, (a.y + 8 * S - base.y) / S};
        desk.chat.offset = .{(a.x + 40 * S - chat_base.x) / S, (a.y + 36 * S - chat_base.y) / S};
        desk.cascade_launcher = false;
    }
    card := desk_place(base, *desk.launcher.offset);
    card.x += card_dx;
    card.y += intro.card_dy;
    chat := desk_place(chat_base, *desk.chat.offset);
    chat.x += dlg_dx;
    chat.y += intro.dlg_dy;
    desk.launcher.home = card;
    desk.chat.home = chat;
    for desk.wins  if it.kind != .LAUNCHER && it.kind != .CHAT && !it.closed  it.home = desk_app_rect(it);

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
    order: [..] *Desk_Win;
    order.allocator = temp;
    array_add(*order, ..desk.wins);   // (a window opened while drawing joins next frame)
    for w: order {
        if !desk_visible(w)  continue;
        ui.blocked = was_blocked || menu_is_open() || desk.owner != w.id && (desk.owner != 0 || desk.modal != 0);
        active := front == w;
        if w.kind == {
          case .LAUNCHER; draw_launcher_window(w, card, alpha * card_sa, inner_dx, inner_sa, active);
          case .CHAT;
            global_alpha = intro.dlg_a * alpha * dlg_sa;
            handle_title(w, draw_desk_chat(w, chat, "Launcher", nat.dialogue, nat.dialogue_start, active));
            w.rect = chat;
          case;
            r := w.home;
            r.x += card_dx;
            global_alpha = intro.card_a * alpha * card_sa;
            draw_app_window(w, r, active);
        }
    }
    ui.blocked = was_blocked;
    global_alpha = 1;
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

draw_launcher_window :: (w: *Desk_Win, card: Rect, alpha: float, inner_dx: float, inner_sa: float, active: bool) {
    S := ui_scale();
    card_a := intro.card_a * alpha;
    global_alpha = card_a;
    was_blocked := ui.blocked;
    right := tprint("% cores", processor_count());
    inner, pressed := draw_desk_window(card, tprint("ときめき.exe  -  %", native_tab_label()), native_status_text(), right, active, "main", *w.offset);
    w.rect = card;
    handle_title(w, pressed);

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
