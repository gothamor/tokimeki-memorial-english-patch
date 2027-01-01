// The game's Esc window: Game Properties over the paused game, in the
// ときめき OS look. The launcher's play mode (`TokimekiPatcher.exe --play`)
// runs the game in its own process with all of this code inside, so the
// window is built from the desk's own parts: its frame and title bar
// (draw_desk_window), its property sheet and gel buttons, the launcher's
// Game Properties pages (control.jai: the TV and its adjustments, the
// window, the controls) and Notepad's editor (notepad.jai,
// draw_note_text) for the desktop's notes.
//
// It plugs into the game through native/src/render/overlay.jai's
// `game_menu_hooks`: the presenter calls gm_draw after the picture and the
// CRT, on its own Direct3D device (the launcher's renderer drawing into
// the game's back buffer, renderer_init_shared), and the game window hands
// its mouse and keyboard messages to the launcher's `input`
// (input_handle_message) while the window is open.
//
// Settings change the game at once (the game behind is the preview) and
// are written to settings.ini when the mouse lets go, as the launcher's
// Apply writes them; the launcher reads them back when the game ends.
// Notes are the .txt files in the desktop's folder
// (%APPDATA%\TokimekiPatcher\Desktop, beside settings.ini), saved when
// another note is chosen, the tab changes or the window closes, or with
// Save (Ctrl+S); the launcher looks at the folder again after the game.
//
// Keys: Esc (or the title bar's ×) goes back to the game, Alt+F4 quits as
// the window's close does. Gamepads: Start or × back to the game, L1/R1
// change the tab.

// The game behind the window is dimmed (the TV page's "Dim the game";
// for this session).
game_menu_dim := true;

game_menu_install :: () {
    desk_in_game = true;
    h := *game_menu_hooks;
    h.draw    = gm_draw;
    h.message = gm_message;
    h.cursor  = gm_cursor;
    h.opened  = gm_opened;
    h.closing = gm_closing;
    h.pad     = gm_pad;
}

#load "memory_album.jai";

#scope_file

GM_TABS :: string.["TV", "Display", "Controls", "Play", "Memory Album", "Notes"];
GM_ALBUM_TAB :: 4;
GM_NOTES_TAB :: 5;
GM_W :: 640.0;   // the window, logical pixels
GM_H :: 600.0;

gm: struct {
    ready:     bool;
    win:       Desk_Win;       // the pages' window (control.jai reads its crt, tab, id)
    note:      Desk_Win;       // the Notes tab's editor
    offset:    Desk_Offset;    // moved by its title bar
    last_time: float64;
    card:      Rect;           // where it was drawn

    // What the game had when the pages last changed it: a change made
    // another way (F4, F5, Shift+F4, F11) shows on the pages.
    applied_crt:   Crt_Preset;
    applied_white: Crt_White;
    applied_curve: bool;
    applied_full:  bool;
    dirty:     bool;           // settings changed, not written yet

    desktop:   string;         // heap: the desktop's folder ("" none)
    notes:     [..] string;    // heap: the notes, from the desktop's folder ("Dates/Shiori.txt")
    current:   s64 = -1;       // the note shown
    name:      Text_Edit;      // its name, to rename it
    naming:    bool;           // the name box has the keyboard
    note_problem: string;      // heap: why a note couldn't be written or renamed
    notes_scroll, notes_grab: float;
    listed:    bool;           // the notes were looked for since the window opened
}

