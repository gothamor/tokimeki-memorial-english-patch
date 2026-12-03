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
    if !ip.info.same_build  return "Update the installed copy...";
    return "";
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
