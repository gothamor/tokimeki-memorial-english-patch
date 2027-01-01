// Menus, as Windows 95 draws and runs them: the right-click menus of the
// desktop, its icons, the windows' title bars and taskbar buttons, the
// taskbar, a note's text and the Trash's items; and the start menu.
//
// A menu has up to three levels (submenus open when an item is hovered a
// moment, or with the arrow keys). Items can be disabled (embossed grey),
// checked, the default (bold), and show their keyboard shortcut. The menu
// takes the mouse and the keyboard while it's open: Up/Down, Right/Left
// (submenus), Enter, Esc, or an item's underlined letter; a click anywhere
// else closes it. Windows' menu bars (File, Edit...) open the same menus
// under their names; along an open bar, the mouse or Left/Right move to
// the next menu.

Menu_Context :: enum u8 { DESKTOP; ICON; WINDOW; TASKBAR; TEXT; START; TRASH_ITEM; BAR; EX_ITEM; EX_OTHER; EX_BACKGROUND; DROPDOWN;
                          MEDIA_ITEM; }   // a Music Player track or an Image Viewer picture
Menu_Id :: enum u8 { MAIN; ARRANGE; NEW; PROGRAMS; DOCUMENTS; SETTINGS; FILE; EDIT; FORMAT; VIEW; HELP; SEARCH; GAME; ACCESSORIES; GAMES; FIND; }

Menu_Item :: struct {
    label:    string;
    action:   Desk_Action;
    enabled:  bool = true;
    check:    u8;            // 1: a check mark, 2: a radio dot
    bold:     bool;          // the default action
    shortcut: string;
    icon:     Icon_Kind;
    has_icon: bool;
    sub:      Menu_Id;       // for SUBMENU
    payload:  s64;           // an item's uid (Documents)
}

Menu_Level :: struct {
    id:         Menu_Id;
    rect:       Rect;
    hot:        s64 = -1;
    hot_since:  float;
    opened_at:  float;
    up:         bool;        // opened upwards (it reveals from the bottom)
}

menu: struct {
    open:       bool;
    ctx:        Menu_Context;
    target:     s64;          // an item's uid or a window's id
    x, y:       float;        // where it was opened
    levels:     [3] Menu_Level;
    depth:      s64;
    opened_at:  float;
    keys_from:  float;        // keys count from the frame after it opened
    bar_index:  s64;          // a menu bar's: which of its menus is open
    bar_rects:  [8] Rect;     // where its menus' names are (draw_menu_bar)
}

// A drop-down list's choices (desk_dropdown, look.jai): it opens them as a
// menu under its box, and reads the one picked on the next frame.
dropdown: struct {
    id:        u64;          // the open drop-down's
    box:       Rect;         // where it is: the menu opens under it
    choices:   [] string;    // its choices (constant strings)
    current:   s64;
    picked_id: u64;          // a choice made, for that drop-down
    picked:    s64;
}

MENU_ITEM_H :: 24.0;
MENU_SEP_H  :: 9.0;
MENU_BANNER :: 26.0;

menu_is_open :: () -> bool { return menu.open; }

menu_open :: (ctx: Menu_Context, target: s64, x: float, y: float) {
    menu.open = true;
    menu.ctx = ctx;
    menu.target = target;
    menu.x = x;
    menu.y = y;
    menu.depth = 1;
    menu.levels[0] = .{id = .MAIN, opened_at = ui.time};
    menu.opened_at = ui.time;
    menu.keys_from = ui.time;   // the keys of this frame opened it: they aren't its
}

menu_close :: () { menu.open = false; menu.depth = 0; }

// A window's menu bar: its `index`th menu, under its name. From the
// keyboard (Alt, F10, Alt+letter) the first item is picked.
menu_open_bar :: (w: *Desk_Win, index: s64, r: Rect, keyboard := false) {
    bars := window_menu_bar(w);
    if index < 0 || index >= bars.count  return;
    menu_open(.BAR, w.id, r.x, r.y + r.h);
    menu.bar_index = index;
    menu.levels[0].id = bars[index].id;
    if keyboard { menu.levels[0].hot = 0; menu.opened_at -= 1; }
    menu_bar_layout(w);
}

// Where a window's menu names are (the same layout as draw_menu_bar).
menu_bar_layout :: (w: *Desk_Win) {
    S := ui_scale();
    bars := window_menu_bar(w);
    bar := menu_bar_rect(ifx w.last.w > 0 then w.last else w.home);
    style := Text_Style.{font = .BOLD, size = 13 * S};
    x := bar.x + 2 * S;
    for b, i: bars {
        if i >= menu.bar_rects.count  break;
        label, _ := mnemonic_split(b.label);
        menu.bar_rects[i] = .{x, bar.y + 1 * S, text_width(label, style) + 16 * S, bar.h - 2 * S};
        x += menu.bar_rects[i].w;
    }
}

// Switches an open menu bar to its `index`th menu (wrapping around).
menu_bar_switch :: (index: s64, keyboard: bool) {
    w := desk_find(menu.target);
    if !w { menu_close(); return; }
    bars := window_menu_bar(w);
    if !bars.count  return;
    index = (index + bars.count) % bars.count;
    menu.bar_index = index;
    menu.depth = 1;
    menu.levels[0] = .{id = bars[index].id, opened_at = ui.time, hot = ifx keyboard then 0 else -1};
}

// --- What's in each menu ---

