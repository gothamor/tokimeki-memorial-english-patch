// Control Panel ▸ Updates, and the update button in the title bar
// (update/update.jai does the work).
//
// The title bar's button shows on every screen once there's something to
// do: "Update to 1.1" (a click downloads and installs it), "Updating... 40%",
// "Restart to update". When this copy can't update itself (a protected
// folder, a translocated Mac app) or it failed, a click opens this page
// instead, which says why and offers the download page.

UPDATES_PANEL_TIP :: "Checks for a new version of this app and installs it.";

// The Updates page's sentence about privacy and safety.
UPDATES_ABOUT :: "Once a day the app asks GitHub for the newest version. Nothing about you or your game is sent. Updates are signed, so only the project's own releases are installed. Your saves, settings, notes and the PC build stay as they are.";

update_open_panel :: () {
    if app.mode != .NATIVE  set_mode(.NATIVE);
    open_panel(.UPDATES);
}

// Something said about the update, on the side that's showing.
update_say :: (text: string) {
    if app.mode == .PATCH  say(text);
    else nat_say(text, important = true);
}

update_status_text :: () -> string {
    u := *updater;
    if u.state == {
      case .CHECKING;    return "Checking for updates...";
      case .CURRENT;     return tprint("You have the newest version (%).", APP_VERSION);
      case .AVAILABLE;
        if u.problem.count  return tprint("Version % is available.\n%", u.latest.version, u.problem);
        return tprint("Version % is available. Update Now downloads and installs it; the app restarts when you say so.", u.latest.version);
      case .DOWNLOADING; return tprint("Downloading version %...", u.latest.version);
      case .READY;       return tprint("Version % is installed. Restart the app to start using it (it's used anyway the next time you open the app).", u.latest.version);
      case .FAILED;
        if u.latest.file.count  return tprint("Couldn't install version %: %", u.latest.version, u.error);
        return tprint("Couldn't check for updates: %", u.error);
    }
    if !u.auto_check  return "Automatic checks are off. Check Now looks for a new version.";
    return "Not checked yet: the app checks a few seconds after it starts.";
}

update_last_checked_text :: () -> string {
    if updater.last_check <= 0  return "";
    when := to_calendar(seconds_to_apollo(updater.last_check), .LOCAL);
    MONTHS :: string.["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    return tprint("Last checked % %, % at %.", MONTHS[clamp(when.month_starting_at_0, 0, 11)], when.day_of_month_starting_at_0 + 1, when.year,
                  clock_text(when, files.display.clock_24h));
}

draw_updates_page :: (w: *Desk_Win, page: Rect, salt: u64) {
    S := ui_scale();
    u := *updater;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 16 * S;
    inner_w := page.w - 32 * S;
    right := page.x + page.w - 14 * S;
    para :: (text: string, s: Text_Style) #expand {
        for line: split(text, "\n",, temp)  for wrap_text(line, `inner_w, s) { draw_text(it, `x, `y, s); `y += text_line_height(s); }
    }

    draw_icon_glyph(.WEB, x + 18 * S, y, 36 * S);
    draw_text(INSTALL_NAME, x + 48 * S, y + 2 * S, Text_Style.{font = .HEAVY, size = 13.5 * S, color = Desk.ink});
    draw_text(tprint("Version %", APP_VERSION), x + 48 * S, y + 22 * S, soft);
    y += 52 * S;
    draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
    y += 12 * S;

    desk_heading("UPDATES", x, y, right);
    y += 24 * S;
    para(update_status_text(), style);
    last := update_last_checked_text();
    if last.count && u.state != .CHECKING && u.state != .DOWNLOADING { y += 4 * S; para(last, soft); }
    y += 10 * S;
    if u.state == .DOWNLOADING {
        bar := Rect.{x, y, inner_w, 16 * S};
        draw_field(bar, rgb(0xFFFFFF));
        f := ifx UPDATE_SHOWS_PROGRESS then update_progress() else 0.5 + 0.5 * sin(ui.time * 3);
        fill := Rect.{bar.x + 2 * S, bar.y + 2 * S, (bar.w - 4 * S) * f, bar.h - 4 * S};
        if !UPDATE_SHOWS_PROGRESS { fill.w = (bar.w - 4 * S) * 0.25; fill.x = bar.x + 2 * S + (bar.w - 4 * S) * 0.75 * f; }
        draw_rect(fill, Desk.aqua_dark, 2 * S);
        y += 26 * S;
    }

    // Check Now, and what can be done next.
    busy := u.task != null;
    if button("Check Now", .{x, y, 120 * S, 28 * S}, .GEL_SMALL, tprint("upcheck%", w.id), enabled = !busy && u.state != .READY)  update_check();
    action := "";
    enabled := !busy;
    if u.state == {
      case .AVAILABLE;   action = ifx u.problem.count then "Download Page" else "Update Now";
      case .DOWNLOADING; action = "Updating..."; enabled = false;
      case .READY;       action = "Restart Now";
      case .FAILED;      if u.latest.file.count && !u.problem.count  action = "Try Again";
    }
    if action.count && button(action, .{x + 128 * S, y, 130 * S, 28 * S}, .GEL_SMALL, tprint("upgo%", w.id), enabled = enabled) {
        if action == "Download Page"  open_url(update_release_page(u.latest.tag));
        else if action == "Restart Now" { refused := update_restart(); if refused.count  desk_message(.INFO, "Updates", refused); }
        else update_install();
    }
    notes := ifx u.latest.tag.count then "What's New" else "All Releases";
    notes_x := x + (ifx action.count then 266 else 128) * S;
    if button(notes, .{notes_x, y, 120 * S, 28 * S}, .GEL_SMALL, tprint("upnotes%", w.id))  open_url(update_release_page(u.latest.tag));
    y += 44 * S;

    desk_heading("AUTOMATIC UPDATES", x, y, right);
    y += 24 * S;
    if desk_checkbox(x, y, inner_w, "Check for updates automatically", *u.auto_check, salt) {
        if u.auto_check  u.retry_at = 0;
        save_settings();
    }
    y += 30 * S;
    para(UPDATES_ABOUT, soft);
}

