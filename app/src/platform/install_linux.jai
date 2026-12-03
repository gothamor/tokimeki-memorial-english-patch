// Installing the launcher on this PC (Linux): install_windows.jai's
// procedures, the freedesktop way. Installing copies this program (and
// tokipatch-cli when it's beside it) to ~/.local/share/tokimeki-patcher/,
// writes a menu entry (~/.local/share/applications/tokimeki-patcher.desktop)
// and the icon into the hicolor theme, and, if asked, the same entry on the
// desktop. Everything is in the user's home: no root, no package manager.
// Uninstalling removes all of it. Saves, settings, notes and the build stay
// in $XDG_DATA_HOME/TokimekiPatcher (app_folder), shared by every copy.
//
// Tests: TOKI_INSTALL_TEST=<folder> stands in for $XDG_DATA_HOME
// (<folder>/share) and the desktop (<folder>/Desktop).

INSTALL_NAME :: "Tokimeki Memorial English Patch";

Install_Info :: struct {
    checked:           bool;
    installed:         bool;
    running_installed: bool;
    same_build:        bool;
    version:           string;
    desktop_link:      bool;
    folder:            string;
    this_exe:          string;
}

install_check :: () -> Install_Info {
    info: Install_Info;
    info.checked = true;
    info.this_exe = os_executable_path();
    info.folder = install_folder();
    exe := installed_exe();
    if os_path_kind(exe) != .FILE  return info;
    info.installed = true;
    version, ok := read_entire_file(path_combine(info.folder, "version"), log_errors = false,, temp);
    info.version = ifx ok then trim(version) else "";
    info.running_installed = same_file(info.this_exe, exe);
    info.same_build = info.running_installed || files_identical(info.this_exe, exe);
    info.desktop_link = os_path_kind(desktop_entry_on_desktop()) == .FILE;
    return info;
}

install_cleanup :: () {}

install_launcher :: (desktop_shortcut: bool) -> ok: bool, error: string {
    folder := install_folder();
    if !os_make_directory(folder)  return false, tprint("Couldn't create %: %", folder, os_error_string());
    this := os_executable_path();
    exe := installed_exe();
    if !same_file(this, exe) {
        // Next to the running copy, then renamed over it: a running program
        // can be replaced that way (not written over).
        if !copy_executable(this, exe)  return false, tprint("Couldn't copy the app to %: %", folder, os_error_string());
        cli := path_combine(path_strip_filename(this), "tokipatch-cli");
        if os_path_kind(cli) == .FILE  copy_executable(cli, path_combine(folder, "tokipatch-cli"));
    }
    write_entire_file(path_combine(folder, "version"), APP_VERSION);

    // The icon in every size the hicolor theme takes.
    share := data_home();
    for size, i: ICON_SIZES {
        dir := tprint("%/icons/hicolor/%x%/apps", share, size, size);
        os_make_directory(dir);
        write_entire_file(tprint("%/tokimeki-patcher.png", dir), ICON_PNGS[i]);
    }
    applications := path_combine(share, "applications");
    os_make_directory(applications);
    entry := desktop_entry(exe);
    if !write_entire_file(path_combine(applications, "tokimeki-patcher.desktop"), entry)
        return false, tprint("Couldn't write the menu entry in %: %", applications, os_error_string());
    if desktop_shortcut {
        link := desktop_entry_on_desktop();
        os_make_directory(path_strip_filename(link));
        if write_entire_file(link, entry) {
            chmod(temp_c_string(link), 0x1ED /* 0755: desktops start only executable entries */);
            if program_available("gio")  run_tool(.["gio", "set", link, "metadata::trusted", "true"]);   // GNOME's "allow launching"
        }
    }
    refresh_menus(share);
    return true, "";
}

// Removes the installed copy, its menu entry, icons and desktop entry.
// quit_now: it was this copy.
uninstall_launcher :: () -> ok: bool, error: string, quit_now: bool {
    exe := installed_exe();
    if os_path_kind(exe) != .FILE  return false, "It isn't installed.", false;
    running := same_file(os_executable_path(), exe);
    folder := install_folder();
    for string.["TokimekiPatcher", "tokipatch-cli", "version"]  file_delete(path_combine(folder, it));
    rmdir(temp_c_string(folder));
    share := data_home();
    file_delete(path_combine(share, "applications/tokimeki-patcher.desktop"));
    for ICON_SIZES  file_delete(tprint("%/icons/hicolor/%x%/apps/tokimeki-patcher.png", share, it, it));
    file_delete(desktop_entry_on_desktop());
    refresh_menus(share);
    if os_path_kind(exe) == .FILE  return false, tprint("Couldn't remove %: %", exe, os_error_string()), false;
    return true, "", running;
}