menu_items :: (id: Menu_Id) -> [..] Menu_Item {
    items: [..] Menu_Item;
    items.allocator = temp;
    add :: (label: string, action: Desk_Action, enabled := true, bold := false, shortcut := "", check: u8 = 0,
            icon := Icon_Kind.TEXT, has_icon := false, sub := Menu_Id.MAIN, payload := 0) #expand {
        array_add(*items, .{label, action, enabled, check, bold, shortcut, icon, has_icon, sub, payload});
    }
    sep :: () #expand { array_add(*items, .{action = .NONE}); }
    submenu :: (label: string, sub: Menu_Id, icon := Icon_Kind.TEXT, has_icon := false) #expand {
        array_add(*items, .{label = label, action = .SUBMENU, sub = sub, icon = icon, has_icon = has_icon});
    }
    busy := native_busy();
    built := nat.has_check && nat.state == .CURRENT;
    target_item := find_item(menu.target);
    target_win := desk_find(menu.target);
    if menu.ctx == .BAR && target_win  return bar_menu_items(target_win, id);
    if menu.ctx == .DROPDOWN {
        for dropdown.choices  add(it, .DROPDOWN_PICK, check = cast(u8) ifx it_index == dropdown.current then 1 else 0, payload = it_index + 1);
        return items;
    }

    if menu.ctx == {
      case .DESKTOP;
        if id == {
          case .MAIN;
            submenu("Arrange Icons", .ARRANGE);
            add("Line up Icons", .LINE_UP, enabled = !files.display.auto_arrange);
            sep();
            add("Refresh", .REFRESH);
            sep();
            add("Paste", .PASTE, enabled = can_paste(), shortcut = "Ctrl+V");
            add(ifx undo_label().count then undo_label() else "Undo", .UNDO, enabled = can_undo_delete(), shortcut = "Ctrl+Z");
            sep();
            submenu("New", .NEW);
            sep();
            add("Properties", .DISPLAY_PROPERTIES);
          case .ARRANGE;
            add("by Name", .ARRANGE_NAME);
            add("by Type", .ARRANGE_TYPE);
            sep();
            add("Auto Arrange", .AUTO_ARRANGE, check = xx ifx files.display.auto_arrange then 1 else 0);
          case .NEW;
            add("Folder", .NEW_FOLDER, icon = .FOLDER, has_icon = true);
            sep();
            add("Text Document", .NEW_NOTE, icon = .TEXT, has_icon = true);
        }

      case .ICON;
        if !target_item  return items;
        n := selection_count();
        deletable := false;
        for files.items  if it.selected && item_on_desk(it) && item_deletable(it)  deletable = true;
        files_selected := false;
        for files.items  if it.selected && item_on_desk(it) && item_is_file(it)  files_selected = true;
        add(ifx target_item.kind == .APP then "Open (Play)" else "Open", .OPEN_ITEM, bold = true);
        if target_item.kind == {
          case .FOLDER;
            add("Explore", .EXPLORE);
          case .CDROM;
            add("Choose Another Disc...", .DISC, enabled = !nat.build);
            add("Eject", .EJECT, enabled = nat.has_check && !nat.build);
          case .APP;
            add(ifx built then "Rebuild" else "Build", ifx built then Desk_Action.REBUILD else .BUILD, enabled = nat.has_check && !busy);
          case .SAVES;
            add("Save Viewer", .CARD);
            add("Import Memory Card...", .CARD_IMPORT);
            add(HOST_SHOW, .SAVES_IN_WINDOWS);
          case .IMAGES;
            add("Extract the Pictures from the Disc", .IMAGE_EXTRACT, enabled = !pictures.lib.ok && !pictures.extract && music_known_disc().count > 0 && !busy);
          case .MUSIC;
            add("Copy the Music from the Disc", .MUSIC_EXTRACT, enabled = !music.lib.ok && !music.extract && music_known_disc().count > 0 && !busy);
          case .TRASH;
            add("Empty Trash", .EMPTY_TRASH, enabled = trash_count() > 0);
        }
        sep();
        add("Cut", .CUT, enabled = files_selected, shortcut = "Ctrl+X");
        add("Copy", .COPY, enabled = files_selected, shortcut = "Ctrl+C");
        sep();
        add("Delete", .DELETE, enabled = deletable, shortcut = "Del");
        add("Rename", .RENAME, enabled = n == 1 && item_renamable(target_item), shortcut = "F2");
        sep();
        add("Properties", .PROPERTIES);

      case .EX_ITEM;
        w := target_win;
        if !w  return items;
        sel := explore_selection(w);
        first := ifx sel.count then find_item(sel[0]) else null;
        any_file, any_deletable := false, false;
        for sel { item := find_item(it); if item && item_is_file(item)  any_file = true; if item && item_deletable(item)  any_deletable = true; }
        add(ifx first && first.kind == .APP then "Open (Play)" else "Open", .EX_OPEN, bold = true);
        if first && first.kind == .FOLDER  add("Explore", .EXPLORE, payload = first.uid);
        sep();
        add("Cut", .EX_CUT, enabled = any_file, shortcut = "Ctrl+X");
        add("Copy", .EX_COPY, enabled = any_file, shortcut = "Ctrl+C");
        sep();
        add("Delete", .EX_DELETE, enabled = any_deletable, shortcut = "Del");
        add("Rename", .EX_RENAME, enabled = sel.count == 1 && first && item_renamable(first), shortcut = "F2");
        sep();
        add("Properties", .EX_PROPERTIES);

      case .MEDIA_ITEM;
        // A track (the selected one) or a picture (selected or shown).
        w := target_win;
        if !w  return items;
        // (a picture being shown is open already)
        if w.kind == .MUSIC || !w.pics || !w.pics.viewing { add(ifx w.kind == .MUSIC then "Play" else "Open", .MEDIA_OPEN, bold = true); sep(); }
        add("Open File Location", .MEDIA_SHOW_FILE, enabled = media_item_file(w).count > 0);
        add(HOST_SHOW_FOLDER, .MEDIA_OPEN_FOLDER, enabled = media_folder(w).count > 0);

      case .EX_OTHER;
        add("Open", .EX_OPEN, bold = true);
        sep();
        add("Properties", .EX_PROPERTIES);

      case .EX_BACKGROUND;
        w := target_win;
        if !w  return items;
        if id == {
          case .MAIN;
            submenu("View", .VIEW);
            sep();
            add("Refresh", .REFRESH);
            sep();
            add("Paste", .EX_PASTE, enabled = can_paste(), shortcut = "Ctrl+V");
            add(ifx undo_label().count then undo_label() else "Undo", .UNDO, enabled = can_undo_delete(), shortcut = "Ctrl+Z");
            sep();
            submenu("New", .NEW);
            sep();
            add("Properties", .EX_PROPERTIES);
          case .VIEW;
            add("Large Icons", .EX_VIEW_ICONS, check = xx ifx w.view == .ICONS then 2 else 0);
            add("List", .EX_VIEW_LIST, check = xx ifx w.view == .LIST then 2 else 0);
            add("Details", .EX_VIEW_DETAILS, check = xx ifx w.view == .DETAILS then 2 else 0);
          case .NEW;
            add("Folder", .EX_NEW_FOLDER, icon = .FOLDER, has_icon = true);
            sep();
            add("Text Document", .EX_NEW_NOTE, icon = .TEXT, has_icon = true);
        }

      case .WINDOW;
        w := target_win;
        if !w  return items;
        if is_companion(w) {
            // A companion: back to its owner's side, or closed on its own.
            o := desk_owner(w);
            add(tprint("Dock to %", ifx o then companion_owner_name(o) else "its window"), .WIN_DOCK, enabled = !companion_docked(w));
            sep();
            add("Close", .WIN_CLOSE, bold = true);
            return items;
        }
        can_max := !is_dialog(w.kind);
        maximized := ifx w.kind == .LAUNCHER then window_maximized else w.maximized;
        add("Restore", .WIN_RESTORE, enabled = w.minimized || (can_max && maximized));
        add("Minimize", .WIN_MINIMIZE, enabled = !w.minimized && !is_dialog(w.kind));
        add("Maximize", .WIN_MAXIMIZE, enabled = can_max && !maximized && !win_is_mini(w));
        if w.kind == .MUSIC && music.lib.ok {
            sep();
            add("Mini Player", .MUSIC_MINI, check = xx ifx music.mini then 1 else 0, payload = w.id);
            add("Visualizations", .MUSIC_VISUALS, check = xx ifx music.visuals then 1 else 0, payload = w.id);
            add(HOST_SHOW_FOLDER, .MEDIA_OPEN_FOLDER, enabled = media_folder(w).count > 0, payload = w.id);
        }
        // Its companions, shown or not.
        defs := companion_defs_of(w);
        if defs.count  sep();
        for defs  add(COMPANIONS[it].title, .WIN_COMPANION, check = xx ifx companion_shown(w, COMPANIONS[it].kind) then 1 else 0, payload = (w.id << 8) | (it + 1));
        sep();
        add("Close", .WIN_CLOSE, bold = true);

      case .TASKBAR;
        add("Cascade Windows", .CASCADE);
        add("Tile Windows Horizontally", .TILE_H);
        add("Tile Windows Vertically", .TILE_V);
        sep();
        add("Minimize All Windows", .MINIMIZE_ALL);
        sep();
        add("Properties", .TASKBAR_PROPERTIES);

      case .TEXT;
        w := target_win;
        if !w  return items;
        e := *w.edit;
        sel := te_has_selection(e);
        add("Undo", .TEXT_UNDO, enabled = e.has_undo, shortcut = "Ctrl+Z");
        sep();
        add("Cut", .TEXT_CUT, enabled = sel, shortcut = "Ctrl+X");
        add("Copy", .TEXT_COPY, enabled = sel, shortcut = "Ctrl+C");
        add("Paste", .TEXT_PASTE, shortcut = "Ctrl+V");
        add("Delete", .TEXT_DELETE, enabled = sel, shortcut = "Del");
        sep();
        add("Select All", .TEXT_SELECT_ALL, shortcut = "Ctrl+A");

      case .TRASH_ITEM;
        add("Restore", .RESTORE, bold = true);
        sep();
        add("Delete", .DELETE_FOR_GOOD);
        sep();
        add("Properties", .PROPERTIES);

      case .START;
        if id == {
          case .MAIN;
            // The game's own, pinned at the top (as Windows puts programs there).
            add("Play Tokimeki Memorial", .PLAY, enabled = built && !busy, icon = .APP, has_icon = true);
            add(ifx built then "Rebuild the PC version" else "Build the PC version", ifx built then Desk_Action.REBUILD else .BUILD,
                enabled = nat.has_check && !busy, icon = .FOLDER, has_icon = true);
            add("Choose a disc...", .DISC, enabled = !nat.build, icon = .CDROM, has_icon = true);
            add("Import memory card...", .CARD_IMPORT, enabled = !nat.play && !nat.dialog_task && !app.dialog_task, icon = .CARD, has_icon = true);
            // While this copy runs from a download: install it (or update the installed one).
            install := install_menu_label();
            if install.count  add(install, .INSTALL_PANEL, icon = .INSTALL, has_icon = true);
            // A new version (update/update.jai).
            if updater.state == .AVAILABLE    add(tprint("Update to version %...", updater.latest.version), .UPDATE_NOW, icon = .WEB, has_icon = true);
            if updater.state == .DOWNLOADING  add(tprint("Updating to version %...", updater.latest.version), .UPDATE_PANEL, icon = .WEB, has_icon = true);
            if updater.state == .READY        add("Restart to finish updating", .UPDATE_RESTART, icon = .WEB, has_icon = true);
            sep();
            submenu("Programs", .PROGRAMS, .FOLDER, true);
            submenu("Documents", .DOCUMENTS, .FOLDER_TEAL, true);
            submenu("Settings", .SETTINGS, .CONTROL, true);
            submenu("Find", .FIND, .FIND, true);
            add("Help", .HELP_TOPICS, icon = .HELP, has_icon = true);
            add("About", .ABOUT_APP, icon = .APP, has_icon = true);
            add("Run...", .RUN, icon = .RUN, has_icon = true);
            sep();
            add("Shut Down...", .SHUT_DOWN, icon = .POWER, has_icon = true);
          case .PROGRAMS;
            submenu("Accessories", .ACCESSORIES, .FOLDER, true);
            submenu("Games", .GAMES, .FOLDER, true);
            add("ときめき.exe", .LAUNCHER, icon = .APP, has_icon = true);
            add("Music Player", .MUSIC, icon = .MUSIC, has_icon = true);
            add("Image Viewer", .IMAGE_VIEWER, icon = .IMAGE_VIEWER, has_icon = true);
            add("Memory Album", .ALBUM, icon = .ALBUM, has_icon = true);
            add("Save Viewer", .CARD, icon = .CARD, has_icon = true);
            add("Exploring", .MY_COMPUTER, icon = .COMPUTER, has_icon = true);
            add("English Disc Patcher", .PATCHER, icon = .DISC, has_icon = true);
            add("Internet", .WEB, icon = .WEB, has_icon = true);
          case .ACCESSORIES;
            add("Calculator", .CALCULATOR, icon = .CALC, has_icon = true);
            add("Notepad", .NOTEPAD, icon = .TEXT, has_icon = true);
            photo := false;
            for files.items  if it.kind == .PHOTO && item_on_desk(it)  photo = true;
            add("Picture Viewer", .PICTURES, enabled = photo, icon = .IMAGE, has_icon = true);
          case .GAMES;
            add("Heart Sweeper", .MINES, icon = .GAME, has_icon = true);
            add("Tokimeki Memorial", .PLAY, enabled = nat.has_check && !busy, icon = .APP, has_icon = true);
          case .FIND;
            add("Files or Folders...", .FIND_FILES, icon = .FIND, has_icon = true);
          case .DOCUMENTS;
            // The notes opened lately, newest first.
            n := 0;
            for path: files.recent {
                doc := item_at(path);
                if !doc  continue;
                if n >= 10  break;
                add(item_label(doc), .OPEN_ITEM, icon = item_icon(doc), has_icon = true, payload = doc.uid);
                n += 1;
            }
            if !n  add("(Empty)", .NONE, enabled = false);
          case .SETTINGS;
            add("Control Panel", .CONTROL_PANEL, icon = .CONTROL, has_icon = true);
            add("Display...", .DISPLAY_PROPERTIES, icon = .MONITOR, has_icon = true);
            add("Taskbar...", .TASKBAR_PROPERTIES, icon = .KEYS, has_icon = true);
            add("Add/Remove Programs...", .INSTALL_PANEL, icon = .INSTALL, has_icon = true);
            add("Updates...", .UPDATE_PANEL, icon = .WEB, has_icon = true);
        }
    }
    return items;
}

