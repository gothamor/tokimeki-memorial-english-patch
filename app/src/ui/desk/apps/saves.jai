// The desktop's Save Viewer: what's on a memory card, and what's in the
// game's saves (app/src/saves/tokisave.jai, game-internals §15). It opens
// on the game's card 1 in save-data (Card 2 in the View menu) or on any
// card file (File > Open Card...), and never writes a card: Import is the
// only thing here that changes save-data, and it copies a card in as the
// launcher always has.
//
// At the left the card's saves, each with its animated icon; at the right
// the chosen save as a property sheet: an album's Profile, Stats, Girls
// and Raw pages, the system file's Albums, another game's General page.

Saves_State :: struct {
    path:       string;        // heap: the card shown
    slot:       s32;           // 1 or 2: the game's card in save-data; 0: another file
    info:       Card_Info;
    has_info:   bool;
    error:      string;        // heap: why it can't be shown
    mtime:      Apollo_Time;   // the file as read, to see when the game changes it
    size:       s64;
    checked_at: float = -100;

    selected:   s64 = -1;      // index into info.saves
    parsed:     s64 = -1;      // the save `album`/`system` were read from
    album:      Save_Album;
    system:     Save_System;

    list_scroll, list_grab: float;
    page_scroll, page_grab: float;
    last_row:   s64 = -1;
    last_click: float;
    tab_of:     s64 = -1;      // the kind of page the tabs were for (album, system, other)
    page_over:  bool;          // last frame's page was taller than its room
}

SAVES_ROW_H :: 46.0;

// Opens the viewer on the game's card `slot` (1 or 2), or on a card file.
open_save_viewer :: (path := "", slot: s32 = 1, from := Rect.{}) {
    w := desk_open_window(.SAVES_VIEWER, from = from);
    if !w.saves  w.saves = New(Saves_State);
    st := w.saves;
    want := ifx path.count then path else saves_card_path(slot);
    if st.path != want || !st.has_info {
        saves_set_source(st, want, ifx path.count then cast(s32) 0 else slot);
    }
}

saves_card_path :: (slot: s32) -> string {
    if !nat.saves_dir.count  return "";
    return tprint("%/card%.mcd", nat.saves_dir, slot);
}

saves_set_source :: (st: *Saves_State, path: string, slot: s32) {
    old_name := "";
    if st.has_info && st.selected >= 0 && st.selected < st.info.saves.count  old_name = copy_string(st.info.saves[st.selected].name,, temp);
    same_file := st.path == path;
    free(st.path);
    st.path = copy_string(path);
    st.slot = slot;
    saves_reload(st);
    if !same_file { st.list_scroll = 0; st.page_scroll = 0; }
    // Keep the same save chosen when the card is read again.
    st.selected = -1;
    if st.has_info {
        for st.info.saves  if it.name == old_name { st.selected = it_index; break; }
        if st.selected < 0 {
            // The first album, or else the first save.
            for st.info.saves  if it.tokimeki && it.album > 0 { st.selected = it_index; break; }
            if st.selected < 0 && st.info.saves.count  st.selected = 0;
        }
    }
}

saves_reload :: (st: *Saves_State) {
    saves_forget_parsed(st);
    if st.has_info  card_info_free(*st.info);
    st.has_info = false;
    free(st.error);
    st.error = "";
    st.checked_at = ui.time;
    if !st.path.count { st.error = copy_string("There's no save-data folder yet."); return; }
    modtime, size, exists := file_modtime_and_size(st.path);
    if !exists {
        if st.slot  st.error = copy_string(tprint("Card % is empty: the game makes card%.mcd when it first saves.\n\nTo look at saves from an emulator, use File > Open Card... (it isn't imported), or File > Import into Card 1.", st.slot, st.slot));
        else        st.error = copy_string("The card file isn't there any more.");
        return;
    }
    st.mtime, st.size = modtime, size;
    info, ok, why := card_info_from_file(st.path);
    if !ok { st.error = copy_string(why); return; }
    st.info = info;
    st.has_info = true;
}

saves_forget_parsed :: (st: *Saves_State) {
    if st.parsed >= 0 { save_album_free(*st.album); save_system_free(*st.system); }
    st.parsed = -1;
}

saves_free :: (st: *Saves_State) {
    if !st  return;
    saves_forget_parsed(st);
    if st.has_info  card_info_free(*st.info);
    free(st.path);
    free(st.error);
    free(st);
}