#if OS == .WINDOWS {
    user32_gm :: #system_library "user32";
    gm_dpi_for :: (hwnd: HWND) -> u32 #foreign user32_gm "GetDpiForWindow";

    gm_message :: (e: *Os_Event) -> bool {
        // A hidden window (--hidden, the harness posting its clicks) is never
        // under the mouse: Windows says the mouse left right after every move.
        if e.msg == 0x02A3 /* WM_MOUSELEAVE */ && runtime.screen.hidden  return true;
        return input_handle_message(e.hwnd, e.msg, e.wparam, e.lparam);
    }

    gm_cursor :: () -> *void { return ui_cursor_handle(); }

    // The game window's DPI.
    gm_dpi :: () -> u32 { return gm_dpi_for(game_window.hwnd); }

    // The mouse where it is (it may not move before the first click).
    gm_find_mouse :: () {
        pt: POINT;
        GetCursorPos(*pt);
        ScreenToClient(game_window.hwnd, *pt);
        input.mouse_x = cast(float) pt.x;
        input.mouse_y = cast(float) pt.y;
        input.mouse_inside = pt.x >= 0 && pt.y >= 0 && pt.x < game_window.width && pt.y < game_window.height;
    }
} else #if OS == .LINUX {
    gm_message :: (e: *Os_Event) -> bool { return input_handle_os_event(e); }

    // The CSS name of the cursor the UI asked for (a literal: it ends in a
    // zero), which the game's window shows (game_window_linux.jai).
    gm_cursor :: () -> *void {
        css := cursor_names(chrome_cursor);
        return css.data;
    }

    gm_dpi :: () -> u32 { return game_window_dpi(); }

    // The mouse where it is (it may not move before the first click).
    gm_find_mouse :: () {
        x, y, inside := game_window_mouse();
        input.mouse_x, input.mouse_y, input.mouse_inside = x, y, inside;
    }
} else {
    gm_message :: (e: *Os_Event) -> bool { return input_handle_event(e.event, game_window_view()); }

    gm_cursor :: () -> *void { input_show_cursor(); return null; }

    gm_dpi :: () -> u32 {
        scale := ifx game_window.hwnd then objc_msg(game_window.hwnd, "backingScaleFactor", float64) else 1;
        return cast(u32) (96 * scale + 0.5);
    }

    gm_find_mouse :: () { input_mouse_over(game_window_view()); }
}

gm_opened :: () {
    // The settings as the game has them now (the function keys may have
    // changed them since last time).
    gm.win.id = 1;
    gm.note.id = 2;
    gm.win.kind = .PANEL;
    gm.win.item = cast(s64) Panel.GAME + 1;
    gm.win.crt = cast(s32) crt_preset;
    game_panel.looks = crt_looks;
    game_panel.white = crt_white;
    game_panel.curvature = crt_curvature;
    game_panel.settings = game_settings;
    game_panel.settings.fullscreen = game_window.fullscreen;
    game_panel.capture = -1;
    game_panel.note = "";
    gm.applied_crt, gm.applied_white, gm.applied_curve, gm.applied_full = crt_preset, crt_white, crt_curvature, game_window.fullscreen;
    gm.listed = false;
    menu_close();
    gm_find_mouse();
    input.mouse_down = false;
    gm.last_time = seconds_since_init();
}

gm_closing :: () {
    album_close();
    if gm.naming { gm_rename_note(); gm.naming = false; }
    gm_save_note();
    if gm.dirty { game_settings_save(); gm.dirty = false; }
    menu_close();
    game_panel.capture = -1;
    input_end_frame();
    input.mouse_down = false;
}

gm_pad :: (buttons: u16, pressed: u16) {
    if pressed & (PAD_START | PAD_CROSS) && game_panel.capture < 0 && !menu_is_open() { overlay_close_menu(); return; }
    n := cast(s32) GM_TABS.count;
    if pressed & PAD_L1  gm_set_tab((gm.win.tab + n - 1) % n);
    if pressed & PAD_R1  gm_set_tab((gm.win.tab + 1) % n);
}

gm_set_tab :: (tab: s32) {
    if tab == gm.win.tab  return;
    if gm.win.tab == GM_NOTES_TAB  gm_save_note();
    if gm.win.tab == GM_ALBUM_TAB  album_close();
    gm.win.tab = tab;
    game_panel.capture = -1;
}

// --- Each frame ---

