// The desktop's windows: their order, focus and the mouse, opening,
// closing, minimizing and maximizing, resizing by their edges, the places
// they remember (desktop.ini), and the frame around each (title bar, menu
// bar, status bar). What each kind of window is: classes.jai.

Desk_Offset :: struct { x, y: float; }

// Where an icon sits, in logical pixels: its cell's center from the left
// (or the right) edge, and its top from the top (or the taskbar).
Icon_Place :: struct { x, y: float; right, bottom: bool; set: bool; }

ICON_CELL_W :: 78.0;
ICON_CELL_H :: 74.0;   // the glyph and two lines of label

Msg_Kind :: enum u8 { NONE; ERROR; INFO; EMPTY_TRASH; DELETE_FOR_GOOD; SHUT_DOWN; SAVE_CHANGES; SAVE_ON_EXIT; REPLACE_FILE;
                   UNINSTALL; UNINSTALLED; INSTALLED; }   // (the last three: apps/install.jai)

Answer :: enum u8 { CANCEL; YES; NO; }

Desk_Win :: struct {
    id:        s64;
    kind:      Win_Kind;
    item:      s64;            // the desktop item it shows (by uid): a note, a Properties sheet
    minimized: bool;           // (a companion goes with its owner)
    maximized: bool;           // fills the desktop (the launcher maximizes the real window instead)
    closed:    bool;           // let go of at the next frame's start
    offset:    Desk_Offset;    // moved by its title bar (logical pixels)
    frame:     Rect;           // logical, from the desktop's corner: where it was put
    rect:      Rect;           // this frame (zero when not drawn)
    last:      Rect;           // last frame's, for hit tests made before the windows are drawn
    home:      Rect;           // where it is, even while minimized
    task:      Rect;           // its taskbar button

    edit:      Text_Edit;      // the notepad's text
    no_wrap:   bool;           // Format > Word Wrap off
    scroll_x:  float;          // (then it scrolls sideways)
    zoom:      float;          // the picture viewer's (0 = fit the window)
    scroll:    float;
    grab:      float;          // the scrollbar's thumb, grabbed here
    grab_x:    float;          // (the picture viewer: where a pan was grabbed)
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

    // A folder window (explorer.jai).
    loc:        Explore_Loc;
    loc_uid:    s64;
    loc_path:   string;            // heap
    view:       Explore_View;
    history:    [..] Explore_Place;   // Back
    sel:        [..] s64;          // its selected entries (entry_key)
    last_click: s64;
    menu_entry: s64;
    dlg_save:   bool;              // a file dialog: Save As (else Open); Find: Replace
    edit2:      Text_Edit;         // a second text box (Replace with, Containing text)
    crt:        s32;               // the Game panel's TV, before Apply
    calc:       Calc_State;
    mines:      Mines_State;
    tab:        s32;               // a property sheet's page
    saves:      *Saves_State;      // the Save Viewer's (heap)
    pics:       *Pictures_View;    // the Image Viewer's (heap)

    // A companion window (companion.jai): its owner, and the side it's docked
    // to; its offset is from that docked place.
    companion_of: s64;
    dock:       Dock_Side;
    linked:     bool;              // joined to its owner: moves with it (companion.jai)
    link:       Spring;            // the link drawn: 1 joined, 0 drawn back
    owner_at:   Desk_Offset;       // where its owner was last frame (logical), to stay put when not linked
    owner_seen: bool;
    companions_offered: u32;       // an owner: the companions it opened by itself once (bits, COMPANIONS)
    preview:    Crt_Preview;       // the Live Preview's (crt_preview.jai)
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

    // Resizing a window by an edge or a corner.
    resizing:      s64;            // the window
    resize_edges:  u8;             // RESIZE_LEFT | ...
    resize_from:   Rect;           // its rect when the drag began (physical)
    resize_mouse:  Desk_Offset;

    memory:        [..] Win_Memory; // each kind's last place and size (desktop.ini)
    last_area:     Rect;           // the desktop's size last frame (icons re-flow when it changes)
    typed:         [32] u8;        // typing an icon's name
    type_len:      s64;
    type_time:     float;
    note_rect, last_note: Rect;
    cascade_launcher: bool;        // Cascade Windows: put the launcher and the chat in the cascade too

    clip:          [..] s64;       // files cut or copied (uids)
    clip_cut:      bool;
    drag:          Drag_State;     // files dragged from a folder window, and where they'd drop
    drop_folder:   s64;            // the desktop's icons dragged over a folder icon
    rename_window: s64;            // the folder window the rename field is in (0: the desktop)
    rename_from:   float;          // its keys count from the frame after it began
}