// The game may write the card while the viewer is open: read it again when it changes.
saves_watch :: (st: *Saves_State) {
    if ui.time - st.checked_at < 1  return;
    st.checked_at = ui.time;
    modtime, size, exists := file_modtime_and_size(st.path);
    changed := exists != st.has_info || (exists && (modtime != st.mtime || size != st.size));
    if changed  saves_set_source(st, copy_string(st.path,, temp), st.slot);
}

saves_selected :: (st: *Saves_State) -> *Card_Save {
    if !st.has_info || st.selected < 0 || st.selected >= st.info.saves.count  return null;
    return *st.info.saves[st.selected];
}

// The chosen save, read (once).
saves_parse :: (st: *Saves_State) -> *Card_Save {
    s := saves_selected(st);
    if !s  return null;
    if st.parsed != st.selected {
        saves_forget_parsed(st);
        if s.good >= 0 {
            if s.album > 0  st.album = save_album(s.payload);
            else            st.system = save_system(s.payload);
        }
        st.parsed = st.selected;
    }
    return s;
}

saves_window_title :: (w: *Desk_Win) -> string {
    st := w.saves;
    if !st || !st.path.count  return "Save Viewer";
    name := ifx st.slot then tprint("Memory Card %", st.slot) else path_filename(st.path);
    return tprint("% - Save Viewer", name);
}

saves_window_status :: (w: *Desk_Win) -> string, string {
    st := w.saves;
    if !st || !st.has_info  return "", "";
    n := st.info.saves.count;
    left := tprint("% save%  ·  % of 15 blocks used", n, ifx n == 1 then "" else "s", st.info.used);
    if nat.play && st.slot  left = tprint("%  ·  the game is running: it may change this card", left);
    return left, ifx st.slot then tprint("card%.mcd", st.slot) else path_filename(st.path);
}

// Text from a save in the app's font: full-width letters and digits as
// ASCII, and "?" for what the font doesn't have (most kanji).
saves_show :: (s: string, font := Font_Id.BOLD) -> string {
    out: String_Builder;
    out.allocator = temp;
    t := s;
    while t.count {
        cp, n := saves_next_cp(t);
        piece := slice(t, 0, n);
        advance(*t, n);
        if cp >= 0xFF01 && cp <= 0xFF5E { append(*out, cast(u8) (cp - 0xFF01 + 0x21)); continue; }
        if cp == 0x3000 { append(*out, " "); continue; }
        if cp >= 0x80 && !font_has_glyph(font, cp) { append(*out, "?"); continue; }
        append(*out, piece);
    }
    return builder_to_string(*out,, temp);
}

#scope_file

saves_next_cp :: (s: string) -> u32, s64 {
    b0 := cast(u32) s[0];
    if b0 < 0x80 || s.count < 2  return b0, 1;
    if b0 >= 0xF0 && s.count >= 4  return ((b0 & 0x07) << 18) | ((cast(u32) s[1] & 0x3F) << 12) | ((cast(u32) s[2] & 0x3F) << 6) | (cast(u32) s[3] & 0x3F), 4;
    if b0 >= 0xE0 && s.count >= 3  return ((b0 & 0x0F) << 12) | ((cast(u32) s[1] & 0x3F) << 6) | (cast(u32) s[2] & 0x3F), 3;
    return ((b0 & 0x1F) << 6) | (cast(u32) s[1] & 0x3F), 2;
}

#scope_export

// --- Drawing ---

