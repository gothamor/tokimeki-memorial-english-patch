// Control Panel > Translations. The empty filename always means the embedded
// bundle. Only a leaf name inside the managed directory goes into settings.
// The source revision is for display. Pin the actual file with SHA-256.
Translation_Row :: struct {
    name, revision, digest: string;
    bytes: s64;
}

translations: struct {
    folder, active, active_hash: string;
    builtin: Bundle;
    migrated: bool;
    warning: string;
    job: *Translation_Task;
    rows: [..] Translation_Row;
    selected: s64;
    note: string;
    offer_path, offer_hash: string;
    replace, removing: bool;
}

translation_title :: (name: string) -> string {
    if !name.count  return "Built-in English";
    return slice(name, 0, name.count - 4);
}

translation_filename :: (name: string) -> bool {
    if name.count <= 4 || !ends_with_nocase(name, ".tkp") || name != trim(name)  return false;
    for name  if it < 32 || it == #char "/" || it == #char "\\" || it == #char ":"  return false;
    return true;
}

translation_setting :: (line: string) -> bool {
    if begins_with(line, "translation=")  translations.active = copy_string(slice(line, 12, line.count - 12));
    else if begins_with(line, "translation_sha256=")  translations.active_hash = copy_string(slice(line, 19, line.count - 19));
    else if line == "translation_migrated=1"  translations.migrated = true;
    else return false;
    return true;
}

translation_settings :: () -> string {
    t := *translations;
    return tprint("translation=%\ntranslation_sha256=%\ntranslation_migrated=%\n",
                  t.active, t.active_hash, ifx t.migrated then 1 else 0);
}

// On success a custom bundle owns its raw bytes. Its tables are views into them.
translation_read :: (path: string) -> Bundle, error: string {
    kind, size := os_path_kind(path);
    if kind != .FILE || size <= 0  return .{}, "Missing or empty translation.";
    if size > cast(s64) translations.builtin.header.track_size  return .{}, "Translation file is too large.";
    raw, read := read_entire_file(path, log_errors = false);
    if !read  return .{}, "Couldn't read the translation.";
    b, ok, problem := parse_bundle(raw);
    if ok  problem = translation_problem(b, translations.builtin);
    if !problem.count  return b, "";
    free(raw);
    return .{}, problem;
}

translation_digest :: (b: Bundle) -> string {
    return sha256_hex(b.raw.data, b.raw.count);
}

translation_restore :: () {
    t := *translations;
    t.builtin = app.bundle;
    if t.active.count {
        if t.folder.count && translation_filename(t.active) {
            path := path_combine(t.folder, t.active);
            b, problem := translation_read(path);
            if !problem.count {
                if translation_digest(b) == t.active_hash {
                    app.bundle = b;
                    app.bundle_source = copy_string(path);
                    return;
                }
                free(b.raw);
            }
        }
        t.warning = "The selected translation is missing, damaged or changed. Using built-in English. Check Control Panel > Translations.";
        free(t.active);
        t.active = "";
    }
    free(t.active_hash);
    t.active_hash = copy_string(translation_digest(t.builtin));
}

translation_migration_poll :: () {
    t := *translations;
    if !app.bundle_ok || !app.settings_path.count  return;
    if t.warning.count && app.mode != .SPLIT && !nat.check_task && !app.disc_task {
        if app.mode == .PATCH  say(t.warning);
        else nat_say(t.warning, important = true);
        t.warning = "";
        save_settings();
    }
    if t.migrated || !desk_interactive() || desk.modal || !desk.launcher || t.job  return;
    t.migrated = true;
    save_settings();
    path := path_combine(os_executable_folder(), "english.tkp");
    if os_path_kind(path) == .FILE  translation_offer(path);
}

translation_note :: (message: string) {
    free(translations.note);
    translations.note = copy_string(message);
}

translation_clear_offer :: () {
    t := *translations;
    free(t.offer_path);
    free(t.offer_hash);
    t.offer_path = "";
    t.offer_hash = "";
    t.replace = false;
    t.removing = false;
}

// A single worker owns the list and pending import while a task runs. The
// UI never touches them until the worker returns. Only the UI swaps bundles.
Translation_Action :: enum { REFRESH; OFFER; INSTALL; APPLY; REMOVE; }
Translation_Task :: struct {
    #as using task: Task;
    action: Translation_Action;
    path: string;
    use, close_after: bool;
    activate: bool;
    name: string;
    bundle: Bundle;
    done: bool;
}