menu_do :: (item: Menu_Item) {
    if item.action == .DROPDOWN_PICK {
        dropdown.picked_id = dropdown.id;
        dropdown.picked = item.payload - 1;
        menu_close();
        return;
    }
    target := menu.target;
    x, y := menu.x, menu.y;
    bar := menu.ctx == .BAR;
    menu_close();
    from := Rect.{x - 8, y - 8, 16, 16};
    if bar { w := desk_find(target); if w  from = w.last; }
    if item.payload  target = item.payload;
    desk_do(item.action, target, from, x, y);
}

// --- Drawing and running ---

menu_width :: (items: [] Menu_Item) -> float {
    S := ui_scale();
    label := Text_Style.{font = .BOLD, size = 13 * S};
    w := 150 * S;
    for items {
        if it.action == .NONE && !it.label.count  continue;
        shown, _ := mnemonic_split(it.label);
        lw := text_width(shown, label) + 30 * S + 24 * S;
        if it.shortcut.count  lw += text_width(it.shortcut, label) + 28 * S;
        if it.action == .SUBMENU  lw += 18 * S;
        w = max(w, lw);
    }
    return w;
}

menu_height :: (items: [] Menu_Item) -> float {
    S := ui_scale();
    h := 6 * S;
    for items  h += ifx it.action == .NONE && !it.label.count then MENU_SEP_H * S else MENU_ITEM_H * S;
    return h;
}