draw_save_viewer :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    if !w.saves { w.saves = New(Saves_State); saves_set_source(w.saves, saves_card_path(1), 1); }
    st := w.saves;
    saves_watch(st);
    draw_rect(body, Desk.face);
    salt := hash_id(tprint("saves%", w.id));
    line := max(1.0, floor(S));
    focused := active && desk.focus == w.id && !desk.modal && !menu_is_open() && ui.time > w.opened_at;
    if focused  for k: 0..input.key_count - 1  if input.keys[k] == .F5  desk_do(.SAVES_REFRESH, w.id);

    // The toolbar: the game's two cards, Open, Import, Refresh.
    bar := Rect.{body.x, body.y, body.w, 32 * S};
    draw_etched(bar.x, bar.x + bar.w, bar.y + bar.h - 2 * line);
    bx := bar.x + 4 * S;
    tool :: (label: string, icon: Icon_Kind, enabled: bool, on := false) -> bool #expand {
        tw := toolbar_button_width(label);
        r := Rect.{`bx, `bar.y + 3 * `S, tw, `bar.h - 8 * `S};
        if on  draw_bevel(r, sunken = true, face = rgb(0xF4F7FA));
        clicked := toolbar_button(r, label, icon, enabled, hash_id(label, `salt));
        `bx += tw + 2 * `S;
        return clicked;
    }
    if tool("Card 1", .CARD, true, st.slot == 1)  desk_do(.SAVES_CARD1, w.id);
    if tool("Card 2", .CARD, true, st.slot == 2)  desk_do(.SAVES_CARD2, w.id);
    bx += 6 * S;
    if tool("Open...", .FOLDER, true)  desk_do(.SAVES_OPEN, w.id);
    if bx < bar.x + bar.w - 260 * S {
        if tool("Import...", .FLOPPY, !nat.play)  desk_do(.CARD_IMPORT, w.id);
        if tool("Refresh", .RUN, true)  desk_do(.SAVES_REFRESH, w.id);
    }

    area := Rect.{body.x + 8 * S, bar.y + bar.h + 6 * S, body.w - 16 * S, body.h - bar.h - 14 * S};
    if !st.has_info {
        draw_saves_message(area, st.error);
        return;
    }

    // The list of saves at the left, the chosen one at the right.
    list_w := clamp(area.w * 0.36, 190 * S, 280 * S);
    list := Rect.{area.x, area.y, list_w, area.h - 30 * S};
    draw_saves_list(w, st, list, salt, focused);
    meter := Rect.{list.x, list.y + list.h + 10 * S, list.w, 14 * S};
    draw_aqua_progress(meter, st.info.used / 15.0);

    right := Rect.{list.x + list.w + 10 * S, area.y, area.w - list.w - 10 * S, area.h};
    s := saves_parse(st);
    if !s { draw_saves_message(right, ifx st.info.saves.count then "Choose a save." else "This card is empty."); return; }
    draw_save_pages(w, st, s, right, salt, focused);
}

draw_saves_message :: (r: Rect, text: string) {
    S := ui_scale();
    draw_field(r, rgb(0xFFFFFF));
    draw_icon_glyph(.CARD, r.x + r.w / 2 - 24 * S, r.y + 28 * S, 48 * S);
    style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    y := r.y + 96 * S;
    for para: split(text, "\n",, temp) {
        for wrap_text(para, r.w - 60 * S, style) {
            draw_text_centered(it, r.x + r.w / 2, y, style);
            y += text_line_height(style) * 1.25;
        }
        if !para.count  y += text_line_height(style) * 0.5;
    }
}

// --- The list ---

draw_saves_list :: (w: *Desk_Win, st: *Saves_State, list: Rect, salt: u64, focused: bool) {
    S := ui_scale();
    draw_field(list, rgb(0xFFFFFF));
    view_all := inset(list, 2 * S);
    sb_w := 17 * S;
    row_h := SAVES_ROW_H * S;
    saves := st.info.saves;
    total := saves.count * row_h;
    has_bar := total > view_all.h;
    view := Rect.{view_all.x, view_all.y, view_all.w - (ifx has_bar then sb_w else 0.0), view_all.h};

    if focused {
        for k: 0..input.key_count - 1 {
            key := input.keys[k];
            if key == .UP && saves.count    { st.selected = max(0, st.selected - 1); saves_reveal(st, view.h, row_h); }
            if key == .DOWN && saves.count  { st.selected = min(saves.count - 1, st.selected + 1); saves_reveal(st, view.h, row_h); }
            if key == .HOME && saves.count  { st.selected = 0; saves_reveal(st, view.h, row_h); }
            if key == .END && saves.count   { st.selected = saves.count - 1; saves_reveal(st, view.h, row_h); }
        }
    }
    if !ui.blocked && input.mouse_inside && contains(view, input.mouse_x, input.mouse_y) && input.wheel != 0  st.list_scroll -= input.wheel * row_h;
    if has_bar  draw_v_scrollbar(.{view.x + view.w, view.y, sb_w, view.h}, *st.list_scroll, *st.list_grab, total, view.h, row_h, hash_id("listbar", salt));
    else st.list_scroll = 0;

    push_clip(view);
    title_style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    sub_style := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_soft};
    for * s: saves {
        r := Rect.{view.x, view.y + it_index * row_h - st.list_scroll, view.w, row_h};
        if r.y + r.h < view.y || r.y > view.y + view.h  continue;
        clicked := interact(hash_id(tprint("save%", it_index), salt), ifx contains(view, input.mouse_x, input.mouse_y) then r else Rect.{}, focusable = false);
        if clicked {
            if st.selected != it_index  st.page_scroll = 0;
            st.selected = it_index;
            st.last_row = it_index;
            st.last_click = ui.time;
        }
        selected := it_index == st.selected;
        ink := Desk.ink;
        if selected {
            draw_rect(r, ifx focused then Desk.aqua_dark else rgb(0xC9D3DD));
            if focused  ink = rgb(0xFFFFFF);
        }
        icon := 32 * S;
        draw_save_icon(s, r.x + 8 * S, r.y + (row_h - icon) / 2, icon);
        tx := r.x + 8 * S + icon + 10 * S;
        tw := r.x + r.w - tx - 6 * S;
        title, sub := save_list_text(s);
        title_style.color = ink;
        sub_style.color = ifx selected && focused then rgb(0xFFFFFF, 0.85) else Desk.ink_soft;
        draw_text(ellipsize_middle(title, tw, title_style), tx, r.y + 6 * S, title_style);
        draw_text(ellipsize_middle(sub, tw, sub_style), tx, r.y + 25 * S, sub_style);
    }
}