translation_start :: (action: Translation_Action, path := "", use := false, close_after := false) {
    if translations.job || !app.bundle_ok  return;
    j := New(Translation_Task);
    j.action = action;
    j.path = copy_string(path);
    j.use = use;
    j.close_after = close_after;
    translations.job = j;
    task_start(j, translation_work);
}

translation_offer :: (path: string) {
    if !app.bundle_ok  return;
    if translations.job {
        nat_say("Wait for the current translation task to finish, then drop the file again.", important = true);
        return;
    }
    desk_open_window(.PANEL, cast(s64) Panel.TRANSLATIONS + 1);
    translation_start(.OFFER, path);
}

translation_work :: (task: *Task) {
    j := cast(*Translation_Task) task;
    defer reset_temporary_storage();
    t := *translations;
    if j.action == .APPLY {
        row := t.rows[t.selected];
        if !row.name.count  j.bundle = t.builtin;
        else {
            b, problem := translation_read(path_combine(t.folder, row.name));
            if problem.count { translation_note(problem); return; }
            if translation_digest(b) != row.digest {
                free(b.raw);
                translation_note("The file changed. Reopen Translations to review it.");
                return;
            }
            j.bundle = b;
        }
        j.name = copy_string(row.name);
        j.activate = true;
        translation_note("");
        return;
    }
    if j.action == .INSTALL {
        if !translation_install(j)  return;
    }
    if j.action == .REMOVE {
        row := t.rows[t.selected];
        if !os_delete_file(path_combine(t.folder, row.name)) {
            translation_note("Couldn't remove the file.");
            return;
        }
        if row.name == t.active { j.bundle = t.builtin; j.activate = true; }
    }
    translation_refresh();
    if j.action == .OFFER  translation_review(j.path);
    if j.action == .REMOVE  translation_note("Translation removed.");
    if j.action == .INSTALL  translation_note(ifx j.use then "Installed and selected." else "Installed. Select it and click Apply to use it.");
}

translation_poll :: () {
    t := *translations;
    j := t.job;
    if !j  return;
    if !j.done {
        if !task_finished(j)  return;
        j.done = true;
    }
    if j.activate {
        if !translation_can_change()  return;
        translation_activate(j.name, j.bundle);
        for row, i: t.rows  if row.name == j.name  t.selected = i;
    }
    w := desk_find_kind(.PANEL, cast(s64) Panel.TRANSLATIONS + 1);
    if w {
        w.scroll = max(0, t.selected - 1) * 26 * ui_scale();
        if j.activate && j.close_after  w.closed = true;
    }
    free(j.name);
    free(j.path);
    free(j);
    t.job = null;
}

translation_refresh :: () {
    t := *translations;
    translation_clear_offer();
    translation_note("");
    for t.rows { free(it.name); free(it.revision); free(it.digest); }
    t.rows.count = 0;
    t.selected = 0;
    add :: (name: string, b: Bundle) {
        row := Translation_Row.{copy_string(name), copy_string(translation_id_short(*b)),
                                copy_string(translation_digest(b)), b.raw.count};
        if name == translations.active {
            if row.digest == translations.active_hash  translations.selected = translations.rows.count;
            else translation_note("The installed file changed. Review it before selecting it again.");
        }
        array_add(*translations.rows, row);
    }
    add("", t.builtin);
    if !t.folder.count { translation_note("No settings folder is available."); return; }
    if !app.settings_path.count && os_path_kind(t.folder) != .DIRECTORY  return;
    if !os_make_directory(t.folder) {
        translation_note("Couldn't open the translations folder.");
        return;
    }
    names, ok := os_list_directory(t.folder, files_only = true);
    if !ok { translation_note("Couldn't list translations."); return; }
    quick_sort(names, (a: string, b: string) -> s64 { return compare_nocase(a, b); });
    for names {
        if !translation_filename(it)  continue;
        b, problem := translation_read(path_combine(t.folder, it));
        if problem.count { translation_note(tprint("%  %", it, problem)); continue; }
        add(it, b);
        free(b.raw);
    }
}

translation_review :: (path: string) {
    t := *translations;
    if !t.folder.count  return;
    name := path_name(path);
    if !translation_filename(name) { translation_note("Choose a .tkp file with a valid filename."); return; }
    b, problem := translation_read(path);
    if problem.count { translation_note(problem); return; }
    defer free(b.raw);
    digest := translation_digest(b);
    for row, i: t.rows {
        if row.digest == digest {
            t.selected = i;
            translation_note("Already installed. Choose Apply to use it.");
            return;
        }
    }
    t.replace = os_path_kind(path_combine(t.folder, name)) != .NONE;
    t.offer_path = copy_string(path);
    t.offer_hash = copy_string(digest);
}

