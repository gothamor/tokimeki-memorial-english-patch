// Control Panel ▸ Add/Remove Programs: installing the launcher on this PC
// (platform/install_windows.jai; on a Mac install_macos.jai, moving the app
// to Applications; on Linux install_linux.jai, into ~/.local/share), or
// removing it. The Start menu offers it too while the
// app runs from a download.

// What the page says, per system.
#if OS == .WINDOWS {
    INSTALL_PANEL_TIP   :: "Installs this app on your PC, with a Start menu shortcut, or removes it.";
    INSTALL_MENU_ITEM   :: "Install on this PC...";
    INSTALL_DONE        :: "% is installed. You'll find it in the Start menu, and in Windows' list of apps.\nStart the installed copy now? You can then delete the one you downloaded.";
    INSTALL_REMOVED_NOW :: "% was removed from this PC. It closes now.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_IS_THIS     :: "Installed on this PC: it's in the Start menu, and Windows lists it in Settings > Apps, where it can be uninstalled too.";
    INSTALL_NOT_YET     :: "Running from where you downloaded it. Install it to keep it on this PC, in the Start menu and in Windows' list of apps, like any other program.";
    INSTALL_SAME        :: "Running from where you downloaded it. The same version is also installed on this PC.";
    INSTALL_OLDER       :: "Running from where you downloaded it. Version % is installed on this PC: install this copy to replace it.";
    INSTALL_NEWER       :: "Running from where you downloaded it. A newer version (%) is installed on this PC: use that one, from the Start menu.";
    INSTALL_OFFER       :: "Version % is installed on this PC, and this copy is version %. Update the installed one?";
    INSTALL_ASK_THIS    :: "Remove % from this PC? This window closes once it's done.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_ASK_OTHER   :: "Remove the installed copy from this PC? This copy, the one you downloaded, stays.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_KEPT        :: "Saves, settings, notes and the PC build live in your AppData folder, not with the program: a downloaded copy and the installed one use the same ones.";
    INSTALL_NO_FOLDER   :: "(no AppData folder)";
} else #if OS == .LINUX {
    INSTALL_PANEL_TIP   :: "Installs this app for you, with an entry in the applications menu, or removes it.";
    INSTALL_MENU_ITEM   :: "Install on this PC...";
    INSTALL_DONE        :: "% is installed. You'll find it in your applications menu.\nStart the installed copy now? You can then delete the one you downloaded.";
    INSTALL_REMOVED_NOW :: "% was removed from this PC. It closes now.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_IS_THIS     :: "Installed for you: it's in your applications menu, and in ~/.local/share/tokimeki-patcher.";
    INSTALL_NOT_YET     :: "Running from where you downloaded it. Install it to keep it on this PC, in your applications menu, like any other program. No password needed: it's installed for you only.";
    INSTALL_SAME        :: "Running from where you downloaded it. The same version is also installed on this PC.";
    INSTALL_OLDER       :: "Running from where you downloaded it. Version % is installed on this PC: install this copy to replace it.";
    INSTALL_NEWER       :: "Running from where you downloaded it. A newer version (%) is installed on this PC: use that one, from your applications menu.";
    INSTALL_OFFER       :: "Version % is installed on this PC, and this copy is version %. Update the installed one?";
    INSTALL_ASK_THIS    :: "Remove % from this PC? This window closes once it's done.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_ASK_OTHER   :: "Remove the installed copy from this PC? This copy, the one you downloaded, stays.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_KEPT        :: "Saves, settings, notes and the PC build live in your ~/.local/share folder, not with the program: a downloaded copy and the installed one use the same ones.";
    INSTALL_NO_FOLDER   :: "(no ~/.local/share folder)";
} else {
    INSTALL_PANEL_TIP   :: "Moves this app into your Applications folder, or to the Trash.";
    INSTALL_MENU_ITEM   :: "Move to Applications...";
    INSTALL_DONE        :: "% is in your Applications folder now: Launchpad and Spotlight find it.\nStart that copy now? You can then delete the one you downloaded.";
    INSTALL_REMOVED_NOW :: "% was moved to the Trash. It closes now.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_IS_THIS     :: "Installed: this copy is the one in Applications, where Launchpad and Spotlight find it.";
    INSTALL_NOT_YET     :: "Running from where you downloaded it. Move it to Applications to keep it there, where Launchpad and Spotlight find it, like any other app.";
    INSTALL_SAME        :: "Running from where you downloaded it. The same version is also in Applications.";
    INSTALL_OLDER       :: "Running from where you downloaded it. Version % is in Applications: install this copy to replace it.";
    INSTALL_NEWER       :: "Running from where you downloaded it. A newer version (%) is in Applications: use that one.";
    INSTALL_OFFER       :: "Version % is in your Applications folder, and this copy is version %. Update the one in Applications?";
    INSTALL_ASK_THIS    :: "Move % to the Trash? This window closes once it's done.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_ASK_OTHER   :: "Move the copy in Applications to the Trash? This copy, the one you downloaded, stays.\nYour saves, settings, notes and the PC build are kept.";
    INSTALL_KEPT        :: "Saves, settings, notes and the PC build live in your Application Support folder, not with the app: a downloaded copy and the installed one use the same ones.";
    INSTALL_NO_FOLDER   :: "(no Applications folder)";
}