saves_reveal :: (st: *Saves_State, view_h: float, row_h: float) {
    st.page_scroll = 0;
    y := st.selected * row_h;
    if y < st.list_scroll  st.list_scroll = y;
    if y + row_h > st.list_scroll + view_h  st.list_scroll = y + row_h - view_h;
}

save_list_text :: (s: *Card_Save) -> title: string, sub: string {
    blocks := tprint("% block%", s.blocks, ifx s.blocks == 1 then "" else "s");
    if !s.tokimeki {
        title := ifx s.title.count then saves_show(s.title) else s.name;
        return title, tprint("%  ·  %", s.name, blocks);
    }
    if s.album == 0  return "Tokimeki Memorial System", ifx s.good >= 0 then "The game's records" else "Damaged";
    if s.good < 0  return tprint("Album %", s.album), "Damaged";
    // The date from the save (read without keeping anything).
    p := s.payload;
    date := save_date_text(.{year = p[5], month = p[6], day = p[7], weekday = ifx p[8] < 7 then cast(s64) p[8] else -1});
    return tprint("Album %", s.album), date;
}

// A save's icon, its frames in turn (the BIOS shows them at about 5 a second).
draw_save_icon :: (s: *Card_Save, x: float, y: float, size: float) {
    S := ui_scale();
    if !s.has_header || s.frames <= 0 {
        draw_icon_glyph(.CARD, x + size / 2, y, size);
        return;
    }
    frame := cast(s64) (ui.time * 5) % s.frames;
    if reduced_motion  frame = 0;
    px := size / 16;
    for i: 0..255 {
        r, g, b, a := save_icon_color(s, s.icon[frame][i]);
        if !a  continue;
        draw_rect(.{x + (i % 16) * px, y + (i / 16) * px, px + 0.5, px + 0.5}, Color.{r / 255.0, g / 255.0, b / 255.0, 1});
    }
}

// --- The chosen save ---

ALBUM_TABS  :: string.["Profile", "Stats", "Girls", "Raw"];
SYSTEM_TABS :: string.["Albums", "Raw"];
OTHER_TABS  :: string.["General"];

draw_save_pages :: (w: *Desk_Win, st: *Saves_State, s: *Card_Save, r: Rect, salt: u64, focused: bool) {
    S := ui_scale();
    kind := ifx !s.tokimeki || s.good < 0 then 2 else ifx s.album > 0 then 0 else 1;
    tabs: [] string = OTHER_TABS;
    if kind == 0  tabs = ALBUM_TABS;
    if kind == 1  tabs = SYSTEM_TABS;
    if st.tab_of != kind { st.tab_of = kind; w.tab = 0; st.page_scroll = 0; }
    if w.tab >= tabs.count  w.tab = 0;
    old_tab := w.tab;
    // desk_property_sheet leaves room for OK/Cancel at the bottom: none here.
    page := desk_property_sheet(.{r.x - 8 * S, r.y - 2 * S, r.w + 16 * S, r.h + 52 * S}, tabs, *w.tab, salt);
    if w.tab != old_tab  st.page_scroll = 0;
    inner := inset(page, 12 * S);
    if kind == 2 { draw_other_page(s, inner); return; }
    tab := tabs[w.tab];
    if tab == "Raw" { draw_raw_page(st, s, inner, salt, focused); return; }

    // The pages scroll when the window is small (the scrollbar takes room from the page).
    if st.page_over  inner.w -= 20 * S;
    content_h := 0.0;
    {
        push_clip(inner);
        y := inner.y - st.page_scroll;
        if tab == {
          case "Profile"; content_h = draw_profile_page(st, s, inner, y);
          case "Stats";   content_h = draw_stats_page(st, inner, y);
          case "Girls";   content_h = draw_girls_page(st, inner, y);
          case "Albums";  content_h = draw_albums_page(st, inner, y);
        }
    }
    st.page_over = content_h > inner.h;
    if content_h > inner.h {
        if !ui.blocked && contains(inner, input.mouse_x, input.mouse_y) && input.wheel != 0  st.page_scroll -= input.wheel * 40 * S;
        draw_v_scrollbar(.{page.x + page.w - 19 * S, page.y + 2 * S, 17 * S, page.h - 4 * S}, *st.page_scroll, *st.page_grab, content_h, inner.h, 30 * S, hash_id("pagebar", salt));
    } else st.page_scroll = 0;
}