is_separator :: (it: Menu_Item) -> bool { return it.action == .NONE && !it.label.count; }

// Places each level (the first where it was opened, the submenus beside
// their item, flipped to stay on the screen), runs the mouse and the keys,
// and draws them.
draw_menus :: () {
    if !menu.open  return;
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    bottom := H - TASKBAR_H * S;
    m_x, m_y := input.mouse_x, input.mouse_y;
    start := menu.ctx == .START;

    level_items: [3] [..] Menu_Item;
    for k: 0..menu.depth - 1  level_items[k] = menu_items(menu.levels[k].id);

    // Placement.
    for k: 0..menu.depth - 1 {
        L := *menu.levels[k];
        items := level_items[k];
        w := menu_width(items) + (ifx start && k == 0 then MENU_BANNER * S else 0.0);
        h := menu_height(items);
        if k == 0 {
            if menu.ctx == .BAR {
                // Under its name in the menu bar.
                anchor := menu.bar_rects[clamp(menu.bar_index, 0, menu.bar_rects.count - 1)];
                x := anchor.x;
                y := anchor.y + anchor.h;
                if x + w > W - 2 * S  x = max(2 * S, W - 2 * S - w);
                L.up = y + h > bottom;
                if L.up  y = max(CAPTION_HEIGHT * S, anchor.y - h);
                L.rect = .{x, y, w, h};
            } else if menu.ctx == .DROPDOWN {
                // Under its box and at least as wide; above it if there's no room.
                box := dropdown.box;
                w = max(w, box.w);
                x := min(box.x, W - 2 * S - w);
                y := box.y + box.h + 1 * S;
                L.up = y + h > bottom;
                if L.up  y = max(CAPTION_HEIGHT * S, box.y - h - 1 * S);
                L.rect = .{x, y, w, h};
            } else if start {
                L.rect = .{menu.x - 1 * S, bottom + 2 * S - h, w, h};
                L.up = true;
            } else {
                x := menu.x;
                y := menu.y;
                if x + w > W - 2 * S  x = max(2 * S, x - w);
                L.up = y + h > bottom;
                if L.up  y = max(CAPTION_HEIGHT * S, min(y, bottom) - h);   // above the taskbar, if opened on it
                L.rect = .{x, y, w, h};
            }
        } else {
            P := *menu.levels[k - 1];
            parent := item_rect(P, level_items[k - 1], P.hot, start && k == 1);
            x := P.rect.x + P.rect.w - 3 * S;
            if x + w > W - 2 * S  x = P.rect.x - w + 3 * S;
            y := parent.y - 3 * S;
            if y + h > bottom  y = max(CAPTION_HEIGHT * S, bottom - h);
            L.rect = .{x, y, w, h};
        }
    }

    // The mouse: hovering picks an item, resting on a submenu opens it, a
    // release on an item does it.
    over_level := -1;
    for k: 0..menu.depth - 1  if contains(menu.levels[k].rect, m_x, m_y)  over_level = k;
    fresh := ui.time - menu.opened_at < 0.15;
    if over_level >= 0 {
        L := *menu.levels[over_level];
        items := level_items[over_level];
        hit := -1;
        for items  if !is_separator(it) && contains(item_rect(L, items, it_index, start && over_level == 0), m_x, m_y)  hit = it_index;
        if hit != L.hot { L.hot = hit; L.hot_since = ui.time; }
        // Resting on an item: its submenu opens, or the deeper ones close.
        if hit >= 0 && ui.time - L.hot_since > 0.22 {
            it := items[hit];
            if it.action == .SUBMENU && it.enabled {
                if menu.depth <= over_level + 1 || menu.levels[over_level + 1].id != it.sub {
                    menu.depth = over_level + 2;
                    menu.levels[over_level + 1] = .{id = it.sub, opened_at = ui.time};
                }
            } else if menu.depth > over_level + 1  menu.depth = over_level + 1;
        }
        if hit >= 0 && (input.mouse_released || input.right_released) && !fresh {
            it := items[hit];
            if it.action == .SUBMENU {
                menu.depth = over_level + 2;
                menu.levels[over_level + 1] = .{id = it.sub, opened_at = ui.time, hot = 0};
            } else if it.enabled && it.action != .NONE { menu_do(it); return; }
        }
    } else if menu.ctx == .BAR && bar_hit(m_x, m_y) >= 0 {
        // Along the menu bar: the menu under the mouse opens; a click on the
        // open one's name closes it.
        j := bar_hit(m_x, m_y);
        if input.mouse_pressed && j == menu.bar_index && ui.time > menu.opened_at { menu_close(); return; }   // (not the press that opened it)
        if j != menu.bar_index  menu_bar_switch(j, keyboard = false);
    } else if (input.mouse_pressed || input.right_pressed) && !(start && contains(desk.start_button, m_x, m_y)) {
        menu_close();
        return;
    }

    // An item's underlined letter (typed, or with Alt) picks it.
    letters: [65] u8;
    n_letters := 0;
    for i: 0..input.text_count - 1  if n_letters < 64 { letters[n_letters] = input.text[i]; n_letters += 1; }
    if input.alt_char { letters[n_letters] = input.alt_char; n_letters += 1; }
    if ui.time <= menu.keys_from  n_letters = 0;
    for li: 0..n_letters - 1 {
        c := letters[li];
        if c >= #char "A" && c <= #char "Z"  c += 32;
        k := menu.depth - 1;
        items := level_items[k];
        for it, i: items {
            _, letter := mnemonic_split(it.label);
            if !letter || letter != c || !it.enabled  continue;
            if it.action == .SUBMENU && menu.depth < 3 {
                menu.levels[k].hot = i;
                menu.depth += 1;
                menu.levels[k + 1] = .{id = it.sub, opened_at = ui.time, hot = 0};
            } else if it.action != .SUBMENU { menu_do(it); return; }
            break;
        }
    }

    // The keyboard.
    if ui.time > menu.keys_from  for i: 0..input.key_count - 1 {
        key := input.keys[i];
        k := menu.depth - 1;
        L := *menu.levels[k];
        items := level_items[k];
        step :: (dir: s64) #expand {
            n := items.count;
            if !n  return;
            h := L.hot;
            if h < 0 && dir < 0  h = n;   // Up from nothing: the last item
            for 1..n {
                h = (h + dir + n) % n;
                if !is_separator(items[h])  break;
            }
            L.hot = h;
            L.hot_since = ui.time + 100;   // the keyboard doesn't open submenus by resting
        }
        if key == {
          case .DOWN; step(1);
          case .UP;   step(-1);
          case .RIGHT;
            if L.hot >= 0 && items[L.hot].action == .SUBMENU && items[L.hot].enabled && menu.depth < 3 {
                menu.depth += 1;
                menu.levels[k + 1] = .{id = items[L.hot].sub, opened_at = ui.time, hot = 0};
            } else if menu.ctx == .BAR  menu_bar_switch(menu.bar_index + 1, keyboard = true);
          case .LEFT;
            if menu.depth > 1  menu.depth -= 1;
            else if menu.ctx == .BAR  menu_bar_switch(menu.bar_index - 1, keyboard = true);
          case .ALT; #through;
          case .F10;  menu_close(); return;
          case .ESCAPE; #through;
          case .MENU;
            if menu.depth > 1  menu.depth -= 1;
            else { menu_close(); return; }
          case .ENTER; #through;
          case .SPACE;
            if L.hot >= 0 {
                it := items[L.hot];
                if it.action == .SUBMENU && menu.depth < 3 {
                    menu.depth += 1;
                    menu.levels[k + 1] = .{id = it.sub, opened_at = ui.time, hot = 0};
                } else if it.enabled && it.action != .NONE { menu_do(it); return; }
            }
        }
    }

    // Drawn, each level revealing quickly from its edge (Windows 98's slide).
    for k: 0..menu.depth - 1 {
        L := *menu.levels[k];
        items := level_items[k];
        t := ifx reduced_motion then 1.0 else ease_out_cubic(clamp((ui.time - L.opened_at) / 0.13, 0, 1));
        r := L.rect;
        reveal := ifx L.up then Rect.{r.x - 10 * S, r.y + r.h * (1 - t), r.w + 20 * S, r.h * t + 12 * S}
                           else Rect.{r.x - 10 * S, r.y - 2 * S, r.w + 20 * S, r.h * t + 12 * S};
        push_clip(reveal);
        draw_shadow(.{r.x + 3 * S, r.y + 3 * S, r.w, r.h}, 0, 6 * S, rgb(0x05303D, 0.3), 0);
        draw_bevel(r);
        x0 := r.x + 3 * S;
        if start && k == 0 {
            // The banner down the side, its name reading upwards.
            banner := Rect.{r.x + 3 * S, r.y + 3 * S, MENU_BANNER * S, r.h - 6 * S};
            draw_rect(banner, rgb(0x1A66A8), fill_bottom = rgb(0xE8558F));
            draw_rect(.{banner.x + banner.w * 0.5, banner.y, banner.w * 0.5, banner.h}, rgb(0xFFFFFF, 0.08));
            name := Text_Style.{font = .HEAVY, size = 15 * S, color = rgb(0xFFFFFF), tracking = 1 * S};
            label := "ときめき OS";
            lw := text_width(label, name);
            draw_text_rotated(label, banner.x + banner.w / 2, banner.y + banner.h - lw / 2 - 10 * S, name, -PI / 2);
        }
        for it, i: items {
            ir := item_rect(L, items, i, start && k == 0);
            if is_separator(it) { draw_etched(ir.x + 4 * S, ir.x + ir.w - 4 * S, ir.y + ir.h / 2 - 1 * S); continue; }
            hot := i == L.hot;
            open_sub := k + 1 < menu.depth && hot;
            if (hot || open_sub) && it.enabled  draw_rect(ir, Desk.aqua_dark, 0, fill_bottom = Desk.aqua);
            light := (hot || open_sub) && it.enabled;
            style := Text_Style.{font = ifx it.bold then .HEAVY else .BOLD, size = 13 * S, color = ifx light then rgb(0xFFFFFF) else Desk.ink};
            tx := ir.x + 28 * S;
            ty := ir.y + (ir.h - text_line_height(style)) / 2;
            if it.has_icon  draw_icon_glyph(it.icon, ir.x + 14 * S, ir.y + (ir.h - 18 * S) / 2, 18 * S);
            if it.check == 1  draw_shape(.CHECK, .{ir.x + 7 * S, ir.y + ir.h / 2 - 6 * S, 12 * S, 12 * S}, .{fill = style.color, p1 = 1.2 * S});
            if it.check == 2  draw_circle(ir.x + 13 * S, ir.y + ir.h / 2, 3 * S, style.color);
            draw_label :: (text: string, x: float) #expand {
                if it.enabled { draw_mnemonic(text, x, ty, style); return; }
                // Disabled: Windows 95's embossed grey.
                s := style;
                s.color = rgb(0xFFFFFF);
                draw_mnemonic(text, x + 1 * S, ty + 1 * S, s);
                s.color = rgb(0x8E9DAC);
                draw_mnemonic(text, x, ty, s);
            }
            draw_label(it.label, tx);
            if it.shortcut.count {
                sw := text_width(it.shortcut, style);
                draw_label(it.shortcut, ir.x + ir.w - sw - 12 * S);
            }
            if it.action == .SUBMENU {
                g := 4 * S;
                draw_shape(.TRIANGLE, .{ir.x + ir.w - 14 * S, ir.y + ir.h / 2 - g, g * 1.4, 2 * g}, .{fill = style.color, rotation = -PI / 2});
            }
        }
    }
}