install_panel: struct {
    info:     Install_Info;   // strings owned here (install_refresh)
    desktop:  bool;           // the checkbox
    job:      *Install_Job;
    start_installed_on_exit: bool;   // "Start It Now": the installed copy starts once this one has quit
}

// Reads what's installed again (after opening the panel or a job).
install_refresh :: () {
    ip := *install_panel;
    free(ip.info.version);
    free(ip.info.folder);
    free(ip.info.this_exe);
    ip.info = install_check();
    ip.info.version = copy_string(ip.info.version);
    ip.info.folder = copy_string(ip.info.folder);
    ip.info.this_exe = copy_string(ip.info.this_exe);
    ip.desktop = ifx ip.info.installed then ip.info.desktop_link else true;
}

// The Start menu's line while this copy isn't the installed one ("" when
// there's nothing to do: the same build is installed).
install_menu_label :: () -> string {
    ip := *install_panel;
    if !ip.info.checked  install_refresh();
    if ip.info.running_installed  return "";
    if !ip.info.installed  return INSTALL_MENU_ITEM;
    if !ip.info.same_build && !install_is_newer(ip.info)  return "Update the installed copy...";
    return "";
}

// The installed copy is a newer version than this one (its version known).
install_is_newer :: (info: Install_Info) -> bool {
    return info.version.count > 0 && update_version_newer(info.version, APP_VERSION);
}

install_busy :: () -> bool { return install_panel.job != null; }

// Every frame: a finished job's result.
install_poll :: () {
    ip := *install_panel;
    job := ip.job;
    if !job || !job.done  return;
    ip.job = null;
    uninstall, ok, quit_now := job.uninstall, job.ok, job.quit_now;
    error := copy_string(job.error,, temp);
    install_job_free(job);
    install_refresh();
    if install_offer.state == .WORKING { install_offer_finished(ok, error); return; }
    if !ok {
        desk_message(.ERROR, "Add/Remove Programs", error);
        return;
    }
    if uninstall {
        if quit_now  desk_message(.UNINSTALLED, "Add/Remove Programs", tprint(INSTALL_REMOVED_NOW, INSTALL_NAME));
        else         desk_message(.INFO, "Add/Remove Programs", tprint("The installed copy was removed. This one stays where it is.\nYour saves, settings, notes and the PC build are kept."));
        return;
    }
    if ip.info.running_installed {
        desk_message(.INFO, "Add/Remove Programs", "The shortcuts were made again.");
        return;
    }
    desk_message(.INSTALLED, "Add/Remove Programs", tprint(INSTALL_DONE, INSTALL_NAME));
}