// A label and its value, one row. Returns the height used.
save_row :: (x: float, y: float, w: float, label: string, value: string, value_color := Desk.ink) -> float {
    S := ui_scale();
    lab := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_soft};
    val := Text_Style.{font = .BOLD, size = 13 * S, color = value_color};
    col := min(120 * S, w * 0.38);
    draw_text(label, x, y, lab);
    lines := wrap_text(value, w - col, val);
    yy := y;
    for lines { draw_text(it, x + col, yy, val); yy += text_line_height(val) * 1.15; }
    return max(24 * S, yy - y + 6 * S);
}

save_integrity :: (s: *Card_Save) -> string, Color {
    if s.copy_ok[0] && s.copy_ok[1]  return "OK (both copies)", Desk.green;
    if s.copy_ok[0]                  return "OK (the backup copy is damaged)", rgb(0xB07A10);
    if s.copy_ok[1]                  return "Damaged; the game loads its backup copy", rgb(0xB07A10);
    return "Damaged: the game can't load it", rgb(0xC03030);
}

draw_profile_page :: (st: *Saves_State, s: *Card_Save, r: Rect, y0: float) -> float {
    S := ui_scale();
    a := *st.album;
    y := y0;
    // The heading: the save's icon, the player's name and the date.
    draw_save_icon(s, r.x, y + 2 * S, 40 * S);
    big := Text_Style.{font = .HEAVY, size = 18 * S, color = Desk.ink};
    name := saves_show(save_player_name(a), .HEAVY);
    if !name.count  name = "(no name yet)";
    draw_text(ellipsize_middle(name, r.w - 56 * S, big), r.x + 52 * S, y, big);
    sub := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.aqua_dark};
    when := save_date_text(a.date);
    if when.count  when = tprint("% year  ·  %", save_ordinal(save_school_year(a.date)), when);
    draw_text(when, r.x + 52 * S, y + 25 * S, sub);
    y += 54 * S;
    desk_heading("PLAYER", r.x, y, r.x + r.w);
    y += 24 * S;
    y += save_row(r.x, y, r.w, "Nickname", ifx a.nickname.count then saves_show(a.nickname) else "—");
    y += save_row(r.x, y, r.w, "Club", save_club_name(a.club));
    bday := save_birthday_text(a.birthday);
    y += save_row(r.x, y, r.w, "Birthday", ifx bday.count then bday else "—");
    y += save_row(r.x, y, r.w, "Blood type", ifx a.birthday.blood >= 0 then SAVE_BLOOD[a.birthday.blood] else "—");
    y += 6 * S;
    desk_heading("ALBUM", r.x, y, r.x + r.w);
    y += 24 * S;
    y += save_row(r.x, y, r.w, "School day", tprint("% (the entrance ceremony was day 1)", a.days + 1));
    endings := 0;
    for a.endings  if it  endings += 1;
    y += save_row(r.x, y, r.w, "Cleared", tprint("%", endings));
    text, color := save_integrity(s);
    y += save_row(r.x, y, r.w, "Save data", text, color);
    y += save_row(r.x, y, r.w, "File", tprint("%  ·  block %", s.name, s.frame));
    return y - y0;
}