// --- The title bar's button ---

draw_update_pill :: (right: float, caption_h: float) {
    u := *updater;
    label: string;
    if u.state == {
      case .AVAILABLE;   label = tprint("Update to %", u.latest.version);
      case .DOWNLOADING;
        label = "Updating...";
        if UPDATE_SHOWS_PROGRESS  label = join(tprint("Updating... %", cast(s64) (update_progress() * 100)), "%",, temp);
      case .READY;       label = "Restart to update";
      case .FAILED;      if u.latest.file.count  label = "Update failed";
    }
    if !label.count  return;
    S := ui_scale();
    style := Text_Style.{font = .HEAVY, size = 12.5 * S, color = rgb(0xFFFFFF)};
    h := 26 * S;
    w := text_width(label, style) + 46 * S;
    r := Rect.{right - w, (caption_h - h) / 2, w, h};
    if r.x < 330 * S  return;   // a narrow window: the title comes first (Control Panel ▸ Updates still has it)
    // The window's caption mustn't take this click (window_*.jai).
    if chrome_button_count < chrome_buttons.count { chrome_buttons[chrome_button_count] = r; chrome_button_count += 1; }

    clicked, a := interact(hash_id("update-pill"), r, focusable = false);
    hv := a.hover.value;
    pv := a.press.value;
    rr := scale_rect(r, 1 + 0.03 * hv - 0.04 * pv);
    radius := rr.h / 2;
    pulse := ifx reduced_motion || u.state == .DOWNLOADING then 0.5 else 0.5 + 0.5 * sin(ui.time * 3.4);
    draw_shadow(rr, radius, (7 + 3 * hv) * S, rgb(0x6A1440, 0.25), 3 * S);
    top := mix(rgb(0xD93A7E), rgb(0xF0609E), 0.35 * pulse + 0.3 * hv);
    bottom := mix(rgb(0xFF9DC4), rgb(0xFFCADF), 0.6 * pulse);
    if u.state == .FAILED { top = rgb(0xB4566E); bottom = rgb(0xE6A3B4); }
    draw_gel(rr, radius, mix(top, rgb(0xB82E68), pv), bottom, rgb(0x9E2058, 0.9));
    if u.state == .DOWNLOADING && UPDATE_SHOWS_PROGRESS {
        fill := rr;
        fill.w = max(rr.h, rr.w * update_progress());
        draw_rect(fill, rgb(0xFFFFFF, 0.28), radius);
    }
    hr := 7 * S;
    hx := rr.x + 17 * S;
    hy := rr.y + rr.h / 2;
    draw_shape(.HEART, .{hx - hr, hy - hr * 0.9, 2 * hr, 2 * hr * 0.92}, .{fill = rgb(0xFFFFFF)});
    text_r := Rect.{rr.x + 26 * S, rr.y, rr.w - 34 * S, rr.h};
    shadow := style;
    shadow.color = rgb(0x8A1A4A, 0.45);
    draw_label_centered(label, .{text_r.x, text_r.y + 1 * S, text_r.w, text_r.h}, shadow);
    draw_label_centered(label, text_r, style);
    if clicked  update_pill_clicked();
}

update_pill_clicked :: () {
    u := *updater;
    if u.state == .AVAILABLE && !u.problem.count { update_install(); return; }
    if u.state == .DOWNLOADING  return;
    if u.state == .READY {
        refused := update_restart();
        if refused.count  update_say(refused);
        return;
    }
    update_open_panel();   // why it can't, or what failed
}