item_rect :: (L: *Menu_Level, items: [] Menu_Item, index: s64, banner: bool) -> Rect {
    S := ui_scale();
    x := L.rect.x + 3 * S + (ifx banner then MENU_BANNER * S else 0.0);
    w := L.rect.w - 6 * S - (ifx banner then MENU_BANNER * S else 0.0);
    y := L.rect.y + 3 * S;
    for items {
        h := ifx is_separator(it) then MENU_SEP_H * S else MENU_ITEM_H * S;
        if it_index == index  return .{x, y, w, h};
        y += h;
    }
    return .{x, y, w, 0};
}

// Which of the open menu bar's names is at a point (-1: none).
bar_hit :: (x: float, y: float) -> s64 {
    w := desk_find(menu.target);
    if !w  return -1;
    n := min(window_menu_bar(w).count, menu.bar_rects.count);
    for i: 0..n - 1  if contains(menu.bar_rects[i], x, y)  return i;
    return -1;
}

// The menus of the windows' menu bars.
bar_menu_items :: (w: *Desk_Win, id: Menu_Id) -> [..] Menu_Item {
    items: [..] Menu_Item;
    items.allocator = temp;
    add :: (label: string, action: Desk_Action, enabled := true, shortcut := "", check: u8 = 0, bold := false) #expand {
        array_add(*items, .{label = label, action = action, enabled = enabled, shortcut = shortcut, check = check, bold = bold});
    }
    sep :: () #expand { array_add(*items, .{action = .NONE}); }
    close :: () #expand { add("&Close", .WIN_CLOSE); }
    about :: () #expand {
        add("&Help Topics", .HELP_TOPICS, shortcut = "F1");
        sep();
        title, _ := window_about(w);
        add(tprint("&%", title), .ABOUT);
    }
    if w.kind == {
      case .NOTEPAD;
        e := *w.edit;
        sel := te_has_selection(e);
        if id == {
          case .FILE;
            add("&New", .NEW_NOTE_WINDOW, shortcut = "Ctrl+N");
            add("&Open...", .OPEN_NOTE, shortcut = "Ctrl+O");
            add("&Save", .SAVE_NOTE, enabled = notepad_modified(w), shortcut = "Ctrl+S");
            add("Save &As...", .SAVE_NOTE_AS);
            sep();
            close();
          case .EDIT;
            add("&Undo", .TEXT_UNDO, enabled = e.has_undo, shortcut = "Ctrl+Z");
            sep();
            add("Cu&t", .TEXT_CUT, enabled = sel, shortcut = "Ctrl+X");
            add("&Copy", .TEXT_COPY, enabled = sel, shortcut = "Ctrl+C");
            add("&Paste", .TEXT_PASTE, shortcut = "Ctrl+V");
            add("De&lete", .TEXT_DELETE, enabled = sel, shortcut = "Del");
            sep();
            add("Select &All", .TEXT_SELECT_ALL, shortcut = "Ctrl+A");
            add("Time/&Date", .TIME_DATE, shortcut = "F5");
          case .SEARCH;
            add("&Find...", .FIND_TEXT, shortcut = "Ctrl+F");
            add("Find &Next", .FIND_NEXT, shortcut = "F3");
            add("&Replace...", .REPLACE_TEXT, shortcut = "Ctrl+H");
          case .FORMAT;
            add("&Word Wrap", .WORD_WRAP, check = xx ifx w.no_wrap then 0 else 1);
          case .HELP;
            about();
        }
      case .PHOTO;
        if id == {
          case .FILE; close();
          case .VIEW;
            add("Zoom &In", .ZOOM_IN, shortcut = "+");
            add("Zoom &Out", .ZOOM_OUT, shortcut = "-");
            sep();
            add("&Fit to Window", .ZOOM_FIT, check = xx ifx w.zoom == 0 then 2 else 0);
            add("&Actual Size", .ZOOM_ACTUAL, check = xx ifx w.zoom == 1 then 2 else 0);
          case .HELP; about();
        }
      case .TRASH;
        sel := find_item(w.selected);
        if id == {
          case .FILE;
            add("&Empty Trash", .EMPTY_TRASH, enabled = trash_count() > 0);
            sep();
            close();
          case .EDIT;
            add("&Restore", .TRASH_RESTORE, enabled = sel != null);
            add("&Delete", .TRASH_DELETE, enabled = sel != null, shortcut = "Del");
            sep();
            add("P&roperties", .TRASH_PROPERTIES, enabled = sel != null);
          case .HELP; about();
        }
      case .LETTER;
        if id == {
          case .FILE; close();
          case .HELP; about();
        }
      case .CONTROL; #through;
      case .FIND_FILES;
        if id == {
          case .FILE; close();
          case .HELP; about();
        }
      case .CALC;
        if id == {
          case .EDIT;
            add("&Copy", .CALC_COPY, shortcut = "Ctrl+C");
            add("&Paste", .CALC_PASTE, shortcut = "Ctrl+V");
          case .HELP; about();
        }
      case .MINES;
        if id == {
          case .GAME;
            add("&New", .MINES_NEW, shortcut = "F2");
            sep();
            lv := mines_level(*w.mines);
            add("&Beginner", .MINES_BEGINNER, check = xx ifx lv == 0 then 1 else 0);
            add("&Intermediate", .MINES_INTERMEDIATE, check = xx ifx lv == 1 then 1 else 0);
            add("&Expert", .MINES_EXPERT, check = xx ifx lv == 2 then 1 else 0);
            sep();
            add("Best &Times...", .MINES_BEST);
            sep();
            close();
          case .HELP; about();
        }
      case .EXPLORER;
        sel := explore_selection(w);
        is_folder := w.loc == .FOLDER;
        if id == {
          case .FILE;
            add("&Open", .EX_OPEN, enabled = w.sel.count > 0, bold = true);
            sep();
            add("New &Folder", .EX_NEW_FOLDER, enabled = is_folder);
            add("New &Text Document", .EX_NEW_NOTE, enabled = is_folder);
            sep();
            add("&Delete", .EX_DELETE, enabled = sel.count > 0);
            add("Rena&me", .EX_RENAME, enabled = sel.count == 1);
            add("P&roperties", .EX_PROPERTIES);
            sep();
            close();
          case .EDIT;
            add(ifx undo_label().count then tprint("&%", undo_label()) else "&Undo", .UNDO, enabled = can_undo_delete(), shortcut = "Ctrl+Z");
            sep();
            add("Cu&t", .EX_CUT, enabled = sel.count > 0, shortcut = "Ctrl+X");
            add("&Copy", .EX_COPY, enabled = sel.count > 0, shortcut = "Ctrl+C");
            add("&Paste", .EX_PASTE, enabled = is_folder && can_paste(), shortcut = "Ctrl+V");
            sep();
            add("Select &All", .EX_SELECT_ALL, shortcut = "Ctrl+A");
          case .VIEW;
            add("Lar&ge Icons", .EX_VIEW_ICONS, check = xx ifx w.view == .ICONS then 2 else 0);
            add("&List", .EX_VIEW_LIST, check = xx ifx w.view == .LIST then 2 else 0);
            add("&Details", .EX_VIEW_DETAILS, check = xx ifx w.view == .DETAILS then 2 else 0);
            sep();
            add("&Back", .EX_BACK, enabled = w.history.count > 0, shortcut = "Alt+Left");
            add("&Up One Level", .EX_UP, enabled = explore_can_up(w), shortcut = "Backspace");
            add("&Refresh", .REFRESH, shortcut = "F5");
          case .HELP; about();
        }
      case .IMAGE_VIEWER;
        st := w.pics;
        viewing := st && st.viewing;
        if id == {
          case .FILE;
            add("&Copy to Desktop", .IMG_COPY, enabled = viewing && st.image != 0 && files.folder.count > 0);
            add("Open File &Location", .MEDIA_SHOW_FILE, enabled = media_item_file(w).count > 0);
            add(HOST_SHOW_FOLDER_MENU, .MEDIA_OPEN_FOLDER, enabled = media_folder(w).count > 0);
            add("&Extract the Pictures from the Disc", .IMAGE_EXTRACT, enabled = !pictures.lib.ok && !pictures.extract && music_known_disc().count > 0);
            sep();
            close();
          case .VIEW;
            add("&Thumbnails", .IMG_THUMBNAILS, enabled = viewing && pictures.lib.ok, shortcut = "Backspace");
            add("&Previous", .IMG_PREV, enabled = viewing && st.shown >= 0, shortcut = "Left");
            add("&Next", .IMG_NEXT, enabled = viewing && st.shown >= 0, shortcut = "Right");
            sep();
            add("Zoom &In", .ZOOM_IN, enabled = viewing, shortcut = "+");
            add("Zoom &Out", .ZOOM_OUT, enabled = viewing, shortcut = "-");
            add("&Fit to Window", .ZOOM_FIT, enabled = viewing, check = xx ifx viewing && st.zoom == 0 then 2 else 0, shortcut = "Home");
            add("&Actual Size", .ZOOM_ACTUAL, enabled = viewing, check = xx ifx viewing && st.zoom == 1 then 2 else 0);
            sep();
            add("&Smooth", .IMG_SMOOTH, check = xx ifx st && st.smooth then 1 else 0);
          case .HELP; about();
        }
      case .SAVES_VIEWER;
        slot := ifx w.saves then w.saves.slot else 1;
        if id == {
          case .FILE;
            add("&Open Card...", .SAVES_OPEN);
            add("&Import into Card 1...", .CARD_IMPORT, enabled = !nat.play && !nat.dialog_task && !app.dialog_task);
            sep();
            close();
          case .VIEW;
            add("Card &1", .SAVES_CARD1, check = xx ifx slot == 1 then 2 else 0);
            add("Card &2", .SAVES_CARD2, check = xx ifx slot == 2 then 2 else 0);
            sep();
            add("&Refresh", .SAVES_REFRESH, shortcut = "F5");
          case .HELP; about();
        }
    }
    return items;
}
