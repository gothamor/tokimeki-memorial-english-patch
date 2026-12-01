// --- Properties ---

draw_properties :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    it := find_item(w.item);
    if !it { w.closed = true; return; }
    draw_rect(body, Desk.face);
    // A "General" tab over its page, as a property sheet has.
    page := Rect.{body.x + 8 * S, body.y + 30 * S, body.w - 16 * S, body.h - 80 * S};
    tab := Rect.{page.x, page.y - 24 * S, 86 * S, 26 * S};
    draw_bevel(page);
    draw_bevel(tab);
    draw_rect(.{tab.x + 1 * S, page.y - 1 * S, tab.w - 3 * S, 3 * S}, Desk.face);
    tab_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    draw_label_centered("General", tab, tab_style);

    x := page.x + 16 * S;
    y := page.y + 16 * S;
    draw_icon_glyph(item_icon(it), x + 18 * S, y, 36 * S);
    if item_shortcut(it)  draw_shortcut_arrow(x, y + 25 * S, 11 * S);
    name_box := Rect.{x + 54 * S, y + 6 * S, page.w - 86 * S, 26 * S};
    draw_field(name_box, rgb(0xFFFFFF));
    draw_text(ellipsize_middle(item_label(it), name_box.w - 12 * S, tab_style), name_box.x + 6 * S, name_box.y + (name_box.h - text_line_height(tab_style)) / 2, tab_style);
    y += 52 * S;
    draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
    y += 12 * S;

    label_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink_soft};
    value_style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    value_x := x + 96 * S;
    value_w := page.x + page.w - 14 * S - value_x;
    row :: (label: string, value: string) #expand {
        draw_text(label, `x, `y, `label_style);
        lines := wrap_text(value, `value_w, `value_style);
        if lines.count > 3  lines.count = 3;
        for lines  draw_text(ellipsize_middle(it, `value_w, `value_style), `value_x, `y + it_index * 18 * `S, `value_style);
        `y += max(1, lines.count) * 18 * `S + 8 * `S;
    }
    row("Type:", item_type_name(it));
    location := ifx it.trashed then "Trash" else "Desktop";
    if it.kind == .NOTE && files.folder.count  location = ifx it.trashed then trash_dir() else desktop_dir();
    row("Location:", location);
    if it.kind == {
      case .NOTE;
        if files.folder.count {
            modtime, size, ok := file_modtime_and_size(note_path(it));
            if ok {
                row("Size:", tprint("% byte%", size, ifx size == 1 then "" else "s"));
                row("Modified:", format_time(modtime));
            }
        } else row("Size:", tprint("% bytes", it.memory.count));
      case .CDROM;
        row("Contains:", ifx nat.has_check then tprint("Tokimeki Memorial (%)", ifx nat.check.status == .ALREADY_ENGLISH then "English copy" else "original disc") else "No disc");
        if nat.has_check  row("Image:", nat.disc_path);
      case .APP;
        status := ifx !nat.has_check then "Needs your disc" else ifx nat.state == .CURRENT then "Built and ready to play" else ifx nat.state == .OUT_OF_DATE then "Out of date: rebuild to update" else "Not built yet";
        row("Status:", status);
        row("Built in:", nat.build_dir);
      case .SAVES;
        row("Folder:", nat.saves_dir);
      case .CARD;
        row("Opens:", "Imports a memory card file (.mcd, .mcr, .gme) into card 1");
      case .PATCH;
        row("Target:", "The English disc patcher, on the other side of this app");
      case .WEB;
        row("URL:", PROJECT_URL);
      case .LETTER;
        row("From:", "(No name)");
        row("Found:", "In your shoe locker");
      case .PHOTO;
        row("Dimensions:", "640 × 480");
        row("Taken:", "April 6, 1995");
      case .TRASH;
        n := trash_count();
        row("Contains:", tprint("% item%", n, ifx n == 1 then "" else "s"));
    }

    ok := Rect.{body.x + body.w - 96 * S, body.y + body.h - 40 * S, 84 * S, 28 * S};
    if button("OK", ok, .GEL_SMALL, tprint("props%", w.id))  w.closed = true;
}

format_time :: (t: Apollo_Time) -> string {
    c := to_calendar(t, .LOCAL);
    MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    return tprint("% %, %, %:%", MONTHS[c.month_starting_at_0], c.day_of_month_starting_at_0 + 1, c.year, c.hour, formatInt(c.minute, minimum_digits = 2));
}