Install_Job :: struct {
    uninstall: bool;
    desktop:   bool;
    done:      bool;
    ok:        bool;
    quit_now:  bool;
    error:     string;
}

install_start :: (uninstall: bool, desktop: bool) -> *Install_Job {
    job := New(Install_Job);
    job.uninstall = uninstall;
    job.desktop = desktop;
    error: string;
    if uninstall  job.ok, error, job.quit_now = uninstall_launcher();
    else          job.ok, error = install_launcher(desktop);
    job.error = copy_string(error);
    job.done = true;
    return job;
}

install_job_free :: (job: *Install_Job) {
    free(job.error);
    free(job);
}

// Starts the installed copy (as this one quits).
install_open_installed :: () -> bool {
    exe := installed_exe();
    if os_path_kind(exe) != .FILE  return false;
    _, error := start_detached(.[exe], "/dev/null");
    return !error.count;
}

#scope_file

ICON_SIZES :: s32.[16, 24, 32, 48, 64, 128, 256, 512];   // app/bake.jai's LINUX_ICON_SIZES
ICON_PNGS :: #run,host -> [8] string {
    #import "Basic"; #import "File";
    result: [8] string;
    for size, i: s32.[16, 24, 32, 48, 64, 128, 256, 512] {
        data, ok := read_entire_file(tprint("%/../../.build/gen/icon-%.png", #filepath, size));
        assert(ok, "Missing the icon PNGs (built by app/build.jai)");
        result[i] = data;
    }
    return result;
};

test_root :: () -> string {
    v := getenv("TOKI_INSTALL_TEST");
    return ifx v && v[0] then to_string(v) else "";
}

data_home :: () -> string {
    test := test_root();
    if test.count  return tprint("%/share", test);
    return known_folder(.APPDATA);
}

install_folder :: () -> string { return path_combine(data_home(), "tokimeki-patcher"); }
installed_exe  :: () -> string { return path_combine(install_folder(), "TokimekiPatcher"); }

desktop_entry_on_desktop :: () -> string {
    test := test_root();
    desktop := ifx test.count then tprint("%/Desktop", test) else known_folder(.DESKTOP);
    return path_combine(desktop, "tokimeki-patcher.desktop");
}

desktop_entry :: (exe: string) -> string {
    text := replace(DESKTOP_ENTRY, "@NAME@", INSTALL_NAME,, temp);
    text = replace(text, "@EXE@", exe,, temp);
    return replace(text, "@VERSION@", APP_VERSION,, temp);
}

DESKTOP_ENTRY :: #string DESKTOP
[Desktop Entry]
Type=Application
Version=1.5
Name=@NAME@
Comment=English patch and native PC version of Tokimeki Memorial
Exec="@EXE@" %F
TryExec=@EXE@
Icon=tokimeki-patcher
Terminal=false
Categories=Game;
StartupNotify=true
StartupWMClass=TokimekiPatcher
X-AppVersion=@VERSION@
DESKTOP

// Asks the desktop to read the menu entries again (most watch the folder
// anyway); each tool only if it's installed.
refresh_menus :: (share: string) {
    if test_root().count  return;
    if program_available("update-desktop-database")  run_tool(.["update-desktop-database", path_combine(share, "applications")]);
    if program_available("gtk-update-icon-cache")    run_tool(.["gtk-update-icon-cache", "-f", "-t", path_combine(share, "icons/hicolor")]);
}

copy_executable :: (from: string, to: string) -> bool {
    staging := tprint("%.new", to);
    data, ok := read_entire_file(from,, temp);
    if !ok  return false;
    if !write_entire_file(staging, data)  return false;
    chmod(temp_c_string(staging), 0x1ED);
    if rename(temp_c_string(staging), temp_c_string(to)) != 0 { file_delete(staging); return false; }
    return true;
}

same_file :: (a: string, b: string) -> bool {
    sa, sb: stat_t;
    if stat(temp_c_string(a), *sa) != 0 || stat(temp_c_string(b), *sb) != 0  return false;
    return sa.st_dev == sb.st_dev && sa.st_ino == sb.st_ino;
}

files_identical :: (a: string, b: string) -> bool {
    x, ok_a := read_entire_file(a,, temp);
    if !ok_a  return false;
    y, ok_b := read_entire_file(b,, temp);
    return ok_b && x == y;
}