// No worker may still hold a view of the old bundle when its bytes are freed.
translation_can_change :: () -> bool {
    if native_busy() || app.job_running || app.disc_task || app.output_task || nat.check_task ||
       music.extract || pictures.extract || disc_listing.task || !thread_is_done(*disc_scan.thread)  return false;
    for desk.wins  if it.pics && it.pics.load  return false;
    return true;
}

translation_activate :: (name: string, b: Bundle) {
    t := *translations;
    scan_reset();
    if t.active.count { free(app.bundle.raw); free(app.bundle_source); }
    free(t.active);
    free(t.active_hash);
    t.active = copy_string(name);
    t.active_hash = copy_string(translation_digest(b));
    app.bundle = b;
    app.bundle_source = ifx name.count then copy_string(path_combine(t.folder, name)) else "built-in";
    disc_listing.ok = false;
    scan_start(*app.bundle, app.last_folder);
    set_error("", "");
    nat_set_error("", "");
    if app.has_check {
        path := ifx app.check.disc.cue_path.count then app.check.disc.cue_path else app.check.disc.track1_path;
        pick_path(path);   // copies the path
        disc_check_free(*app.check);
        app.has_check = false;
    }
    app.screen = .SELECT;
    app.shown_screen = .SELECT;
    app.transition = 1;
    if nat.has_check { disc_check_free(*nat.check); nat.has_check = false; }
    nat.screen = .SELECT;
    nat.shown_screen = .SELECT;
    nat.transition = 1;
    if nat.disc_path.count {
        nat_pick_path(nat.disc_path);
        nat.check_task.translation_recheck = true;  // keep the property sheet in front
    }
    save_settings();
}

translation_install :: (j: *Translation_Task) -> bool {
    t := *translations;
    name := path_name(t.offer_path);
    dest := path_combine(t.folder, name);
    if !t.replace && os_path_kind(dest) != .NONE { translation_note("This name is already in use."); return false; }
    // Stage on the same filesystem and validate exactly what will be installed.
    stage := path_combine(t.folder, tprint(".%1-%2.tmp", t.offer_hash, cast(u64) (seconds_since_init() * 1_000_000)));
    status: Copy_Status;
    ok, error := os_copy_file(t.offer_path, stage, *status);
    if !ok { translation_note(error); return false; }
    defer os_delete_file(stage);
    b, problem := translation_read(stage);
    if problem.count { translation_note(problem); return false; }
    if translation_digest(b) != t.offer_hash || !os_move_replace(stage, dest) {
        free(b.raw);
        translation_note("File changed or couldn't be installed. Import it again.");
        return false;
    }
    if j.use {
        j.bundle = b;
        j.name = copy_string(name);
        j.activate = true;
    } else free(b.raw);
    return true;
}

