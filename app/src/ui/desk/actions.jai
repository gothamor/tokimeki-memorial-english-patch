// What things do on the desktop: every action of the icons, menus, buttons
// and keys (desk_do), and what each icon opens.

// --- What things do ---

// The Music Player's or Image Viewer's folder in Windows ("" when there's
// none: the screenshot harness).
media_folder :: (w: *Desk_Win) -> string {
    if w.kind == .MUSIC         return music.lib.folder;
    if w.kind == .IMAGE_VIEWER  return pictures.lib.folder;
    return "";
}

// The file holding the selected track (a song is one of the game's files:
// a .SEQ, which may hold several songs, or a stream in BGM378.xa, or CD
// audio in track02.pcm), or the shown or selected picture's PNG.
media_item_file :: (w: *Desk_Win) -> string {
    path: string;
    if w.kind == .MUSIC  path = music_track_file(music.selected);
    if w.kind == .IMAGE_VIEWER && w.pics  path = pictures_item_file(w.pics);
    if !path.count || os_path_kind(path) != .FILE  return "";
    return path;
}

Desk_Action :: enum u8 {
    NONE;
    // The launcher's
    DISC; EJECT; PLAY; BUILD; REBUILD; SAVES; CARD; PATCHER; WEB; SHUT_DOWN; CONFIRM_SHUT_DOWN; LAUNCHER;
    // Desktop items
    OPEN_ITEM; RENAME; DELETE; PROPERTIES; EMPTY_TRASH; RESTORE; DELETE_FOR_GOOD;
    NEW_NOTE; NOTEPAD; PICTURES; ALBUM; MUSIC; MUSIC_EXTRACT; MUSIC_MINI; MUSIC_VISUALS;
    ARRANGE_NAME; ARRANGE_TYPE; AUTO_ARRANGE; LINE_UP; REFRESH; UNDO_DELETE; DISPLAY_PROPERTIES; SELECT_ALL;
    // Windows
    WIN_RESTORE; WIN_MINIMIZE; WIN_MAXIMIZE; WIN_CLOSE;
    WIN_COMPANION;   // target: (owner id << 8) | (COMPANIONS index + 1)
    WIN_DOCK;
    CASCADE; TILE_H; TILE_V; MINIMIZE_ALL;
    // Text
    TEXT_UNDO; TEXT_CUT; TEXT_COPY; TEXT_PASTE; TEXT_DELETE; TEXT_SELECT_ALL;
    NEW_NOTE_WINDOW; SAVE_NOTE; TIME_DATE; WORD_WRAP; OPEN_NOTE; SAVE_NOTE_AS;
    // The apps' menu bars
    ABOUT; ZOOM_IN; ZOOM_OUT; ZOOM_FIT; ZOOM_ACTUAL; TRASH_RESTORE; TRASH_DELETE; TRASH_PROPERTIES;
    // Files and folders
    NEW_FOLDER; CUT; COPY; PASTE; UNDO; EXPLORE; MY_COMPUTER; CONTROL_PANEL; SAVES_IN_WINDOWS;
    // A folder window's (target: the window)
    EX_OPEN; EX_CUT; EX_COPY; EX_PASTE; EX_DELETE; EX_RENAME; EX_PROPERTIES; EX_NEW_FOLDER; EX_NEW_NOTE;
    EX_VIEW_ICONS; EX_VIEW_LIST; EX_VIEW_DETAILS; EX_SELECT_ALL; EX_UP; EX_BACK;
    // Phase 3's apps
    FIND_TEXT; FIND_NEXT; REPLACE_TEXT; HELP_TOPICS; RUN; FIND_FILES; CALCULATOR; MINES;
    MINES_NEW; MINES_BEGINNER; MINES_INTERMEDIATE; MINES_EXPERT; MINES_BEST; CALC_COPY; CALC_PASTE; TASKBAR_PROPERTIES;
    // The Save Viewer's (target: its window)
    CARD_IMPORT; SAVES_OPEN; SAVES_CARD1; SAVES_CARD2; SAVES_REFRESH;
    // Add/Remove Programs (apps/install.jai), Updates (apps/updates.jai)
    INSTALL_PANEL; UPDATE_PANEL; UPDATE_NOW; UPDATE_RESTART;
    TRANSLATION_PANEL;
    ABOUT_APP;   // Start ▸ About (apps/about.jai)
    // The Music Player's and Image Viewer's files (target: the window)
    MEDIA_OPEN; MEDIA_SHOW_FILE; MEDIA_OPEN_FOLDER;
    // The Image Viewer's
    IMAGE_VIEWER; IMAGE_EXTRACT; IMG_THUMBNAILS; IMG_PREV; IMG_NEXT; IMG_SMOOTH; IMG_COPY;
    SUBMENU;
    DROPDOWN_PICK;   // a drop-down's choice (menu_do reads it, never desk_do)
}