gm_draw :: (target: *Overlay_Target, width: s32, height: s32) {
    if !gm.ready {
        #if OS == .WINDOWS     shared := renderer_init_shared(target.device, target.ctx);
        else #if OS == .LINUX  shared := renderer_init_shared();   // (the game's device: one per process)
        else                   shared := renderer_init_shared(target.device, target.queue);
        if !shared || !text_init() {
            // No window then: tkn's "Paused" card instead.
            print("Couldn't start the Esc window's renderer; showing the plain one\n");
            game_menu_hooks = .{};
            return;
        }
        if game_settings_path.count  gm.desktop = copy_string(path_combine(path_strip_filename(game_settings_path), "Desktop"));
        gm.note.edit.multiline = true;
        gm.name.max = 120;
        gm.ready = true;
    }
    now := seconds_since_init();
    dt := cast(float) clamp(now - gm.last_time, 0, 1.0 / 20.0);
    gm.last_time = now;

    // The UI's size: the monitor's scale, smaller if the game's window is.
    dpi := gm_dpi();
    if !dpi  dpi = 96;
    fit := min(width / (GM_W + 24), height / (GM_H + 24));
    window_dpi = cast(u32) (max(min(dpi / 96.0, fit), 0.5) * 96);
    window_w = width;
    window_h = height;

    array_reset_keeping_memory(*draw_list);
    global_alpha = 1;
    clip_rect = NO_CLIP;
    menu_was_open := menu_is_open();
    ui.keyboard_taken = menu_was_open || game_panel.capture >= 0 || (gm.win.tab == GM_NOTES_TAB && gm.current >= 0) || gm.naming;
    ui_begin_frame(dt);
    gm_sync_from_game();

    S := ui_scale();
    W := cast(float) width;
    H := cast(float) height;
    // The game, dimmed under a pale cyan veil with the desk's scanlines
    // (unless the TV page's "Dim the game" is off: the CRT seen as it is).
    if game_menu_dim {
        draw_rect(.{0, 0, W, H}, rgb(0x05303D, 0.42), fill_bottom = rgb(0x05303D, 0.62));
        draw_shape(.SCANLINES, .{0, 0, W, H}, .{fill = TRANSPARENT, border_color = rgb(0xA4E6EE, 0.06), p1 = 3 * S});
    }

    base := Rect.{(W - GM_W * S) / 2, (H - GM_H * S) / 2, GM_W * S, GM_H * S};
    card := desk_place(base, *gm.offset);
    gm.card = card;
    desk.focus = gm.win.id;
    desk.modal = 0;
    desk.owner = ifx contains(card, input.mouse_x, input.mouse_y) then gm.win.id else 0;

    ui.blocked = menu_was_open;
    status, status_right := gm_status();
    _, pressed := draw_desk_window(card, "Game Properties", status, status_right, true, "game-menu", *gm.offset, close_only = true);
    body := desk_body(card, has_status = true);
    draw_rect(body, Desk.face);
    salt := hash_id("game-menu");
    tab := gm.win.tab;
    page := desk_property_sheet(body, GM_TABS, *tab, salt);
    gm_set_tab(tab);
    if gm.win.tab == {
      case 0; draw_crt_page(*gm.win, page, salt);
      case 1; draw_window_page(*gm.win, page, salt);
      case 2; draw_controls_page(*gm.win, page, salt);
      case 3; draw_play_page(*gm.win, page, salt);
      case GM_ALBUM_TAB; draw_memory_album(page, salt);
      case;   gm_draw_notes(page, salt);
    }

    // Quit at the left, back to the game at the right.
    bw := 150 * S;
    by := body.y + body.h - 40 * S;
    quit := button("Quit Game", .{body.x + 8 * S, by, 120 * S, 28 * S}, .GEL_SMALL, "gm");
    back := button("Back to Game", .{body.x + body.w - 8 * S - bw, by, bw, 28 * S}, .GEL_SMALL, "gm");
    ui.blocked = false;

    gm_apply_to_game();

    draw_menus();   // the drop-downs' choices
    ui_end_frame();

    // Esc goes back (not while a drop-down is open, nor while a key box is
    // waiting: then it's theirs); Alt+F4 quits.
    esc := false;
    for k: 0..input.key_count - 1 {
        if input.keys[k] == .ESCAPE  esc = true;
        if input.keys[k] == .F4 && input.alt  quit = true;
    }
    if esc && !menu_was_open && !menu_is_open() && game_panel.capture < 0  back = true;
    if pressed == .CLOSE  back = true;
    // Play and Memory Album both select the slot through gm_apply_to_game.
    if game_panel.state_action != .NONE {
        state_request(game_panel.state_action);
        game_panel.state_action = .NONE;
        back = true;
    }

    // Closing frees the album's images. Don't record a draw using them
    // in the presenter's command buffer, which hasn't been submitted yet.
    if quit { overlay_quit_game(); return; }
    if back { overlay_close_menu(); return; }
    #if OS == .WINDOWS     renderer_draw_over(target.rtv, width, height, draw_list, ui.time);
    else #if OS == .LINUX  renderer_draw_over(cast(VkImageView) target.view, cast(VkFormat) target.format, cast(VkCommandBuffer) target.command_buffer, width, height, draw_list, ui.time);
    else                   renderer_draw_over(target.texture, target.command_buffer, width, height, draw_list, ui.time);
    input_end_frame();
}