desk_interactive :: () -> bool { return desk_in_game || (app.mode == .NATIVE && app.split_fade < 0.01); }

// The game's Esc window (game_menu.jai) is using the desk's widgets in the
// game's own process: there's no desktop, only that window over the game.
desk_in_game: bool;

// The area icons may be in (in the game: its whole window).
desk_area :: () -> Rect {
    S := ui_scale();
    if desk_in_game  return .{0, 0, cast(float) window_w, cast(float) window_h};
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

desk_new_window :: (kind: Win_Kind, item := 0) -> *Desk_Win {
    S := ui_scale();
    w := New(Desk_Win);
    w.id = desk.next_id;
    desk.next_id += 1;
    w.kind = kind;
    w.item = item;
    w.edit.multiline = true;
    w.opened_at = ui.time;
    c := win_class(kind);
    a := desk_area();
    aw, ah := a.w / S, a.h / S;
    size_w := min(c.w, aw - 20);
    size_h := min(c.h, ah - 10);
    if kind == .PANEL { pw, ph := panel_size(item); size_w = min(pw, aw - 20); size_h = min(ph, ah - 10); }
    // Where this kind was last; else cascaded from the middle, a step down
    // and right for each window already open.
    m := window_memory(c.key);
    if m && c.resizable { size_w = min(max(m.frame.w, c.min_w), aw); size_h = min(max(m.frame.h, c.min_h), ah); }
    if m && kind != .MESSAGE {
        w.frame = .{clamp(m.frame.x, 0, max(aw - size_w, 0)), clamp(m.frame.y, 0, max(ah - size_h, 0)), size_w, size_h};
        w.maximized = m.maximized && c.resizable;
        // Not right on top of another of its kind.
        for desk.wins  if it.kind == kind && !it.closed && abs(it.frame.x - w.frame.x) < 4 && abs(it.frame.y - w.frame.y) < 4 {
            w.frame.x = min(w.frame.x + 26, max(aw - size_w, 0));
            w.frame.y = min(w.frame.y + 26, max(ah - size_h, 0));
        }
    } else {
        step := 0;
        for desk.wins  if !it.closed && it.kind != .LAUNCHER && !is_companion(it) && !is_dialog(it.kind)  step += 1;
        shift := ifx is_dialog(kind) then 0.0 else ((step % 6) - 2) * 26.0;
        w.frame = .{clamp((aw - size_w) / 2 + shift, 0, aw - size_w), clamp((ah - size_h) / 2 + shift - 10, 0, ah - size_h), size_w, size_h};
    }
    array_add(*desk.wins, w);
    desk.focus = w.id;
    files_changed();
    return w;
}

desk_free_window :: (w: *Desk_Win) {
    te_free(*w.edit);
    te_free(*w.edit2);
    free(w.loc_path);
    for w.history  free(it.path);
    array_free(w.history);
    array_free(w.sel);
    free(w.msg_title);
    free(w.msg_text);
    saves_free(w.saves);
    pictures_view_free(w.pics);
    crt_preview_free(w);
    free(w);
}

desk_visible :: (w: *Desk_Win) -> bool {
    if !w || w.closed  return false;
    if is_companion(w)  return desk_visible(desk_owner(w));   // shown with its owner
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

// To the front, with its group: the owner, then its companions over it
// (the one raised in front of the others).
desk_raise :: (w: *Desk_Win) {
    root := group_root(w);
    to_front :: (x: *Desk_Win) { array_ordered_remove_by_value(*desk.wins, x); array_add(*desk.wins, x); }
    to_front(root);
    companions: [..] *Desk_Win;
    companions.allocator = temp;
    for desk.wins  if it.companion_of == root.id && it != w  array_add(*companions, it);
    for companions  to_front(it);
    if w != root  to_front(w);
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
    w = group_root(w);   // a companion minimizes its owner (and goes with it)
    if w.minimized || is_dialog(w.kind)  return;
    w.minimized = true;
    desk_zoom(w, w.home, w.task, false);
    if desk.focus == w.id  desk.focus = -1;
}

desk_restore :: (w: *Desk_Win) {
    w = group_root(w);
    if !w.minimized  return;
    w.minimized = false;
    desk_raise(w);
    desk_zoom(w, w.task, w.home, true);
    desk.focus = w.id;
}

desk_toggle_maximize :: (w: *Desk_Win) {
    if w.kind == .LAUNCHER { window_toggle_maximize(); return; }
    if !win_resizable(w)  return;
    w.maximized = !w.maximized;
    remember_window(w);
}

desk_close :: (w: *Desk_Win) {
    if !w || w.closed  return;
    if is_companion(w) {
        // Just it: its owner's window menu shows it again.
        remember_window(w);
        w.closed = true;
        if desk.focus == w.id { o := desk_owner(w); desk.focus = ifx o && desk_visible(o) then o.id else -1; }
        files_changed();
        return;
    }
    if w.kind == .LAUNCHER {
        remember_window(w);
        close_companions(w);
        w.closed = true;
        if desk.focus == w.id  desk.focus = -1;
        return;
    }
    if w.kind == .MUSIC  music_window_closed();
    if w.kind == .IMAGE_VIEWER  pictures_window_closed(w);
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
    remember_window(w);
    close_companions(w);
    w.closed = true;
    if desk.modal == w.id  desk.modal = 0;
    if desk.focus == w.id  desk.focus = -1;
    files_changed();
}

// An owner closing: its companions go with it.
close_companions :: (w: *Desk_Win) {
    for desk.wins  if it.companion_of == w.id && !it.closed {
        remember_window(it);
        it.closed = true;
        if desk.focus == it.id  desk.focus = -1;
    }
}

// ときめき.exe: the launcher's window and its chat back after a close (or
// restored, or brought forward), zooming out of `from`.
open_launcher :: (from := Rect.{}) {
    w := desk.launcher;
    if !w  return;
    if w.minimized && !w.closed { desk_restore(w); return; }
    reopened := w.closed;
    w.closed = false;
    w.minimized = false;
    if reopened && desk.chat  desk.chat.closed = false;   // its chat comes back with it
    desk_raise(w);
    desk.focus = w.id;
    if reopened && from.w > 0 && w.home.w > 0  desk_zoom(w, from, w.home, true);
}

// Opens one of the desktop's windows (or brings it forward), zooming out of `from`.
desk_open_window :: (kind: Win_Kind, item := 0, from := Rect.{}) -> *Desk_Win {
    w := desk_find_kind(kind, ifx win_class(kind).per_item then item else -1);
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
        w.no_wrap = files.note_no_wrap;
    }
    if kind == .DISPLAY  w.display = files.display;
    return w;
}

// A taskbar button clicked: restore its window, raise it, or (when it's
// already the active one) minimize it, as Windows 95 does.
desk_task_click :: (w: *Desk_Win) {
    top := desk_top();
    if w.minimized  desk_restore(w);
    else if top == w || (top && group_root(top) == w)  desk_minimize(w);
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
    if kind == .ERROR  play_system_sound(.ERROR);
    else if kind == .INFO  play_system_sound(.NOTICE);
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
    if win_is_mini(w) {
        // The mini player: its top right where the full window's is (a
        // maximized one's: the desktop's).
        f := w.frame;
        if w.maximized  f = .{0, 0, a.w / S, a.h / S};
        base := Rect.{a.x + (f.x + f.w - MUSIC_MINI_W) * S, a.y + f.y * S, min(MUSIC_MINI_W * S, a.w), min(MUSIC_MINI_H * S, a.h)};
        return desk_place(base, *w.offset);
    }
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
    for desk.wins  if !it.closed && it.kind != .LAUNCHER && !is_companion(it) && !is_dialog(it.kind) { it.minimized = false; it.maximized = false; array_add(*list, it); }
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
        c := win_class(it.kind);
        size_w, size_h := min(c.w, aw - 20), min(c.h, ah - 10);
        it.frame = .{min(12 + k * 28.0, aw - size_w), min(8 + k * 28.0, ah - size_h), size_w, size_h};
        desk_raise(it);
    }
}