draw_install_page :: (w: *Desk_Win, page: Rect, salt: u64) {
    S := ui_scale();
    ip := *install_panel;
    if !ip.info.checked  install_refresh();
    info := *ip.info;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    x := page.x + 16 * S;
    y := page.y + 16 * S;
    inner_w := page.w - 32 * S;
    right := page.x + page.w - 14 * S;
    para :: (text: string, s: Text_Style) #expand {
        for wrap_text(text, `inner_w, s) { draw_text(it, `x, `y, s); `y += text_line_height(s); }
    }

    draw_icon_glyph(.INSTALL, x + 18 * S, y, 36 * S);
    draw_text(INSTALL_NAME, x + 48 * S, y + 2 * S, Text_Style.{font = .HEAVY, size = 13.5 * S, color = Desk.ink});
    draw_text(tprint("Version %", APP_VERSION), x + 48 * S, y + 22 * S, soft);
    y += 52 * S;
    draw_etched(page.x + 12 * S, page.x + page.w - 12 * S, y);
    y += 12 * S;

    desk_heading("THIS COPY", x, y, right);
    y += 24 * S;
    status: string;
    if info.running_installed      status = INSTALL_IS_THIS;
    else if !info.installed        status = INSTALL_NOT_YET;
    else if info.same_build        status = INSTALL_SAME;
    else if install_is_newer(info) status = tprint(INSTALL_NEWER, info.version);
    else                           status = tprint(INSTALL_OLDER, ifx info.version.count then info.version else "(unknown)");
    para(status, style);
    y += 14 * S;

    desk_heading("INSTALLED IN", x, y, right);
    y += 24 * S;
    box := Rect.{x, y, inner_w - 84 * S, 26 * S};
    draw_bevel(box, sunken = true, face = rgb(0xF4F7FA));
    shown := ifx info.folder.count then info.folder else INSTALL_NO_FOLDER;
    draw_text(ellipsize_middle(shown, box.w - 12 * S, soft), box.x + 6 * S, box.y + (box.h - text_line_height(soft)) / 2, soft);
    if button("Open", .{box.x + box.w + 8 * S, y - 1 * S, 76 * S, 28 * S}, .GEL_SMALL, tprint("ipopen%", w.id), enabled = info.installed)  open_folder(info.folder);
    y += 36 * S;
    #if OS != .MACOS {   // (a Mac has no shortcuts: Launchpad and Spotlight find the app)
        desk_checkbox(x, y, inner_w, "Put a shortcut on the desktop", *ip.desktop, salt, enabled = !install_busy());
        y += 30 * S;
        can_install := true;
        shortcuts := "Make Shortcuts";
    } else {
        can_install := !info.running_installed;   // already the one in Applications
        shortcuts := "Installed";
    }

    busy := install_busy();
    label := ifx !info.installed then "Install" else ifx info.running_installed then shortcuts else ifx info.same_build then "Reinstall" else "Update";
    if info.installed && !info.running_installed && install_is_newer(info) { label = "Newer Installed"; can_install = false; }
    if busy  label = ifx ip.job.uninstall then "Removing..." else "Installing...";
    if button(label, .{x, y, 130 * S, 28 * S}, .GEL_SMALL, tprint("ipinstall%", w.id), enabled = !busy && info.folder.count > 0 && can_install)
        ip.job = install_start(uninstall = false, desktop = ip.desktop);
    if button("Uninstall...", .{x + 138 * S, y, 120 * S, 28 * S}, .GEL_SMALL, tprint("ipremove%", w.id), enabled = !busy && info.installed) {
        text := ifx info.running_installed then tprint(INSTALL_ASK_THIS, INSTALL_NAME) else INSTALL_ASK_OTHER;
        desk_message(.UNINSTALL, "Confirm Uninstall", text);
    }
    y += 44 * S;
    para(INSTALL_KEPT, soft);
}

// The message boxes' answers (message.jai).
install_answer :: (kind: Msg_Kind, answer: Answer) {
    if kind == {
      case .UNINSTALL;
        if answer == .YES && !install_busy()  install_panel.job = install_start(uninstall = true, desktop = false);
      case .UNINSTALLED;
        input.close_requested = true;   // the folder is deleted once this has quit
      case .INSTALLED;
        if answer == .YES {
            install_panel.start_installed_on_exit = true;
            input.close_requested = true;
        }
    }
}