draw_stats_page :: (st: *Saves_State, r: Rect, y0: float) -> float {
    S := ui_scale();
    a := *st.album;
    y := y0;
    // Bars on one scale: the next hundred above the highest stat.
    top := 100.0;
    for a.stats  top = max(top, ceil(it / 100) * 100);
    lab := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    num := Text_Style.{font = .HEAVY, size = 12.5 * S, color = Desk.ink};
    label_w := 90 * S;
    num_w := text_width("0000", num);
    bar_w := r.w - label_w - num_w - 12 * S;
    for v, i: a.stats {
        name := SAVE_STAT_NAMES[i];
        draw_text(name, r.x, y + 3 * S, lab);
        bar := Rect.{r.x + label_w, y + 5 * S, bar_w, 12 * S};
        draw_rect(bar, rgb(0xD2DDE7), bar.h / 2, fill_bottom = rgb(0xF5F9FC), border = 1 * S, border_color = rgb(0x8EA2B4));
        f := clamp(v / top, 0, 1);
        if f > 0 {
            stress := i == 8;
            fill := Rect.{bar.x, bar.y, max(bar.h, bar.w * f), bar.h};
            draw_rect(fill, ifx stress then rgb(0xE0607F) else rgb(0x2F8ADB), bar.h / 2,
                      fill_bottom = ifx stress then rgb(0xF6A9BC) else rgb(0x9CD4FA), border = 1 * S,
                      border_color = ifx stress then rgb(0xB03A5A) else rgb(0x1F6FB3));
        }
        value := tprint("%", cast(s64) floor(v));
        draw_text(value, r.x + r.w - text_width(value, num), y + 3 * S, num);
        y += 30 * S;
    }
    y += 4 * S;
    note := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_dim};
    for wrap_text(tprint("The game keeps each stat with a fraction; it shows (and tests) the whole number. Bars are out of %.", cast(s64) top), r.w, note) {
        draw_text(it, r.x, y, note);
        y += text_line_height(note) * 1.2;
    }
    return y - y0;
}

draw_girls_page :: (st: *Saves_State, r: Rect, y0: float) -> float {
    S := ui_scale();
    a := *st.album;
    y := y0;
    head := Text_Style.{font = .HEAVY, size = 11 * S, color = Desk.aqua_dark, tracking = 0.6 * S};
    cell := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    dim := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_dim};
    cols := float.[0, 0.37, 0.58, 0.78];   // name, affection, club, birthday
    x :: (i: s64) -> float #expand { return `r.x + `r.w * cols[i]; }
    draw_text("NAME", x(0), y, head);
    draw_text("AFFECTION", x(1), y, head);
    draw_text("CLUB", x(2), y, head);
    draw_text("BIRTHDAY", x(3), y, head);
    y += 20 * S;
    draw_etched(r.x, r.x + r.w, y - 4 * S);
    row_h := 24 * S;
    warned := 0;
    for g: 0..SAVE_GIRLS - 2 {   // the twelve girls (record 12 is Ijuin)
        p := *a.people[g];
        if g % 2  draw_rect(.{r.x - 4 * S, y, r.w + 8 * S, row_h}, rgb(0xEEF3F7));
        ty := y + (row_h - text_line_height(cell)) / 2;
        if !p.met {
            draw_text("???", x(0) + 18 * S, ty, dim);
            draw_text("not met yet", x(1), ty, dim);
        } else {
            mark := ifx a.endings[g] then "★" else ifx p.warning then "!" else "♥";
            mark_style := cell;
            mark_style.color = ifx p.warning then rgb(0xC03030) else ifx a.endings[g] then rgb(0xD9A520) else Desk.pink;
            draw_text(mark, x(0), ty, mark_style);
            draw_text(ellipsize_middle(SAVE_PEOPLE[g], x(1) - x(0) - 26 * S, cell), x(0) + 18 * S, ty, cell);
            draw_text(tprint("%", p.affection), x(1), ty, cell);
            draw_text(ellipsize_middle(save_club_name(p.club), x(3) - x(2) - 8 * S, cell), x(2), ty, cell);
            bday := save_birthday_text(p.birthday);
            draw_text(ellipsize_middle(ifx bday.count then bday else "—", r.x + r.w - x(3), cell), x(3), ty, cell);
            if p.warning  warned += 1;
        }
        y += row_h;
    }
    y += 10 * S;
    note := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_soft};
    lines := tprint("♥ met   ★ an ending with her seen in this album   ! Yoshio will warn you about her (she feels neglected)\n\nAffection is the value the game keeps for her; how much she likes you also depends on your stats and on her tastes, which the save doesn't hold.");
    for para: split(lines, "\n",, temp) {
        for wrap_text(para, r.w, note) { draw_text(it, r.x, y, note); y += text_line_height(note) * 1.2; }
        if !para.count  y += 4 * S;
    }
    return y - y0;
}