draw_translations :: (w: *Desk_Win, body: Rect, page: Rect, salt: u64) {
    TRUST_WARNING :: "Only load patches from people you trust.\nThey can change game code.";
    t := *translations;
    S := ui_scale();
    x := page.x + 14 * S;
    y := page.y + 14 * S;
    width := page.w - 28 * S;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    id := tprint("translations%", w.id);
    if t.job || !app.bundle_ok {
        msg := ifx !app.bundle_ok then "Built-in translation damaged." else ifx t.job.done then "Waiting for the game or current task to finish..." else "Checking translations...";
        draw_text(msg, x, y, soft);
        return;
    }
    if !t.rows.count { translation_start(.REFRESH); return; }
    ready := translation_can_change();
    row := t.rows[t.selected];
    changed := row.name != t.active || row.digest != t.active_hash;
    if t.offer_path.count || t.removing {
        name := ifx t.removing then row.name else path_name(t.offer_path);
        active := equal_nocase(name, t.active);
        heading := ifx t.removing then "Remove translation?" else ifx t.replace then "Replace installed translation?" else "Install translation?";
        draw_icon_glyph(.TEXT, x + 22 * S, y, 40 * S);
        draw_text(heading, x + 52 * S, y, style);
        draw_text(ellipsize_middle(name, width - 56 * S, soft), x + 52 * S, y + 22 * S, soft);
        y += 66 * S;
        draw_etched(x, x + width, y);
        y += 18 * S;
        if t.removing {
            desk_paragraph(x, *y, width, style, "This deletes the installed copy. Your original download and previously patched games stay where they are.");
            if active  desk_paragraph(x, *y, width, style, "Both modes will return to built-in English.");
        } else {
            desk_paragraph(x, *y, width, style, TRUST_WARNING);
            y += 12 * S;
            desk_paragraph(x, *y, width, soft, ifx active then "Replacing the current translation updates both modes." else "Install & Use selects this translation for Play on PC and Patch Game. Install Only keeps your current selection.");
        }
        y = page.y + page.h - 46 * S;
        if button("Cancel", .{x + width - 88 * S, y, 88 * S, 28 * S}, .GEL_SMALL, id)  translation_clear_offer();
        else if t.removing {
            if button("Remove", .{x, y, 112 * S, 28 * S}, .GEL_SMALL, id, enabled = ready || !active)  translation_start(.REMOVE);
        } else {
            if button(ifx t.replace then "Replace & Use" else "Install & Use", .{x, y, 132 * S, 28 * S}, .GEL_SMALL, id, enabled = ready)  translation_start(.INSTALL, use = true);
            else if !active && button(ifx t.replace then "Replace Only" else "Install Only", .{x + 140 * S, y, 126 * S, 28 * S}, .GEL_SMALL, id)  translation_start(.INSTALL);
        }
    } else {
        desk_paragraph(x, *y, width, style, "Choose the English translation for Play on PC and Patch Game.");
        y += 6 * S;
        desk_paragraph(x, *y, width, style, TRUST_WARNING);
        y += 10 * S;
        rh := 26 * S;
        // Leave room below the list for the revision, buttons and status message.
        visible := clamp(cast(s64) ((page.y + page.h - y - 117 * S) / rh), 2, 6);
        box := Rect.{x, y, width, visible * rh + 6 * S};
        draw_field(box, rgb(0xFFFFFF));
        if !ui.blocked && desk.owner == w.id && contains(box, input.mouse_x, input.mouse_y)  w.scroll -= input.wheel * rh;
        draw_v_scrollbar(.{x + width - 18 * S, y + 3 * S, 16 * S, visible * rh}, *w.scroll, *w.grab, t.rows.count * rh, visible * rh, rh, salt);
        first := clamp(cast(s64) (w.scroll / rh + 0.5), 0, max(0, t.rows.count - visible));
        for i: first..min(first + visible, t.rows.count) - 1 {
            r := t.rows[i];
            ry := y + 4 * S + (i - first) * rh;
            label := ellipsize_middle(translation_title(r.name), width - 140 * S, style);
            if desk_radio(x + 10 * S, ry, width - 32 * S, label, t.selected == i, hash_id(r.name, salt)) {
                t.selected = i;
                translation_note("");
            }
            if r.name == t.active && r.digest == t.active_hash  draw_text("In use", x + width - 76 * S, ry + 3 * S, soft);
        }
        y += box.h + 8 * S;
        draw_text(tprint("Revision %    ·    % bytes", row.revision, row.bytes), x, y, soft);
        y += 30 * S;
        if button("Import...", .{x, y, 100 * S, 28 * S}, .GEL_SMALL, id, enabled = t.folder.count && !nat.dialog_task && !app.dialog_task)
            nat.dialog_task = start_dialog_task(.TRANSLATION, "Import a translation (.tkp)", "");
        if button("Remove...", .{x + 108 * S, y, 106 * S, 28 * S}, .GEL_SMALL, id, enabled = row.name.count > 0)  t.removing = true;
        if button("Open Folder", .{x + 222 * S, y, 124 * S, 28 * S}, .GEL_SMALL, id, enabled = t.folder.count > 0)  open_folder(t.folder);
        pressed := desk_sheet_buttons(body, changed && ready, id);
        if pressed == .CANCEL  w.closed = true;
        if pressed == .APPLY || pressed == .OK {
            if changed && ready  translation_start(.APPLY, close_after = pressed == .OK);
            else if !changed && pressed == .OK  w.closed = true;
        }
    }
    if t.job  return;
    note := t.note;
    if !note.count && !ready  note = "Wait for the game or current task to finish before switching.";
    if !note.count && !t.offer_path.count && !t.removing  note = "You can also drop a .tkp file onto the desktop.";
    draw_text(ellipsize_middle(note, width, soft), x, page.y + page.h - (ifx t.offer_path.count || t.removing then 76 else 33) * S, soft);
}