gm_status :: () -> string, string {
    now := to_calendar(current_time_consensus(), .LOCAL);
    clock := clock_text(now, files.display.clock_24h);
    if gm.win.tab == GM_NOTES_TAB {
        if gm.note_problem.count  return gm.note_problem, clock;
        if gm.current < 0  return "Your desktop's notes", clock;
        if notepad_modified(*gm.note)  return "Changed: kept when you go back to the game", clock;
        return "Saved", clock;
    }
    return "The game is paused. Esc goes back to it.", clock;
}

// The pages show what the game has, when something else changed it.
gm_sync_from_game :: () {
    if crt_preset != gm.applied_crt     gm.win.crt = cast(s32) crt_preset;
    if crt_white != gm.applied_white    game_panel.white = crt_white;
    if crt_curvature != gm.applied_curve  game_panel.curvature = crt_curvature;
    if game_window.fullscreen != gm.applied_full  game_panel.settings.fullscreen = game_window.fullscreen;
}

// The pages' settings into the game, at once; settings.ini when the mouse
// lets go (not on every step of a slider).
gm_apply_to_game :: () {
    changed := false;
    if gm.win.crt != cast(s32) crt_preset { crt_set_preset(cast(Crt_Preset) gm.win.crt); changed = true; }
    for * look, i: crt_looks  if crt_look_differs(*game_panel.looks[i], look) { look.* = game_panel.looks[i]; crt_settings_serial += 1; changed = true; }
    if game_panel.white != crt_white { crt_set_white(game_panel.white); changed = true; }
    if game_panel.curvature != crt_curvature { crt_set_curvature(game_panel.curvature); changed = true; }

    a := *game_panel.settings;
    b := *game_settings;
    if a.fullscreen != game_window.fullscreen { toggle_fullscreen(save = false); changed = true; }
    b.fullscreen = game_window.fullscreen;
    a.fullscreen = game_window.fullscreen;
    if a.window_scale != b.window_scale {
        b.window_scale = a.window_scale;
        game_window_set_scale(b.window_scale);
        changed = true;
    }
    if a.mouse != b.mouse { b.mouse = a.mouse; changed = true; }
    if memcmp(a.keys.data, b.keys.data, size_of(type_of(a.keys))) != 0 { b.keys = a.keys; changed = true; }
    if memcmp(a.pad.data, b.pad.data, size_of(type_of(a.pad))) != 0 { b.pad = a.pad; changed = true; }
    if game_settings_options_differ(a, b) { game_settings_copy_options(b, a); changed = true; }
    if changed  gm.dirty = true;
    if gm.dirty && !input.mouse_down { game_settings_save(); gm.dirty = false; }
    gm.applied_crt, gm.applied_white, gm.applied_curve, gm.applied_full = crt_preset, crt_white, crt_curvature, game_window.fullscreen;
}

// --- Notes ---