draw_albums_page :: (st: *Saves_State, r: Rect, y0: float) -> float {
    S := ui_scale();
    sys := *st.system;
    y := y0;
    head := Text_Style.{font = .HEAVY, size = 18 * S, color = Desk.ink};
    draw_text("Tokimeki Memorial System", r.x, y, head);
    y += 30 * S;
    clears := 0;
    for sys.clears  if it  clears += 1;
    y += save_row(r.x, y, r.w, "Endings seen", tprint("% of %", clears, SAVE_GIRLS));
    if clears {
        names: [..] string;
        names.allocator = temp;
        for sys.clears  if it  array_add(*names, SAVE_PEOPLE[it_index]);
        y += save_row(r.x, y, r.w, "With", join(..names, ", ",, temp));
    }
    y += save_row(r.x, y, r.w, "Last played", ifx sys.current > 0 then tprint("Album %", sys.current) else "—");
    s := saves_selected(st);
    if s { text, color := save_integrity(s); y += save_row(r.x, y, r.w, "Save data", text, color); }
    y += 6 * S;
    desk_heading("ALBUMS", r.x, y, r.x + r.w);
    y += 24 * S;
    any := false;
    for n: 1..15 {
        a := *sys.albums[n];
        if a.state == 0  continue;
        any = true;
        if a.state == 0xFF { y += save_row(r.x, y, r.w, tprint("Album %", n), "Damaged", rgb(0xC03030)); continue; }
        who := saves_show(tprint("% %", a.given, a.family));
        if trim(who) == ""  who = "(no name yet)";
        y += save_row(r.x, y, r.w, tprint("Album %", n), tprint("%  ·  %  ·  %", who, save_date_text(a.date), save_club_name(a.club)));
    }
    if !any  y += save_row(r.x, y, r.w, "", "No albums yet.");
    return y - y0;
}

draw_other_page :: (s: *Card_Save, r: Rect) {
    S := ui_scale();
    y := r.y;
    draw_save_icon(s, r.x, y, 40 * S);
    big := Text_Style.{font = .HEAVY, size = 16 * S, color = Desk.ink};
    title := ifx s.title.count then saves_show(s.title, .HEAVY) else s.name;
    draw_text(ellipsize_middle(title, r.w - 56 * S, big), r.x + 52 * S, y + 8 * S, big);
    y += 56 * S;
    y += save_row(r.x, y, r.w, "File", s.name);
    y += save_row(r.x, y, r.w, "Size", tprint("% block% (% KB)", s.blocks, ifx s.blocks == 1 then "" else "s", s.blocks * 8));
    y += save_row(r.x, y, r.w, "First block", tprint("%", s.frame));
    if s.tokimeki {
        text, color := save_integrity(s);
        y += save_row(r.x, y, r.w, "Save data", text, color);
    } else {
        y += save_row(r.x, y, r.w, "", "This save belongs to another game. The Save Viewer reads Tokimeki Memorial's saves.");
    }
}

// --- Raw: the payload in hex, with the field under the mouse ---

Raw_Field :: struct { at: s64; size: s64; name: string; }

ALBUM_FIELDS :: Raw_Field.[
    .{0x000, 4, "Checksum (byte sum of the rest)"},
    .{0x004, 1, "Not decoded (RAM 0x800E62BD)"},
    .{0x005, 4, "Date: year, month, day, weekday"},
    .{0x00A, 2, "Days since 95/4/4"},
    .{0x00C, 0x40, "Holiday table"},
    .{0x04C, 0x40, "Not decoded (RAM 0x800E6304)"},
    .{0x08C, 16, "Player: full name"},
    .{0x09C, 8, "Player: family name"},
    .{0x0A4, 8, "Player: given name"},
    .{0x0AC, 16, "Player: nickname"},
    .{0x0BC, 4, "Player: club (top 4 bits)"},
    .{0x0C0, 4, "Player: birthday and blood type"},
    .{0x0C4, 36, "Player: stats (16.16)"},
    .{0x0E8, 0x20, "Player: flags, not decoded"},
    .{0x108, 0x380, "Character records (0x38 each)"},
    .{0x488, 16, "Endings seen in this album"},
    .{0x498, 32, "Appointments"},
    .{0x4B8, 48, "Club levels"},
    .{0x4E8, 0x100, "Event flags"},
    .{0x5E8, 0x34, "Not decoded (RAM 0x800E69A8)"},
    .{0x61C, 0x800, "History log (8 bytes an entry)"},
    .{0xE1C, 0x14, "Settings and state bytes"},
];

