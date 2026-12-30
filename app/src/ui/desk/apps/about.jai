// About: what this app is, its version and the translation's revision ID, where
// the project lives and how to reach its author, and the disclaimer (Start ▸
// About, or Run ▸ "about"/"winver"). Copy Info puts the version, revision and
// system on the clipboard, for a bug report.

ABOUT_X_HANDLE :: "@gothamor";
ABOUT_X_URL    :: "https://x.com/gothamor";
ABOUT_EMAIL    :: "real@gothamor.com";
ABOUT_DISCLAIMER :: "This is an unofficial fan translation. It is not affiliated with, endorsed by or sponsored by Konami. Tokimeki Memorial and all related names, characters and artwork are trademarks and copyrights of Konami Digital Entertainment.";
ABOUT_NO_GAME    :: "The app contains no game data. It needs your own copy of the disc, and it never changes your original files.";

open_about :: (from := Rect.{}) {
    if app.mode != .NATIVE  set_mode(.NATIVE);
    desk_open_window(.ABOUT, from = from);
}

about_patch_id :: () -> string {
    return ifx app.bundle_ok then translation_id_short(*app.bundle) else "none";
}

about_info_text :: () -> string {
    return tprint("% %\nRevision %\nSystem: %\n%\n", INSTALL_NAME, APP_VERSION, about_patch_id(), UPDATE_PLATFORM, PROJECT_URL);
}

draw_about :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := body.x + 20 * S;
    y := body.y + 18 * S;
    inner_w := body.w - 40 * S;
    right := body.x + body.w - 18 * S;

    // The heart, the name, the version and the patch.
    heart := Rect.{x, y + 4 * S, 40 * S, 36 * S};
    draw_shape(.HEART, heart, .{fill = rgb(0xFF6A8B), fill_bottom = Theme.heart_red});
    tx := x + 54 * S;
    nx := tx + draw_text("Tokimeki Memorial", tx, y, Text_Style.{font = .HEAVY, size = 17 * S, color = Desk.ink});
    draw_text("  English Patch", nx, y, Text_Style.{font = .HEAVY, size = 17 * S, color = Desk.pink});
    revision := tprint("Version %   ·   %   ·   %", APP_VERSION, translation_title(translations.active), about_patch_id());
    draw_text(ellipsize_middle(revision, right - tx, soft), tx, y + 26 * S, soft);
    y += 56 * S;
    desk_paragraph(x, *y, inner_w, style, "An English translation of Tokimeki Memorial: Forever with You (PlayStation, SLPM-86053): a patcher for your disc image, and the game built to run natively on this computer from your own disc.");
    y += 14 * S;

    // Links: a click opens them.
    desk_heading("LINKS", x, y, right);
    y += 26 * S;
    link :: (label: string, text: string, url: string) #expand {
        draw_text(label, x, y, soft);
        lx := x + 76 * S;
        base := style;
        lw := text_width(text, base);
        clicked, a := interact(hash_id(label, hash_id(tprint("about%", w.id))), .{lx - 3 * S, y - 2 * S, lw + 6 * S, 20 * S}, focusable = false);
        base.color = mix(Desk.pink, Desk.aqua_dark, a.hover.value);
        draw_text(text, lx, y, base);
        draw_rect(.{lx, y + 17 * S, lw * max(a.hover.value, 0.0), 1.2 * S}, base.color);
        if clicked  open_url(url);
        y += 24 * S;
    }
    link("Project", "github.com/gothamor/tokimeki-memorial-english-patch", PROJECT_URL);
    link("Releases", "Every version and what changed", tprint("%/releases", PROJECT_URL));
    link("Problems", "Report a bug on GitHub", tprint("%/issues", PROJECT_URL));
    link("X", ABOUT_X_HANDLE, ABOUT_X_URL);
    link("Email", ABOUT_EMAIL, tprint("mailto:%", ABOUT_EMAIL));
    y += 8 * S;

    desk_heading("DISCLAIMER", x, y, right);
    y += 26 * S;
    desk_paragraph(x, *y, inner_w, soft, ABOUT_DISCLAIMER);
    y += 6 * S;
    desk_paragraph(x, *y, inner_w, soft, ABOUT_NO_GAME);

    // Copy Info and OK; Enter and Esc close it.
    salt := tprint("about%", w.id);
    by := body.y + body.h - 44 * S;
    draw_text(tprint("System: %", UPDATE_PLATFORM), x, by + 6 * S, soft);
    bw := 96 * S;
    if button("OK", .{right - bw, by, bw, 28 * S}, .GEL_SMALL, salt)  w.closed = true;
    if button("Copy Info", .{right - 2 * bw - 10 * S, by, bw, 28 * S}, .GEL_SMALL, salt) {
        os_clipboard_set_text(about_info_text());
        nat_say("The version, revision and system are on the clipboard, ready to paste into a bug report.");
    }
    if active && ui.time > w.opened_at  for k: 0..input.key_count - 1 {
        if input.keys[k] == .ENTER || input.keys[k] == .ESCAPE  w.closed = true;
    }
}