// The notes in the desktop's folder, all the way down ("Dates/Shiori.txt").
gm_list_notes :: () {
    for gm.notes  free(it);
    array_reset(*gm.notes);
    gm.listed = true;
    if !gm.desktop.count  return;
    walk :: (dir: string, prefix: string, depth: s64) {
        if depth > 8  return;
        Entry :: struct { name: string; dir: bool; };
        entries: [..] Entry;
        entries.allocator = temp;
        visit_files(dir, false, *entries, (info: *File_Visit_Info, entries: *[..] Entry) {
            array_add(entries, .{copy_string(info.short_name,, temp), info.is_directory});
        }, visit_files = true, visit_directories = true);
        for e: entries {
            if e.name == "." || e.name == ".."  continue;
            rel := ifx prefix.count then tprint("%/%", prefix, e.name) else e.name;
            if e.dir  walk(path_combine(dir, e.name), rel, depth + 1);
            else if ends_with_nocase(e.name, ".txt")  array_add(*gm.notes, copy_string(rel));
        }
    }
    walk(gm.desktop, "", 0);
    compare :: (a: string, b: string) -> s64 {
        // The desktop's own notes first, then the folders'.
        da := find_index_from_left(a, #char "/") >= 0;
        db := find_index_from_left(b, #char "/") >= 0;
        if da != db  return ifx da then 1 else -1;
        return compare_nocase(a, b);
    }
    quick_sort(gm.notes, compare);
}

gm_note_path :: (rel: string) -> string { return path_combine(gm.desktop, rel); }

gm_open_note :: (index: s64) {
    gm_save_note();
    gm.naming = false;
    gm.current = -1;
    if index < 0 || index >= gm.notes.count  return;
    text, ok := read_entire_file(gm_note_path(gm.notes[index]), log_errors = false);
    if !ok { gm_problem(tprint("Couldn't read %.", gm.notes[index])); return; }
    defer free(text);
    te_set(*gm.note.edit, text);
    te_select(*gm.note.edit, 0, 0);
    gm.note.edit.changed = false;
    gm.note.modified = false;
    gm.note.scroll = 0;
    gm.note.scroll_x = 0;
    gm.note.opened_at = ui.time;
    gm.current = index;
    te_set(*gm.name, gm_note_title(gm.notes[index]));
    gm_problem("");
}

// Writes the note shown, if it changed.
gm_save_note :: () {
    if gm.current < 0 || gm.current >= gm.notes.count || !notepad_modified(*gm.note)  return;
    if write_entire_file(gm_note_path(gm.notes[gm.current]), te_string(*gm.note.edit)) {
        gm.note.edit.changed = false;
        gm.note.modified = false;
    } else gm_problem(tprint("Couldn't save %.", gm.notes[gm.current]));
}

gm_problem :: (text: string) {
    free(gm.note_problem);
    gm.note_problem = copy_string(text);
}

// "Dates/Shiori.txt" is "Shiori".
gm_note_title :: (rel: string) -> string {
    name := rel;
    slash := find_index_from_right(name, #char "/");
    if slash >= 0  name = slice(name, slash + 1, name.count - slash - 1);
    if ends_with_nocase(name, ".txt")  name.count -= 4;
    return name;
}

gm_new_note :: () {
    if !gm.desktop.count  return;
    gm_save_note();
    os_make_directory(gm.desktop);
    name := "Game notes.txt";
    n := 2;
    while os_path_kind(gm_note_path(name)) != .NONE { name = tprint("Game notes (%).txt", n); n += 1; }
    if !write_entire_file(gm_note_path(name), "") { gm_problem("Couldn't make a new note in the desktop's folder."); return; }
    gm_list_notes();
    for gm.notes  if it == name { gm_open_note(it_index); break; }
}

// Renames the note shown to what's in its name box (in its own folder).
gm_rename_note :: () {
    if gm.current < 0  return;
    rel := gm.notes[gm.current];
    wanted := trim(te_string(*gm.name));
    if !wanted.count || wanted == gm_note_title(rel) { te_set(*gm.name, gm_note_title(rel)); return; }
    for c: cast([] u8) wanted  if c == #char "/" || c == #char "\\" || c == #char ":" || c == #char "*" || c == #char "?" || c == #char "\"" || c == #char "<" || c == #char ">" || c == #char "|" {
        gm_problem("A note's name can't have any of / \\ : * ? \" < > |");
        return;
    }
    slash := find_index_from_right(rel, #char "/");
    folder := ifx slash >= 0 then slice(rel, 0, slash + 1) else "";
    to := tprint("%1%2.txt", folder, wanted);
    if os_path_kind(gm_note_path(to)) != .NONE { gm_problem(tprint("There's already a note called %.", wanted)); return; }
    gm_save_note();
    if !file_move(gm_note_path(rel), gm_note_path(to)) { gm_problem("Couldn't rename the note."); return; }
    keep := copy_string(to,, temp);
    gm_list_notes();
    gm.current = -1;
    for gm.notes  if it == keep { gm.current = it_index; break; }
    gm_problem("");
}

gm_draw_notes :: (page: Rect, salt: u64) {
    S := ui_scale();
    if !gm.listed {
        gm_list_notes();
        if gm.current < 0 && gm.notes.count  gm_open_note(0);
    }
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 14 * S;
    y := page.y + 14 * S;
    right := page.x + page.w - 14 * S;
    list_w := 180 * S;

    if !gm.desktop.count {
        draw_text("The desktop's notes are only here when the game is played from ときめき.exe.", x, y, soft);
        return;
    }

    // The list of notes.
    desk_heading("NOTES", x, y, x + list_w);
    y += 22 * S;
    list := Rect.{x, y, list_w, page.y + page.h - 14 * S - 36 * S - y};
    draw_field(list, rgb(0xFFFFFF));
    rh := 24 * S;
    inner := inset(list, 2 * S);
    sb_w := 16 * S;
    rows := gm.notes.count;
    visible := max(1, cast(s64) (inner.h / rh));
    if rows > visible {
        if input.wheel != 0 && contains(inner, input.mouse_x, input.mouse_y) && !ui.blocked  gm.notes_scroll -= input.wheel * rh;
        draw_v_scrollbar(.{inner.x + inner.w - sb_w, inner.y, sb_w, inner.h}, *gm.notes_scroll, *gm.notes_grab, rows * rh, inner.h, rh, hash_id("notes-sb", salt));
    } else gm.notes_scroll = 0;
    row_w := ifx rows > visible then inner.w - sb_w else inner.w;
    {
        push_clip(inner);
        for rel, i: gm.notes {
            r := Rect.{inner.x, inner.y + i * rh - gm.notes_scroll, row_w, rh};
            if r.y + r.h < inner.y || r.y > inner.y + inner.h  continue;
            clicked, a := interact(hash_id(tprint("note%", i), salt), r, focusable = false);
            if clicked && i != gm.current  gm_open_note(i);
            selected := i == gm.current;
            if selected  draw_rect(r, Desk.aqua_dark);
            else if a.hover.value > 0.01  draw_rect(r, rgb(0x2C8FD6, 0.10 * a.hover.value));
            draw_icon_glyph(.TEXT, r.x + 14 * S, r.y + 3 * S, 18 * S);
            s := style;
            if selected  s.color = rgb(0xFFFFFF);
            label := gm_note_title(rel);
            slash := find_index_from_right(rel, #char "/");
            if slash >= 0  label = tprint("% (%)", label, slice(rel, 0, slash));
            draw_text(ellipsize_middle(label, r.w - 34 * S, s), r.x + 28 * S, r.y + (rh - text_line_height(s)) / 2, s);
        }
    }
    if !gm.notes.count  draw_text("No notes yet.", inner.x + 8 * S, inner.y + 6 * S, soft);
    if button("New Note", .{x, list.y + list.h + 8 * S, list_w, 28 * S}, .GEL_SMALL, "gm-notes")  gm_new_note();

    // The note: its name, then its text.
    ex := x + list_w + 14 * S;
    ew := right - ex;
    y = page.y + 14 * S;
    if gm.current < 0 {
        draw_text("Choose a note, or make a new one. Notes are the .txt files on", ex, y + 30 * S, soft);
        draw_text("ときめき OS's desktop: they're there after the game too.", ex, y + 30 * S + text_line_height(soft), soft);
        return;
    }
    draw_text("Name:", ex, y + 5 * S, style);
    name_x := ex + 50 * S;
    save_w := toolbar_button_width("Save");
    name_box := Rect.{name_x, y, ew - 50 * S - save_w - 8 * S, 26 * S};
    if input.mouse_pressed && !ui.blocked {
        was := gm.naming;
        gm.naming = contains(name_box, input.mouse_x, input.mouse_y);
        if was && !gm.naming  gm_rename_note();
    }
    // This frame's keys and typing are the name box's while it has them,
    // also on the frame Enter or Esc gives them back (not the note's).
    naming := gm.naming;
    keys := desk_text_field(*gm.name, name_box, gm.naming);
    if gm.naming && (keys.enter || keys.escape) {
        if keys.escape  te_set(*gm.name, gm_note_title(gm.notes[gm.current]));
        else gm_rename_note();
        gm.naming = false;
        input.key_count = 0;   // (Esc stays in the box: it doesn't close the window)
        input.text_count = 0;
    }
    if toolbar_button(.{name_box.x + name_box.w + 6 * S, y - 1 * S, save_w, 28 * S}, "Save", .FLOPPY, notepad_modified(*gm.note), hash_id("gm-save", salt))
        gm_save_note();
    y += 34 * S;
    text_box := Rect.{ex, y, ew, page.y + page.h - 14 * S - y};
    focused := !naming && !ui.blocked && !menu_is_open();
    if focused  for k: 0..input.key_count - 1  if input.ctrl && input.keys[k] == .S  gm_save_note();
    draw_note_text(*gm.note, text_box, focused, menus = false);
    notepad_poll(*gm.note);
}