SYSTEM_FIELDS :: Raw_Field.[
    .{0x000, 4, "Checksum (byte sum of the rest)"},
    .{0x004, 16, "Album states (0 empty, 0xFF damaged)"},
    .{0x014, 16, "Endings seen, by girl"},
    .{0x024, 3, "State; the album played last"},
    .{0x028, 0x2E, "Not decoded"},
    .{0x056, 0x800, "Not decoded (RAM 0x800E7D68)"},
    .{0x856, 0x30, "Album dates: years, months, days"},
    .{0x886, 0x100, "Album names: family, given"},
    .{0x986, 0x100, "Album nicknames"},
    .{0xA86, 16, "Album clubs"},
    .{0xA98, 0x440, "Not decoded"},
];

raw_field_name :: (album: bool, at: s64) -> string {
    fields: [] Raw_Field = ALBUM_FIELDS;
    if !album  fields = SYSTEM_FIELDS;
    for fields  if at >= it.at && at < it.at + it.size {
        if album && it.at == 0x108 {
            g := (at - 0x108) / 0x38;
            o := (at - 0x108) % 0x38;
            what := ifx o == 2 || o == 3 then "score B base" else ifx o == 6 || o == 7 then "affection" else ifx o >= 0x0C && o < 0x10 then "flags (met, warning, club)" else ifx o >= 0x10 && o < 0x14 then "birthday" else "not decoded";
            return tprint("% (record %): %", SAVE_PEOPLE[g], g, what);
        }
        if album && it.at == 0x0C4  return tprint("Player: %", SAVE_STAT_NAMES[(at - 0x0C4) / 4]);
        return it.name;
    }
    return "Not decoded";
}

draw_raw_page :: (st: *Saves_State, s: *Card_Save, r: Rect, salt: u64, focused: bool) {
    S := ui_scale();
    p := s.payload;
    mono := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink};
    dim := Text_Style.{font = .BOLD, size = 11.5 * S, color = Desk.ink_dim};
    info_h := 40 * S;
    view := Rect.{r.x, r.y, r.w - 19 * S, r.h - info_h};
    row_h := text_line_height(mono) * 1.25;
    rows := p.count / 16;
    total := rows * row_h;
    if !ui.blocked && contains(view, input.mouse_x, input.mouse_y) && input.wheel != 0  st.page_scroll -= input.wheel * 3 * row_h;
    if focused {
        for k: 0..input.key_count - 1 {
            if input.keys[k] == .PAGE_DOWN  st.page_scroll += view.h;
            if input.keys[k] == .PAGE_UP    st.page_scroll -= view.h;
        }
    }
    draw_v_scrollbar(.{view.x + view.w + 2 * S, view.y, 17 * S, view.h}, *st.page_scroll, *st.page_grab, total, view.h, row_h, hash_id("rawbar", salt));

    // Columns: the offset, 16 bytes, at a width the digits fit in.
    digit := text_width("0", mono);
    off_w := digit * 5;
    cell_w := max(digit * 2.6, (view.w - off_w) / 16);
    hover := -1;
    {
        push_clip(view);
        first := cast(s64) (st.page_scroll / row_h);
        for row: first..min(rows - 1, first + cast(s64) (view.h / row_h) + 1) {
            y := view.y + row * row_h - st.page_scroll;
            draw_text(tprint("%", formatInt(row * 16, base = 16, minimum_digits = 4)), view.x, y, dim);
            for c: 0..15 {
                at := row * 16 + c;
                cx := view.x + off_w + c * cell_w;
                cr := Rect.{cx - 2 * S, y, cell_w, row_h};
                if contains(cr, input.mouse_x, input.mouse_y) && contains(view, input.mouse_x, input.mouse_y)  hover = at;
                style := ifx p[at] then mono else dim;
                if hover == at  draw_rect(cr, rgb(0xC9DDF0));
                draw_text(tprint("%", formatInt(p[at], base = 16, minimum_digits = 2)), cx, y, style);
            }
        }
    }
    // The field under the mouse.
    box := Rect.{r.x, r.y + r.h - info_h + 6 * S, r.w, info_h - 6 * S};
    draw_field(box, rgb(0xFFFFFF));
    text := ifx hover >= 0 then tprint("+%:  %  (block +%)", formatInt(hover, base = 16, minimum_digits = 3), raw_field_name(s.album > 0, hover),
                                       formatInt(SAVE_PAYLOAD + s.good * SAVE_PAYLOAD_SIZE + hover, base = 16, minimum_digits = 4))
            else tprint("Copy %, % bytes. Point at a byte to see what it is.", s.good, p.count);
    draw_text(ellipsize_middle(text, box.w - 16 * S, mono), box.x + 8 * S, box.y + (box.h - text_line_height(mono)) / 2, mono);
}