desk_minimize_all :: () {
    for desk.wins  if desk_visible(it) && !is_companion(it) && !is_dialog(it.kind)  { it.minimized = true; }
    desk.focus = 0;
}

desk_reset_for_open :: () {
    if desk.launcher { desk.launcher.minimized = false; desk.launcher.closed = false; }
    desk.zoom_t = 1;
    menu_close();
}

// --- Each frame ---

// The start of a frame: closed windows go, last frame's windows become the
// hit-test shapes, the topmost one under the mouse owns it, and a click
// raises it and gives it the keyboard.
desk_begin_frame :: () {
    if !desk.launcher {
        desk.launcher = desk_new_window(.LAUNCHER);
        desk.chat = desk_new_window(.CHAT);           // ときめき.exe's companion
        desk.chat.companion_of = desk.launcher.id;
        desk.chat.dock = .BELOW;
        desk.focus = desk.launcher.id;
    }
    files_load();
    files_poll();
    i := 0;
    while i < desk.wins.count {
        w := desk.wins[i];
        // (the launcher and its chat stay, closed: ときめき.exe opens them again)
        if w.closed && !w.save && w.kind != .LAUNCHER && w.kind != .CHAT { array_ordered_remove_by_index(*desk.wins, i); desk_free_window(w); continue; }
        if w.save && task_finished(w.save) { free_settings_task(w.save); w.save = null; }
        i += 1;
    }
    for desk.wins { it.last = it.rect; it.rect = .{}; }
    desk_track_places();
    desk.last_note = desk.note_rect;
    desk.note_rect = .{};
    desk.tip = "";
    for desk.wins  if it.kind == .NOTEPAD && !it.closed  notepad_poll(it);
    system_frame();
    if !desk_interactive() {
        menu_close();
        desk.pressed_item = 0;
        desk.dragging = false;
        desk.band = false;
        desk.drag.pending = false;
        desk.drag.active = false;
        desk.owner = 0;
        ui.keyboard_taken = false;
        return;
    }
    under := desk_window_under(input.mouse_x, input.mouse_y);
    desk.owner = ifx under then under.id else 0;
    drag_frame();
    if desk.modal && !desk_find(desk.modal)  desk.modal = 0;
    file_dialog_modal();
    if desk.modal {
        // Only the message box: a click anywhere else makes it flash.
        if (input.mouse_pressed || input.right_pressed) && desk.owner != desk.modal  desk.flash_until = ui.time + 0.45;
        desk.owner = ifx desk.owner == desk.modal then desk.modal else -1;
        return;
    }
    desk_resize_frame();
    if (input.mouse_pressed || input.right_pressed) && !menu_is_open() {
        if under { desk_raise(under); desk.focus = under.id; }
        else if contains(desk_area(), input.mouse_x, input.mouse_y)  desk.focus = 0;
    }
    desk_window_keys();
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
    focused := desk_find(desk.focus);
    launcher_focused := desk_visible(desk.launcher) && (desk.focus < 0 || (focused && group_root(focused) == desk.launcher));
    ui.keyboard_taken = desk_interactive() && (menu_is_open() || desk.modal != 0 || desk.renaming != 0 || !launcher_focused);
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

    if desk_interactive()  draw_drag_ghost();
    draw_calendar_popup();
    draw_balloons();
    if desk_interactive()  draw_menus();
    else menu_close();

    if desk.tip.count && !menu_is_open() && !desk.drag.active {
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
    draw_system_overlay();
    desk_end_frame();
}


// A title button, the title's menu, or a double click, for any window.
handle_title :: (w: *Desk_Win, pressed: Title_Button) {
    if pressed == {
      case .CLOSE;    desk_close(w);
      case .MAXIMIZE; desk_toggle_maximize(w);
      case .MINIMIZE; desk_minimize(w);
      case .MINI;     music_toggle_mini(w);
      case .MENU;     menu_open(.WINDOW, w.id, input.mouse_x, input.mouse_y);
    }
}

// --- The frame around a window opened on the desktop ---

// Its title bar (with the buttons its kind has), its menu bar, its contents
// and its status bar.
draw_app_window :: (w: *Desk_Win, r: Rect, active: bool) {
    S := ui_scale();
    c := win_class(w.kind);
    bars := window_menu_bar(w);
    has_menu := bars.count > 0;
    status, right := window_status(w, r);
    // A message box flashes when clicked around.
    lit := active;
    if desk.modal == w.id && ui.time < desk.flash_until  lit = cast(s64) (ui.time * 12) % 2 == 0;
    mini := win_is_mini(w);
    mini_button := ifx w.kind != .MUSIC || !music.lib.ok then Mini_Button.NONE else ifx mini then Mini_Button.TO_FULL else .TO_MINI;
    resizable := win_resizable(w);
    has_status := win_status(w);
    title_double := false;
    _, pressed := draw_desk_window(r, window_title(w), status, right, lit, tprint("win%", w.id),
                                   ifx w.maximized && !mini then null else *w.offset, ifx resizable then *w.maximized else null,
                                   has_status = has_status, close_only = !resizable && !mini, has_menu = has_menu,
                                   no_maximize = mini, mini = mini_button, double_clicked = ifx mini then *title_double else null);
    if title_double  pressed = .MINI;   // the mini player's title, double-clicked: back to the full player
    w.rect = r;
    if has_menu  draw_menu_bar(w, bars, menu_bar_rect(r));
    draw_window_body(w, desk_body(r, has_status, has_menu), active);
    if pressed == .CLOSE && w.kind == .MESSAGE  answer_message(w, .CANCEL);
    else handle_title(w, pressed);
}

menu_bar_rect :: (r: Rect) -> Rect {
    S := ui_scale();
    f := DESK_FRAME * S;
    return .{r.x + f, r.y + f + DESK_TITLE * S + 1 * S, r.w - 2 * f, DESK_MENUBAR * S};
}

// A menu bar: its menus' names, each opening its menu (menu.jai) when
// clicked; the mouse moving along an open bar opens the others.
draw_menu_bar :: (w: *Desk_Win, bars: [] Bar_Menu, bar: Rect) {
    S := ui_scale();
    draw_rect(bar, Desk.face);
    style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    x := bar.x + 2 * S;
    open_here := menu.open && menu.ctx == .BAR && menu.target == w.id;
    m_x, m_y := input.mouse_x, input.mouse_y;
    for b, i: bars {
        label, _ := mnemonic_split(b.label);
        r := Rect.{x, bar.y + 1 * S, text_width(label, style) + 16 * S, bar.h - 2 * S};
        if i < menu.bar_rects.count && open_here  menu.bar_rects[i] = r;
        hovered := !ui.blocked && input.mouse_inside && contains(r, m_x, m_y);
        if open_here && menu.bar_index == i  draw_bevel(r, sunken = true, face = Desk.face);
        else if hovered && !menu.open  draw_bevel(r, face = Desk.face);
        draw_mnemonic(b.label, r.x + 8 * S, r.y + (r.h - text_line_height(style)) / 2, style);
        if hovered && input.mouse_pressed && !menu.open  menu_open_bar(w, i, r);
        x += r.w;
    }
}

// --- Resizing by the edges ---

RESIZE_LEFT   :: 1;
RESIZE_RIGHT  :: 2;
RESIZE_TOP    :: 4;
RESIZE_BOTTOM :: 8;
RESIZE_BAND   :: 5.0;   // logical pixels each side of the frame's edge

// Which edges of a window the mouse is on (the topmost window there).
resize_edges_at :: (w: *Desk_Win, x: float, y: float) -> u8 {
    S := ui_scale();
    r := w.last;
    band := RESIZE_BAND * S;
    if !contains(inset(r, -band), x, y)  return 0;
    edges: u8;
    if x < r.x + band  edges |= RESIZE_LEFT;
    if x >= r.x + r.w - band  edges |= RESIZE_RIGHT;
    if y < r.y + band  edges |= RESIZE_TOP;
    if y >= r.y + r.h - band  edges |= RESIZE_BOTTOM;
    // The corners are easier to catch: a little further along each edge.
    corner := 16 * S;
    if edges & (RESIZE_LEFT | RESIZE_RIGHT) {
        if y < r.y + corner  edges |= RESIZE_TOP;
        if y >= r.y + r.h - corner  edges |= RESIZE_BOTTOM;
    }
    if edges & (RESIZE_TOP | RESIZE_BOTTOM) {
        if x < r.x + corner  edges |= RESIZE_LEFT;
        if x >= r.x + r.w - corner  edges |= RESIZE_RIGHT;
    }
    return edges;
}

edges_cursor :: (edges: u8) -> Cursor_Kind {
    lr := (edges & (RESIZE_LEFT | RESIZE_RIGHT)) != 0;
    tb := (edges & (RESIZE_TOP | RESIZE_BOTTOM)) != 0;
    if lr && tb {
        nwse := ((edges & RESIZE_LEFT) != 0 && (edges & RESIZE_TOP) != 0) || ((edges & RESIZE_RIGHT) != 0 && (edges & RESIZE_BOTTOM) != 0);
        return ifx nwse then Cursor_Kind.SIZE_NWSE else .SIZE_NESW;
    }
    if lr  return .SIZE_WE;
    return .SIZE_NS;
}

// The resize cursor on an edge; a press there starts a resize (and the
// press is used up, so nothing under the edge also gets it).
desk_resize_frame :: () {
    S := ui_scale();
    m_x, m_y := input.mouse_x, input.mouse_y;
    if desk.resizing {
        w := desk_find(desk.resizing);
        if !w || !input.mouse_down { desk.resizing = 0; if w  remember_window(w); return; }
        ui.cursor = edges_cursor(desk.resize_edges);
        c := win_class(w.kind);
        a := desk_area();
        r := desk.resize_from;
        dx, dy := m_x - desk.resize_mouse.x, m_y - desk.resize_mouse.y;
        min_w, min_h := c.min_w * S, c.min_h * S;
        e := desk.resize_edges;
        if e & RESIZE_RIGHT   r.w = max(min_w, desk.resize_from.w + dx);
        if e & RESIZE_BOTTOM  r.h = max(min_h, desk.resize_from.h + dy);
        if e & RESIZE_LEFT  { r.w = max(min_w, desk.resize_from.w - dx); r.x = desk.resize_from.x + desk.resize_from.w - r.w; }
        if e & RESIZE_TOP   { r.h = max(min_h, desk.resize_from.h - dy); r.y = desk.resize_from.y + desk.resize_from.h - r.h; }
        // Kept on the desktop.
        if r.x < a.x { r.w -= a.x - r.x; r.x = a.x; }
        if r.y < a.y { r.h -= a.y - r.y; r.y = a.y; }
        r.w = min(r.w, a.x + a.w - r.x);
        r.h = min(r.h, a.y + a.h - r.y);
        w.frame = .{(r.x - a.x) / S, (r.y - a.y) / S, r.w / S, r.h / S};
        w.offset = .{};
        return;
    }
    if menu.open || desk.modal || !input.mouse_inside  return;
    // The topmost window whose edge band is under the mouse.
    target: *Desk_Win;
    edges: u8;
    for desk.wins {
        if !desk_visible(it)  continue;
        if contains(it.last, m_x, m_y) { target = null; edges = 0; }   // inside a window in front: not the edge of one behind
        e := resize_edges_at(it, m_x, m_y);
        if e && win_resizable(it) && !it.maximized && it.last.w > 0 { target = it; edges = e; }
    }
    if !target  return;
    ui.cursor = edges_cursor(edges);
    if input.mouse_pressed {
        desk.resizing = target.id;
        desk.resize_edges = edges;
        desk.resize_from = target.last;
        desk.resize_mouse = .{m_x, m_y};
        desk_raise(target);
        desk.focus = target.id;
        input.mouse_pressed = false;   // used: no title drag, no click below
    }
}

// --- Where each kind of window was ---

Win_Memory :: struct {
    key:       string;   // heap
    frame:     Rect;     // logical, from the desktop's corner (the launcher and chat: their offset in x, y)
    maximized: bool;
}

window_memory :: (key: string) -> *Win_Memory {
    if !key.count  return null;
    for * desk.memory  if it.key == key  return it;
    return null;
}

set_window_memory :: (key: string, frame: Rect, maximized: bool) {
    if !key.count  return;
    m := window_memory(key);
    if !m { m = array_add(*desk.memory); m.key = copy_string(key); }
    if m.frame.x == frame.x && m.frame.y == frame.y && m.frame.w == frame.w && m.frame.h == frame.h && m.maximized == maximized  return;
    m.frame = frame;
    m.maximized = maximized;
    files_changed();
}

// A window's place and size now, kept for the next one of its kind.
remember_window :: (w: *Desk_Win) {
    S := ui_scale();
    c := win_class(w.kind);
    if !c.key.count || is_dialog(w.kind)  return;
    if w.kind == .LAUNCHER || is_companion(w) { set_window_memory(c.key, .{w.offset.x, w.offset.y, 0, 0}, false); return; }   // (a companion: from its docked place)
    a := desk_area();
    r := ifx w.last.w > 0 then w.last else w.home;
    if r.w <= 0 || a.w < 300 * S  return;
    frame := Rect.{(r.x - a.x) / S, (r.y - a.y) / S, r.w / S, r.h / S};
    if win_is_mini(w)  frame = .{w.frame.x + w.offset.x, w.frame.y + w.offset.y, w.frame.w, w.frame.h};   // the full window's place and size
    if w.maximized {
        // Maximized: its size from before is what's kept.
        m := window_memory(c.key);
        frame = ifx m then m.frame else w.frame;
    }
    set_window_memory(c.key, frame, w.maximized);
}

// Each frame: the open windows' places are kept once the mouse lets go
// (after a move or a resize).
desk_track_places :: () {
    if input.mouse_down || desk.resizing  return;
    for desk.wins  if !it.closed && !it.minimized && (it.last.w > 0 || it.kind == .LAUNCHER) && !(is_companion(it) && !desk_visible(it))  remember_window(it);
}

// desktop.ini's window=<key>|x|y|w|h|maximized lines.
window_memory_lines :: (b: *String_Builder) {
    for desk.memory  print_to_builder(b, "window=%|%|%|%|%|%\n", it.key, it.frame.x, it.frame.y, it.frame.w, it.frame.h, cast(s32) it.maximized);
}

read_window_record :: (value: string) {
    parts := split(value, "|",, allocator = temp);
    if parts.count < 6  return;
    if parts[0] == "chat"  return;   // the chat's place before it was docked (now "chat_dock"): dropped
    f: [4] float;
    for k: 0..3 { v, _ := string_to_float(parts[k + 1]); f[k] = v; }
    m, _ := string_to_int(parts[5]);
    set_window_memory(parts[0], .{f[0], f[1], f[2], f[3]}, m != 0);
    // The launcher and chat start where they were left.
    if parts[0] == "launcher" && desk.launcher  desk.launcher.offset = .{f[0], f[1]};
    if parts[0] == "chat_dock" && desk.chat  desk.chat.offset = .{f[0], f[1]};
}

// --- Keys for the windows ---

// Alt (alone) and F10 open the focused window's menu bar, Alt+letter the
// menu with that mnemonic.
desk_window_keys :: () {
    w := desk_find(desk.focus);
    if menu.open || desk.modal  return;
    for k: 0..input.key_count - 1  if input.keys[k] == .F1 { open_help(help_topic_for(w)); return; }
    if !w  return;
    bars := window_menu_bar(w);
    if !bars.count  return;
    open_first := false;
    for k: 0..input.key_count - 1  if input.keys[k] == .ALT || input.keys[k] == .F10  open_first = true;
    if input.alt_char {
        for b, i: bars {
            _, letter := mnemonic_split(b.label);
            if letter == input.alt_char { menu_open_bar(w, i, .{}, keyboard = true); return; }
        }
    }
    if open_first  menu_open_bar(w, 0, .{}, keyboard = true);
}

// Alt+F4: the active window closes; with none (or only the launcher), Shut
// Down asks, as on a desktop.
desk_alt_f4 :: () {
    if menu.open { menu_close(); return; }
    modal := desk_find(desk.modal);
    if modal { answer_message(modal, .CANCEL); return; }
    // The focused window (a companion on its own, an owner with its companions).
    focused := desk_find(desk.focus);
    if focused && desk_visible(focused) { desk_close(focused); return; }
    desk_do(.SHUT_DOWN);
}
