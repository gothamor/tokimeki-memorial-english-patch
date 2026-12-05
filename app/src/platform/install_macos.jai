// Installing the launcher on this Mac: install_windows.jai's procedures.
// Installing is moving the app into Applications, as Mac apps are: this
// copy's .app is copied to /Applications (or ~/Applications when the first
// isn't writable) under a temporary name, an older installed copy goes to
// the Trash, and the new one takes its name. Uninstalling moves the
// installed copy to the Trash. There's no registry and no shortcuts: the
// Finder, Launchpad and Spotlight find an app in Applications by
// themselves. Saves, settings, notes and the build stay in Application
// Support (app_folder), shared by every copy.
//
// Tests: TOKI_INSTALL_TEST=<folder> stands in for both Applications
// folders, and what would go to the Trash is deleted instead, so a test
// touches neither Applications nor the user's Trash.

INSTALL_NAME     :: "Tokimeki Memorial English Patch";

Install_Info :: struct {
    checked:           bool;
    installed:         bool;
    running_installed: bool;
    same_build:        bool;
    version:           string;
    desktop_link:      bool;    // (Windows only: always false here)
    folder:            string;
    this_exe:          string;
}

install_check :: () -> Install_Info {
    info: Install_Info;
    info.checked = true;
    info.this_exe = os_executable_path();
    installed := installed_bundle();
    info.folder = ifx installed.count then path_parent(installed) else install_folder();
    if !installed.count  return info;
    info.installed = true;
    info.version = bundle_version(installed);
    this := this_bundle();
    info.running_installed = this.count > 0 && same_file(this, installed);
    if info.running_installed  info.same_build = true;
    else info.same_build = files_identical(info.this_exe, path_combine(installed, BUNDLE_EXE));
    return info;
}

install_cleanup :: () {}

// Copies this .app into Applications (replacing an older copy, which goes
// to the Trash). `desktop_shortcut` is Windows' (no shortcuts on a Mac).
install_launcher :: (desktop_shortcut: bool) -> ok: bool, error: string {
    this := this_bundle();
    if !this.count  return false, "This copy isn't an app bundle (it's the bare program from a build), so it can't be installed.";
    installed := installed_bundle();
    if installed.count && same_file(this, installed)  return true, "";   // already this one
    folder := ifx installed.count then path_parent(installed) else install_folder();
    if !os_make_directory(folder)  return false, tprint("Couldn't create %: %", folder, os_error_string());
    dest := path_combine(folder, tprint("%.app", INSTALL_NAME));
    staging := path_combine(folder, tprint(".%.app.new", INSTALL_NAME));
    fm := objc_msg(objc_class("NSFileManager"), "defaultManager", *void);
    error: *void;
    objc_msg(fm, "removeItemAtPath:error:", s8, ns_string(staging), cast(*void) null);   // a copy left by an earlier try
    if !objc_msg(fm, "copyItemAtPath:toPath:error:", s8, ns_string(this), ns_string(staging), *error)
        return false, tprint("Couldn't copy the app to %: %", folder, ns_error_string(error));
    if installed.count && !trash(installed, *error) {
        objc_msg(fm, "removeItemAtPath:error:", s8, ns_string(staging), cast(*void) null);
        return false, tprint("Couldn't move the installed copy to the Trash: %", ns_error_string(error));
    }
    if !objc_msg(fm, "moveItemAtPath:toPath:error:", s8, ns_string(staging), ns_string(dest), *error)
        return false, tprint("Couldn't put the app in %: %", folder, ns_error_string(error));
    return true, "";
}

// Moves the installed copy to the Trash. quit_now: it was this copy.
uninstall_launcher :: () -> ok: bool, error: string, quit_now: bool {
    installed := installed_bundle();
    if !installed.count  return false, "It isn't installed.", false;
    this := this_bundle();
    running := this.count > 0 && same_file(this, installed);
    error: *void;
    if !trash(installed, *error)  return false, tprint("Couldn't move it to the Trash: %", ns_error_string(error)), false;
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

// Starts the installed copy (as this one quits): `open -n`, so a new
// instance starts even though this one, with the same bundle ID, still
// runs.
install_open_installed :: () -> bool {
    installed := installed_bundle();
    if !installed.count  return false;
    _, error := start_detached(.["/usr/bin/open", "-n", installed], "");
    return !error.count;
}

// This copy's .app ("" outside a bundle): the updater replaces it.
install_this_bundle :: () -> string { return this_bundle(); }

#scope_file

BUNDLE_EXE :: "Contents/MacOS/TokimekiPatcher";

test_root :: () -> string {
    v := getenv("TOKI_INSTALL_TEST");
    return ifx v then to_string(v) else "";
}

// This copy's .app ("" when it runs as a bare program, outside a bundle).
this_bundle :: () -> string {
    exe := os_executable_path();
    marker := ".app/Contents/MacOS/";
    i := find_index_from_right(exe, marker);
    if i < 0  return "";
    return slice(exe, 0, i + 4);
}

// Where a new install goes: /Applications, or ~/Applications when this user
// can't write there (a standard account).
install_folder :: () -> string {
    test := test_root();
    if test.count  return test;
    if access(temp_c_string("/Applications"), W_OK) == 0  return "/Applications";
    home := getenv("HOME");
    if !home  return "/Applications";
    return path_combine(to_string(home), "Applications");
}

// The installed copy, in either Applications folder ("" if none).
installed_bundle :: () -> string {
    home := getenv("HOME");
    folders: [2] string;
    folders[0] = "/Applications";
    folders[1] = ifx home then path_combine(to_string(home), "Applications") else "";
    test := test_root();
    if test.count { folders[0] = test; folders[1] = ""; }
    for folders {
        if !it.count  continue;
        path := path_combine(it, tprint("%.app", INSTALL_NAME));
        if os_path_kind(path_combine(path, BUNDLE_EXE)) == .FILE  return path;
    }
    return "";
}

bundle_version :: (path: string) -> string {
    bundle := objc_msg(objc_class("NSBundle"), "bundleWithPath:", *void, ns_string(path));
    if !bundle  return "";
    v := objc_msg(bundle, "objectForInfoDictionaryKey:", *void, ns_string("CFBundleShortVersionString"));
    return ifx v then from_ns_string(v,, temp) else "";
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

trash :: (path: string, error: **void) -> bool {
    fm := objc_msg(objc_class("NSFileManager"), "defaultManager", *void);
    if test_root().count  return objc_msg(fm, "removeItemAtPath:error:", s8, ns_string(path), error) != 0;
    url := objc_msg(objc_class("NSURL"), "fileURLWithPath:", *void, ns_string(path));
    return objc_msg(fm, "trashItemAtURL:resultingItemURL:error:", s8, url, cast(*void) null, error) != 0;
}

ns_error_string :: (error: *void) -> string {
    if !error  return "(no details)";
    return from_ns_string(objc_msg(error, "localizedDescription", *void),, temp);
}