// Does an action. `target`: an item's uid or a window's id; `from`: where a
// window opens from; `at`: where on the desktop (a new note).
desk_do :: (action: Desk_Action, target := 0, from := Rect.{}, at_x := -1.0, at_y := -1.0) {
    busy := native_busy();
    need_disc :: () #expand { nat_say("First I need your game: double-click the CD-ROM, or drop the disc image on me.", important = true); }
    item := find_item(target);
    w := desk_find(target);
    if action == {
      case .DISC;
        if nat.build  nat_say("Not right now, I'm building! Let me finish first.", important = true);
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
        if nat.play                     nat_say("The game's already running, in its own window ♥", important = true);
        else if nat.build               nat_say("Still building! Just a little longer.", important = true);
        else if !nat.has_check          need_disc();
        else if nat.state == .CURRENT   start_play();
        else                            start_build();
      case .BUILD; #through;
      case .REBUILD;
        if busy                 nat_say("Not right now, I'm busy! Let me finish first.", important = true);
        else if !nat.has_check  need_disc();
        else                    start_build(fresh = action == .REBUILD);
      case .LAUNCHER; open_launcher(from);
      case .SAVES;   open_explorer(.SAVES, from = from);
      case .SAVES_IN_WINDOWS; open_folder(nat.saves_dir);
      case .CARD;   open_save_viewer(from = from);
      case .ALBUM;  desk_open_window(.ALBUM, from = from);
      case .CARD_IMPORT;
        if nat.play  nat_say("The game is using the memory cards right now. Import one after you quit it.", important = true);
        else if nat.dialog_task || app.dialog_task  window_focus_popup();
        else nat.dialog_task = start_dialog_task(.CARD, "Choose a memory card file to import (.mcd, .mcr or .gme)", app.last_folder);
      case .SAVES_OPEN;
        if nat.dialog_task || app.dialog_task  window_focus_popup();
        else nat.dialog_task = start_dialog_task(.CARD_VIEW, "Choose a memory card file to look at (.mcd, .mcr or .gme)", app.last_folder);
      case .SAVES_CARD1; open_save_viewer(slot = 1);
      case .SAVES_CARD2; open_save_viewer(slot = 2);
      case .SAVES_REFRESH;
        if w && w.kind == .SAVES_VIEWER && w.saves  saves_set_source(w.saves, copy_string(w.saves.path,, temp), w.saves.slot);
      case .PATCHER; set_mode(.PATCH);
      case .WEB;     open_url(PROJECT_URL);
      case .ABOUT_APP; open_about(from);
      case .SHUT_DOWN;
        open_shutdown();
      case .CONFIRM_SHUT_DOWN;
        play_system_sound(.SHUT_DOWN);
        input.close_requested = true;

      case .OPEN_ITEM;
        if item  open_item(item, from);
      case .RENAME;
        if item && item_renamable(item)  start_rename(item);
      case .DELETE;
        trash_selected();
      case .NEW_FOLDER;
        x, y := at_x, at_y;
        if x < 0 { a := desk_area(); x = a.x + a.w / 2; y = a.y + a.h / 2; }
        it := create_item(.FOLDER, 0, x, y);
        if it { deselect_all(); it.selected = true; desk.focus = 0; start_rename(it); }
        else desk_message(.ERROR, "Error", "Couldn't create a folder in the Desktop folder.");
      case .CUT; #through;
      case .COPY;
        uids: [..] s64;
        uids.allocator = temp;
        for files.items  if it.selected && item_on_desk(it) && item_is_file(it)  array_add(*uids, it.uid);
        clip_set(uids, cut = action == .CUT);
      case .PASTE;   clip_paste(0, at_x, at_y);
      case .UNDO;    undo_last();
      case .EXPLORE; if item && item.kind == .FOLDER  open_explorer(.FOLDER, item.uid, from = from);
      case .MY_COMPUTER; open_explorer(.COMPUTER, from = from);
      case .CONTROL_PANEL; desk_open_window(.CONTROL, from = from);
      case .TRANSLATION_PANEL;
        set_mode(.NATIVE);
        desk_system.open_translations = true;
      case .TASKBAR_PROPERTIES; open_panel(.TASKBAR, from);
      case .INSTALL_PANEL; open_panel(.PROGRAMS, from);
      case .UPDATE_PANEL;  open_panel(.UPDATES, from);
      case .UPDATE_NOW;
        if updater.state == .AVAILABLE && !updater.problem.count  update_install();
        open_panel(.UPDATES, from);
      case .UPDATE_RESTART;
        refused := update_restart();
        if refused.count  desk_message(.INFO, "Updates", refused);
      case .MEDIA_OPEN;
        if w && w.kind == .MUSIC && music.selected >= 0  music_play(music.selected);
        if w && w.kind == .IMAGE_VIEWER && w.pics && !w.pics.viewing && w.pics.selected >= 0  pictures_show(w.pics, w.pics.selected);
      case .MEDIA_SHOW_FILE;
        if w { path := media_item_file(w); if path.count  show_in_explorer(path); }
      case .MEDIA_OPEN_FOLDER;
        if w { folder := media_folder(w); if folder.count  open_folder(folder); }
      case .FIND_TEXT;     if w && w.kind == .NOTEPAD  find_open(w, replace = false);
      case .REPLACE_TEXT;  if w && w.kind == .NOTEPAD  find_open(w, replace = true);
      case .FIND_NEXT;
        if w && w.kind == .NOTEPAD {
            if find_memory.what.count  find_next(w, report = true);
            else find_open(w, replace = false);
        }
      case .HELP_TOPICS; open_help(help_topic_for(w), from);
      case .RUN;         open_run();
      case .FIND_FILES;  open_find();
      case .CALCULATOR;  desk_open_window(.CALC, from = from);
      case .MINES;       desk_open_window(.MINES, from = from);
      case .MINES_NEW;   if w && w.kind == .MINES  mines_new(*w.mines);
      case .MINES_BEGINNER; #through;
      case .MINES_INTERMEDIATE; #through;
      case .MINES_EXPERT;
        if w && w.kind == .MINES {
            mines_new(*w.mines, cast(s64) action - cast(s64) Desk_Action.MINES_BEGINNER);
            fw, fh := mines_frame(*w.mines);
            w.frame.w, w.frame.h = fw, fh;
            w.home = desk_app_rect(w);
        }
      case .MINES_BEST;
        b := files.display.mines_best;
        line :: (i: s64) -> string #expand { return ifx b[i] then tprint("% seconds", b[i]) else "(none yet)"; }
        desk_message(.INFO, "Best Times", tprint("Beginner:  %\nIntermediate:  %\nExpert:  %", line(0), line(1), line(2)));
      case .CALC_COPY;  if w && w.kind == .CALC  os_clipboard_set_text(calc_shown(*w.calc));
      case .CALC_PASTE;
        if w && w.kind == .CALC {
            text := os_clipboard_get_text();
            defer free(text);
            for i: 0..text.count - 1 { ch := text[i]; if (ch >= #char "0" && ch <= #char "9") || ch == #char "."  calc_key(*w.calc, string.{1, *text[i]}); }
        }
      case .EX_OPEN; #through;
      case .EX_CUT; #through;
      case .EX_COPY; #through;
      case .EX_PASTE; #through;
      case .EX_DELETE; #through;
      case .EX_RENAME; #through;
      case .EX_PROPERTIES; #through;
      case .EX_NEW_FOLDER; #through;
      case .EX_NEW_NOTE; #through;
      case .EX_VIEW_ICONS; #through;
      case .EX_VIEW_LIST; #through;
      case .EX_VIEW_DETAILS; #through;
      case .EX_SELECT_ALL; #through;
      case .EX_UP; #through;
      case .EX_BACK;
        if w && w.kind == .EXPLORER  explore_action(action, w, from);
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
      case .OPEN_NOTE;    if w && w.kind == .NOTEPAD  file_dialog_open(w, save = false);
      case .SAVE_NOTE_AS; if w && w.kind == .NOTEPAD  file_dialog_open(w, save = true);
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
      case .IMAGE_VIEWER; open_image_viewer(from);
      case .IMAGE_EXTRACT;
        pictures_extract_after(music_known_disc());
        open_image_viewer(from);
      case .IMG_THUMBNAILS; if w && w.kind == .IMAGE_VIEWER  pictures_to_list(w);
      case .IMG_PREV;       if w && w.kind == .IMAGE_VIEWER  pictures_step(w, -1);
      case .IMG_NEXT;       if w && w.kind == .IMAGE_VIEWER  pictures_step(w, 1);
      case .IMG_SMOOTH;     if w && w.pics  w.pics.smooth = !w.pics.smooth;
      case .IMG_COPY;       if w && w.kind == .IMAGE_VIEWER  pictures_copy_to_desktop(w);
      case .ARRANGE_NAME; arrange_icons(by_type = false);
      case .ARRANGE_TYPE; arrange_icons(by_type = true);
      case .AUTO_ARRANGE;
        files.display.auto_arrange = !files.display.auto_arrange;
        if files.display.auto_arrange  arrange_icons(by_type = false, keep_order = true);
        files_changed();
      case .LINE_UP;      line_up_icons();
      case .REFRESH;      files_refresh();
      case .UNDO_DELETE;  undo_last();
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
      case .MUSIC_MINI;    music_toggle_mini(w);
      case .MUSIC_VISUALS; music_toggle_visuals();
      case .WIN_COMPANION; desk_toggle_companion(desk_find(target >> 8), (target & 0xFF) - 1);
      case .WIN_DOCK;      if is_companion(w)  companion_dock(w);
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
      case .TIME_DATE;       if w { te_replace(*w.edit, time_date_text()); desk.focus = w.id; }
      case .WORD_WRAP;       if w { w.no_wrap = !w.no_wrap; w.scroll_x = 0; w.edit.moved = true; files.note_no_wrap = w.no_wrap; files_changed(); }

      case .ABOUT;
        if w { title, text := window_about(w); desk_message(.INFO, title, text); }
      case .ZOOM_IN;
        if w && w.kind == .IMAGE_VIEWER  pictures_set_zoom(w, pictures_zoom_now(w) * 1.25);
        else if w  photo_set_zoom(w, photo_current_zoom(w) * 1.25);
      case .ZOOM_OUT;
        if w && w.kind == .IMAGE_VIEWER  pictures_set_zoom(w, pictures_zoom_now(w) / 1.25);
        else if w  photo_set_zoom(w, photo_current_zoom(w) / 1.25);
      case .ZOOM_FIT;
        if w && w.pics { w.pics.zoom = 0; w.pics.pan_x, w.pics.pan_y = 0, 0; }
        else if w  w.zoom = 0;
      case .ZOOM_ACTUAL;
        if w && w.pics  w.pics.zoom = 1;
        else if w  w.zoom = 1;
      case .TRASH_RESTORE;    if w { it := find_item(w.selected); if it  restore_item(it); }
      case .TRASH_DELETE;     if w && w.selected  desk_do(.DELETE_FOR_GOOD, w.selected);
      case .TRASH_PROPERTIES; if w && w.selected  desk_open_window(.PROPERTIES, w.selected, from);
    }
}

// Notepad's Time/Date (F5): "1:45 AM 12/2/2026", as Windows 95's.
time_date_text :: () -> string {
    c := to_calendar(current_time_consensus(), .LOCAL);
    hour := c.hour % 12;
    if hour == 0  hour = 12;
    return tprint("%:% % %/%/%", hour, formatInt(c.minute, minimum_digits = 2), ifx c.hour < 12 then "AM" else "PM",
                  c.month_starting_at_0 + 1, c.day_of_month_starting_at_0 + 1, c.year);
}

// Double click (or Open): what each icon does.
open_item :: (it: *Desk_Item, from: Rect) {
    if it.kind == {
      case .COMPUTER; open_explorer(.COMPUTER, from = from);
      case .CDROM;
        if nat.has_check  open_explorer(.DISC, from = from);
        else desk_do(.DISC);
      case .FOLDER; open_explorer(.FOLDER, it.uid, from = from);
      case .FILE;
        if ends_with_nocase(it.name, ".png") { open_image_viewer_on(item_path(it), from = from); return; }
        desk_message(.INFO, it.name, tprint("There's no program on ときめき OS that opens this file.\n\nIt's in the Desktop folder: %", item_path(it)));
      case .APP;
        // ときめき.exe: its window when it's closed or minimized; when it's showing, Play.
        if !desk_visible(desk.launcher)  desk_do(.LAUNCHER, from = from);
        else                             desk_do(.PLAY);
      case .SAVES;  desk_do(.SAVES, from = from);
      case .CARD;   desk_do(.CARD, from = from);
      case .ALBUM;  desk_do(.ALBUM, from = from);
      case .PATCH;  desk_do(.PATCHER);
      case .WEB;    desk_do(.WEB);
      case .LETTER;
        if !desk_find_kind(.LETTER)  nat_say("A love letter?! I won't read over your shoulder... Okay, maybe a little ♥");
        desk_open_window(.LETTER, it.uid, from);
      case .PHOTO;
        if !desk_find_kind(.PHOTO)  nat_say("The Legendary Tree behind the school. They say a confession made under it lasts forever ♥");
        desk_open_window(.PHOTO, it.uid, from);
      case .TRASH;  desk_open_window(.TRASH, it.uid, from);
      case .NOTE;   desk_open_window(.NOTEPAD, it.uid, from); note_opened(it);
      case .IMAGES;
        if !desk_find_kind(.IMAGE_VIEWER) && pictures.lib.ok  nat_say("The game's pictures! Double-click one to look at it closely ♥");
        open_image_viewer(from);
      case .MUSIC;
        if !desk_find_kind(.MUSIC) && music.lib.ok && music.current < 0  nat_say("The game's music! Double-click a piece to play it. My favourite is Spring ♥");
        desk_open_window(.MUSIC, it.uid, from);
    }
}

item_tooltip :: (it: *Desk_Item) -> string {
    if it.kind == {
      case .COMPUTER; return "Your desktop, the CD-ROM, your memory cards and the Control Panel.";
      case .FOLDER;
        n := folder_children(it.uid).count;
        return ifx n then tprint("File Folder: % item%.", n, ifx n == 1 then "" else "s") else "File Folder (empty).";
      case .CDROM;
        if nat.has_check  return "Tokimeki Memorial is in the drive. Open to see the disc's files.";
        return "Open to choose your game's disc image (.cue or .bin).";
      case .APP;
        if !desk_visible(desk.launcher)  return "Open to show the launcher.";
        if nat.has_check && nat.state == .CURRENT  return "Open to play Tokimeki Memorial.";
        return "Open to build the PC version from your disc.";
      case .SAVES;  return "Your memory cards. Open to see what's on them.";
      case .ALBUM;  return "Browse save states and resume the PC game from a picture.";
      case .CARD;   return "Save Viewer: what's in your saves (the date, your stats, the girls you've met).";
      case .PATCH;  return "Shortcut to the English disc patcher.";
      case .WEB;    return "Shortcut to the project page.";
      case .TRASH;
        n := trash_count();
        if !n  return "The Trash is empty.";
        return tprint("% item% in the Trash.", n, ifx n == 1 then "" else "s");
      case .NOTE;   return tprint("Text Document. Right-click for more.");
      case .IMAGES;
        if !pictures.lib.loaded  picture_library_load(*pictures.lib);
        if pictures.extract  return "Extracting the pictures from your disc...";
        if pictures.lib.ok  return tprint("Open to look at the game's pictures (% of them).", pictures.lib.entries.count);
        return "The game's pictures come from your disc: patch it or build the PC version first.";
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