// --- Offering to update the installed copy ---
//
// A newer download started while an older version is installed: once the
// window is up, a card over whatever screen is showing asks whether to
// update the installed copy (the same as Add/Remove Programs' Update).
// "Not now" isn't asked again for this version (settings.ini's
// install_offer_declined=). Never offered over a newer or unknown version.

Install_Offer_State :: enum u8 { NONE; CHECKING; ASK; WORKING; DONE; FAILED; }

install_offer: struct {
    state:     Install_Offer_State;
    task:      *Install_Offer_Task;
    installed: string;   // heap: the installed copy's version
    desktop:   bool;     // it has a desktop shortcut (kept)
    error:     string;   // heap
    declined:  string;   // heap: settings.ini install_offer_declined
    shown_at:  float;
    fake:      bool;     // --install-offer (screenshots): never acts
    keys:      [16] Key; // this frame's keys, taken from everything behind the card
    key_count: s64;
}

Install_Offer_Task :: struct {
    #as using task: Task;
    installed, running_installed, desktop: bool;
    version: string;   // heap
}

// At startup (gui.jai, the interactive app only): what's installed, read
// on a worker (Windows compares the two programs' bytes).
install_offer_start :: () {
    t := New(Install_Offer_Task);
    work :: (task: *Task) {
        t := cast(*Install_Offer_Task) task;
        #if OS == .MACOS  pool := objc_autoreleasePoolPush();
        info := install_check();
        t.installed = info.installed;
        t.running_installed = info.running_installed;
        t.desktop = info.desktop_link;
        t.version = copy_string(info.version);
        #if OS == .MACOS  objc_autoreleasePoolPop(pool);
        reset_temporary_storage();
    }
    task_start(t, work);
    install_offer.task = t;
    install_offer.state = .CHECKING;
}

install_offer_poll :: () {
    o := *install_offer;
    if o.state != .CHECKING || !o.task || !task_finished(o.task)  return;
    t := o.task;
    o.task = null;
    defer { free(t.version); free(t); }
    o.state = .NONE;
    if !t.installed || t.running_installed || !t.version.count  return;
    if !update_version_newer(APP_VERSION, t.version) || o.declined == APP_VERSION  return;
    free(o.installed);
    o.installed = copy_string(t.version);
    o.desktop = t.desktop;
    o.state = .ASK;
    o.shown_at = ui.time;
}

// While the card shows, it alone gets the keys (app_frame, before anything reads them).
install_offer_take_keys :: () {
    o := *install_offer;
    o.key_count = 0;
    if !install_offer_showing()  return;
    o.keys = input.keys;
    o.key_count = input.key_count;
    input.key_count = 0;
}

install_offer_showing :: () -> bool {
    s := install_offer.state;
    return s == .ASK || s == .WORKING || s == .DONE || s == .FAILED;
}

install_offer_finished :: (ok: bool, error: string) {
    o := *install_offer;
    free(o.error);
    o.error = copy_string(error);
    o.state = ifx ok then Install_Offer_State.DONE else .FAILED;
}

// settings.ini
install_offer_settings_lines :: () -> string {
    if !install_offer.declined.count  return "";
    return tprint("install_offer_declined=%\n", install_offer.declined);
}

install_offer_settings_parse_line :: (l: string) -> bool {
    KEY :: "install_offer_declined=";
    if !begins_with(l, KEY)  return false;
    free(install_offer.declined);
    install_offer.declined = copy_string(slice(l, KEY.count, l.count - KEY.count));
    return true;
}

// --screenshot --install-offer ask|working|done|failed
install_offer_fake :: (state: string) {
    o := *install_offer;
    o.fake = true;
    o.installed = copy_string("0.9");
    o.shown_at = -10;
    if state == {
      case "ask";     o.state = .ASK;
      case "working"; o.state = .WORKING;
      case "done";    o.state = .DONE;
      case "failed";  o.state = .FAILED; o.error = copy_string("Couldn't replace the installed copy: Access is denied.");
    }
}

// Over everything (app.jai, last): the card, the screen behind dimmed.
draw_install_offer :: () {
    o := *install_offer;
    if !install_offer_showing()  return;
    S := ui_scale();
    W := cast(float) window_w;
    H := cast(float) window_h;
    a := clamp((ui.time - o.shown_at) / 0.25, 0, 1);
    old_alpha := global_alpha;
    defer global_alpha = old_alpha;
    global_alpha = a;
    draw_rect(.{0, 0, W, H}, rgb(0x2A1206, 0.45));

    title, text: string;
    if o.state == {
      case .ASK;
        title = "Update the installed copy?";
        text = tprint("%1\nYour saves, settings, notes and the PC build stay as they are.", tprint(INSTALL_OFFER, o.installed, APP_VERSION));
      case .WORKING;
        title = "Updating the installed copy...";
        text = tprint("Putting version % in place of version %.", APP_VERSION, o.installed);
      case .DONE;
        title = "All updated ♥";
        text = tprint("The installed copy is version % now. Start it now? You can then delete this one, the one you downloaded.", APP_VERSION);
      case .FAILED;
        title = "Couldn't update the installed copy";
        text = tprint("%\nYou can try again from Add/Remove Programs, in the Control Panel on the PC side.", o.error);
    }
    title_style := Text_Style.{font = .HEAVY, size = 21 * S, color = Theme.cream};
    body_style := Text_Style.{font = .BOLD, size = 15 * S, color = Theme.cream_soft};
    w := min(W - 60 * S, 570 * S);
    inner_w := w - 2 * (CARD_FRAME + 26) * S;
    lines: [..] string;
    lines.allocator = temp;
    for para: split(text, "\n",, temp)  for wrap_text(para, inner_w, body_style)  array_add(*lines, it);
    has_buttons := o.state != .WORKING;
    h := (2 * CARD_FRAME + 26 + 20) * S + text_line_height(title_style) + 12 * S + lines.count * text_line_height(body_style) + (ifx has_buttons then 72 else 28) * S;
    card := Rect.{(W - w) / 2, (H - h) / 2 - 10 * S * (1 - a), w, h};
    draw_card(card);
    x := card.x + (CARD_FRAME + 26) * S;
    y := card.y + (CARD_FRAME + 22) * S;
    draw_text(title, x, y, title_style);
    y += text_line_height(title_style) + 12 * S;
    for lines { draw_text(it, x, y, body_style); y += text_line_height(body_style); }
    y += 22 * S;
    if !has_buttons  return;

    // Two buttons, the default one first (Enter); Esc is the other.
    first, second: string;
    if o.state == {
      case .ASK;    first, second = "Update it ♥", "Not now";
      case .DONE;   first, second = "Start it now", "Later";
      case .FAILED; first = "OK";
    }
    bw := 190 * S;
    bh := 46 * S;
    bx := card.x + card.w - (CARD_FRAME + 26) * S - bw;
    pick_first := button(first, .{bx, y, bw, bh}, .PRIMARY, "install-offer");
    pick_second := second.count && button(second, .{bx - bw - 14 * S, y, bw, bh}, .SECONDARY, "install-offer");
    for k: 0..o.key_count - 1 {
        if o.keys[k] == .ENTER   pick_first = true;
        if o.keys[k] == .ESCAPE  pick_second = true;
    }
    if o.fake  return;
    if pick_first {
        if o.state == {
          case .ASK;
            if !install_busy() {
                o.state = .WORKING;
                install_panel.job = install_start(uninstall = false, desktop = o.desktop);
            }
          case .DONE;
            o.state = .NONE;
            install_panel.start_installed_on_exit = true;
            input.close_requested = true;
          case .FAILED;
            o.state = .NONE;
        }
    } else if pick_second {
        if o.state == .ASK {
            free(o.declined);
            o.declined = copy_string(APP_VERSION);
            save_settings();
        }
        if o.state == .ASK || o.state == .DONE || o.state == .FAILED  o.state = .NONE;
    }
}
