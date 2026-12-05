// The launcher's updater: checks GitHub for a newer release, downloads this
// system's package, checks it, puts it in place of the running copy, and
// starts the new version when the player asks (docs/native-app.md
// "Updates", docs/releasing.md "Updates").
//
//   1. The manifest: UPDATE_MANIFEST_URL is GitHub's address for the newest
//      *published* release's update.ini (drafts and pre-releases are never
//      "latest"), written by the release workflow
//      (tools/release/make_update_ini.py). It names the version, the tag
//      and, per system, the package's file name, size and SHA-256.
//   2. The package comes from the same release (UPDATE_DOWNLOAD_BASE + the
//      tag and file name); its size and SHA-256 must match. Both addresses
//      are fixed: updates come only from the project's GitHub releases,
//      over https.
//   3. It replaces this copy at once (update_apply: Windows renames the
//      running exe aside, macOS swaps the .app, Linux the AppImage), so the
//      next start is the new version even without "Restart".
//
// Nothing is sent but the requests themselves (no IDs, no system details).
// Automatic checks are on by default, at most once a day, and turned off
// in Control Panel ▸ Updates (settings.ini's update_check=0).
//
// Tests: TOKI_UPDATE_URL=http://127.0.0.1:PORT/update.ini (or localhost)
// reads the manifest from there instead, and the packages from beside it.
// Only this computer itself: any other address is ignored.
// `TokimekiPatcher --update [--check-only]` runs it without the window.

UPDATE_MANIFEST_URL  :: "https://github.com/gothamor/tokimeki-memorial-english-patch/releases/latest/download/update.ini";
UPDATE_DOWNLOAD_BASE :: "https://github.com/gothamor/tokimeki-memorial-english-patch/releases/download/";
UPDATE_RELEASES_URL  :: "https://github.com/gothamor/tokimeki-memorial-english-patch/releases";
UPDATE_CHECK_EVERY   :: 20 * 3600;   // seconds: once a day, give or take when the app is opened
UPDATE_RETRY_AFTER   :: 2 * 3600;    // a failed automatic check (offline): try again this much later
UPDATE_MANIFEST_MAX  :: 64 * 1024;

#if OS == .WINDOWS     UPDATE_PLATFORM :: "windows-x64";
else #if OS == .LINUX  UPDATE_PLATFORM :: "linux-x86_64";
else #if CPU == .ARM64 UPDATE_PLATFORM :: "macos-arm64";
else                   UPDATE_PLATFORM :: "macos-x86_64";

// Off Windows the download is curl's, which shows no progress here.
UPDATE_SHOWS_PROGRESS :: OS == .WINDOWS;

update_manifest_url :: () -> string {
    test := update_test_url();
    return ifx test.count then test else UPDATE_MANIFEST_URL;
}

// TOKI_UPDATE_URL, only when it's this computer (tests); "" otherwise.
update_test_url :: () -> string {
    test := update_env("TOKI_UPDATE_URL");
    if begins_with(test, "http://127.0.0.1:") || begins_with(test, "http://localhost:")  return test;
    return "";
}

update_package_url :: (m: Update_Manifest) -> string {
    test := update_test_url();
    if test.count {
        slash := find_index_from_right(test, #char "/");
        return tprint("%/%", slice(test, 0, slash), m.file);
    }
    return tprint("%1%2/%3", UPDATE_DOWNLOAD_BASE, m.tag, m.file);
}

update_release_page :: (tag: string) -> string {
    if !tag.count  return UPDATE_RELEASES_URL;
    return tprint("%/tag/%", UPDATE_RELEASES_URL, tag);
}

update_env :: (name: string) -> string {
    #if OS == .WINDOWS {
        value := _wgetenv(cast(*s16) utf8_to_wide(name,, temp));
        if !value  return "";
        return wide_to_utf8(cast(*u16) value,, temp);
    } else {
        value := getenv(temp_c_string(name));
        return ifx value then copy_temporary_string(to_string(value)) else "";
    }
}

// Where downloads wait (a package on macOS, the manifest off Windows).
update_work_folder :: () -> string {
    base := app_folder(.LOCAL);
    if !base.count  return "";
    folder := path_combine(path_combine(base, "TokimekiPatcher"), "Update");
    os_make_directory(path_parent(folder));
    os_make_directory(folder);
    return folder;
}

update_now_seconds :: () -> s64 {
    s := to_seconds(current_time_consensus());
    return s;
}

// --- The state the UI shows ---

Update_State :: enum u8 {
    IDLE;          // not checked this session (or an automatic check failed quietly)
    CHECKING;
    CURRENT;       // this is the newest version
    AVAILABLE;     // latest is newer
    DOWNLOADING;
    READY;         // the new version is in place: restart to use it
    FAILED;        // the last thing asked for failed (error)
}

updater: struct {
    enabled:    bool;          // the interactive app (not --screenshot or --play)
    state:      Update_State;
    auto_check: bool = true;   // settings.ini update_check
    last_check: s64;           // settings.ini update_last: when a check last worked (seconds)
    retry_at:   s64;           // after a failed automatic check
    manual:     bool;          // the running check was asked for
    latest:     Update_Manifest;   // heap
    problem:    string;        // heap: why this copy can't update itself ("" if it can)
    error:      string;        // heap: what went wrong (FAILED)
    task:       *Update_Task;
    relaunch:   string;        // heap: what to start after quitting (READY)
    restart_on_exit: bool;
    announce:   bool;          // the desktop's balloon is still owed
    updated:    bool;          // this run started after an update (--updated)
    cleanup:    *Task;         // removing an earlier update's leftovers
    cleanups:   s32;           // done at startup and again a little later
}

Update_Task :: struct {
    #as using task: Task;
    install:    bool;            // download and put in place (else only check)
    latest:     Update_Manifest; // check: the result; install: what to get (heap)
    newer:      bool;
    problem:    string;          // heap
    error:      string;          // heap
    relaunch:   string;          // heap
    done_bytes: s64;             // read by the UI while it runs
    cancel:     s32;
}

update_manifest_copy :: (m: Update_Manifest) -> Update_Manifest {
    r: Update_Manifest;
    r.version = copy_string(m.version);
    r.tag = copy_string(m.tag);
    r.file = copy_string(m.file);
    r.size = m.size;
    r.sha256 = copy_string(m.sha256);
    return r;
}

update_manifest_free :: (m: *Update_Manifest) {
    free(m.version); free(m.tag); free(m.file); free(m.sha256);
    m.* = .{};
}

// Fetches and checks the manifest; on a newer version, what can't be done
// here. Safe on a worker thread.
update_check_now :: () -> latest: Update_Manifest, newer: bool, problem: string, error: string {
    m: Update_Manifest;
    text, fetch_error := update_fetch_text(update_manifest_url());
    if fetch_error.count  return m, false, "", fetch_error;
    error: string;
    m, error = update_read_manifest(text, UPDATE_PLATFORM);
    if error.count  return m, false, "", error;
    newer := update_version_newer(m.version, APP_VERSION);
    if !newer  return m, false, "", "";
    if !m.file.count  return m, true, tprint("Version % has no download for this % yet.", m.version, HOST_MACHINE), "";
    _, problem := update_target();
    return m, true, problem, "";
}

// Downloads, checks and installs `m`. Returns what to start afterwards.
update_install_now :: (m: Update_Manifest, task: *Update_Task = null) -> relaunch: string, error: string {
    target, problem := update_target();
    if problem.count  return "", problem;
    download := update_download_path(target, m);
    if !download.count  return "", "Couldn't find a folder to download to.";
    error := update_fetch_file(update_package_url(m), download, m.size, m.sha256, task);
    if error.count { os_delete_file(download); return "", error; }
    relaunch, apply_error := update_apply(download, target);
    if apply_error.count { os_delete_file(download); return "", apply_error; }
    return relaunch, "";
}

start_update_task :: (install: bool) {
    if updater.task  return;
    t := New(Update_Task);
    t.install = install;
    if install  t.latest = update_manifest_copy(updater.latest);
    work :: (task: *Task) {
        t := cast(*Update_Task) task;
        if t.install {
            relaunch, error := update_install_now(t.latest, t);
            t.relaunch = copy_string(relaunch);
            t.error = copy_string(error);
        } else {
            latest, newer, problem, error := update_check_now();
            t.latest = update_manifest_copy(latest);
            t.newer = newer;
            t.problem = copy_string(problem);
            t.error = copy_string(error);
        }
        reset_temporary_storage();
    }
    task_start(t, work);
    updater.task = t;
    updater.state = ifx install then Update_State.DOWNLOADING else .CHECKING;
}

// Control Panel's Check Now, the Start menu.
update_check :: () {
    if updater.task || updater.state == .READY  return;
    updater.manual = true;
    start_update_task(install = false);
}

// The title bar's button, the panel's Update Now.
update_install :: () {
    if updater.task || !updater.latest.file.count || updater.problem.count  return;
    if updater.state != .AVAILABLE && updater.state != .FAILED  return;
    start_update_task(install = true);
}

// Restart Now: quits (asking about unsaved notes first) and main starts
// the new version. Not while the game, a build or a patch runs.
update_restart :: () -> refused: string {
    if updater.state != .READY  return "";
    if app.job_running  return "Let the English copy finish first, then restart to finish updating.";
    if nat.play  return "Quit the game first, then restart to finish updating.";
    if nat.build  return "Let the build finish first, then restart to finish updating.";
    updater.restart_on_exit = true;
    input.close_requested = true;
    return "";
}

update_progress :: () -> float {
    t := updater.task;
    if !t || !t.install || t.latest.size <= 0  return 0;
    return clamp(cast(float) t.done_bytes / cast(float) t.latest.size, 0, 1);
}

// Every frame: starts the daily check, collects finished work.
update_poll :: () {
    u := *updater;
    if !u.enabled  return;
    if u.cleanup && task_finished(u.cleanup) { free(u.cleanup); u.cleanup = null; }
    // Again once the copy that started this one has surely quit (Windows
    // can't delete a running exe).
    if !u.cleanup && u.cleanups == 1 && ui.time > 15  update_start_cleanup();
    if u.task {
        if !task_finished(u.task)  return;
        t := u.task;
        u.task = null;
        defer { free(t.problem); free(t.error); free(t.relaunch); update_manifest_free(*t.latest); free(t); }
        if !t.install {
            now := update_now_seconds();
            if t.error.count {
                if u.manual { u.state = .FAILED; free(u.error); u.error = copy_string(t.error); }
                else { u.state = .IDLE; u.retry_at = now + UPDATE_RETRY_AFTER; }
            } else {
                u.last_check = now;
                save_settings();
                if t.newer {
                    already := u.state == .READY;
                    update_manifest_free(*u.latest);
                    u.latest = update_manifest_copy(t.latest);
                    free(u.problem);
                    u.problem = copy_string(t.problem);
                    u.state = .AVAILABLE;
                    u.announce = !already;
                } else {
                    u.state = .CURRENT;
                }
            }
            u.manual = false;
        } else {
            if t.error.count {
                u.state = .FAILED;
                free(u.error);
                u.error = copy_string(t.error);
                if app.mode == .NATIVE && desk_interactive()  desk_balloon("Couldn't update", "Click here for the details.", .WEB, .UPDATE_PANEL);
            } else {
                u.state = .READY;
                free(u.relaunch);
                u.relaunch = copy_string(t.relaunch);
                if app.mode == .NATIVE && desk_interactive()
                    desk_balloon(tprint("Version % is installed", u.latest.version), "Click here to restart and start using it.", .WEB, .UPDATE_RESTART);
            }
        }
        return;
    }

    // The balloon, once the desktop is showing.
    if u.announce && app.mode == .NATIVE && desk_interactive() {
        u.announce = false;
        if u.problem.count  desk_balloon(tprint("Version % is available", u.latest.version), "Click here to see how to get it.", .WEB, .UPDATE_PANEL);
        else  desk_balloon(tprint("Version % is available", u.latest.version), "Click here to update. Your saves, settings and notes stay as they are.", .WEB, .UPDATE_PANEL);
    }
    if u.updated && app.mode == .NATIVE && desk_interactive() {
        u.updated = false;
        desk_balloon(tprint("Updated to version %", APP_VERSION), "All done ♥ Your saves, settings and notes are as you left them.", .WEB);
    }

    // The daily check, a few seconds after starting (once the window is up).
    if !u.auto_check || ui.time < 4  return;
    if u.state != .IDLE && u.state != .CURRENT  return;
    now := update_now_seconds();
    if now < u.retry_at  return;
    if u.last_check > 0 && now - u.last_check < UPDATE_CHECK_EVERY && now >= u.last_check  return;
    u.manual = false;
    start_update_task(install = false);
}

// At startup: leftovers of an earlier update (the replaced copy, a
// download that was cut short).
update_startup :: (updated: bool) {
    updater.enabled = true;
    updater.updated = updated;
    update_start_cleanup();
}

update_start_cleanup :: () {
    updater.cleanups += 1;
    t := New(Task);
    work :: (task: *Task) {
        update_cleanup();
        reset_temporary_storage();
    }
    task_start(t, work);
    updater.cleanup = t;
}

// After the window has closed (main): the new version, if asked for.
update_exit :: () {
    if !updater.restart_on_exit || !updater.relaunch.count  return;
    update_start_program(updater.relaunch);
}

// --screenshot --update-state NAME: the updater as if a check had found
// version 1.1 (no network; update_poll doesn't run in screenshots).
update_fake_state :: (name: string) {
    u := *updater;
    u.latest = update_manifest_copy(.{version = "1.1", tag = "v1.1", file = "TokimekiPatcher.exe", size = 100, sha256 = ""});
    u.last_check = update_now_seconds() - 3600;
    if name == {
      case "available";   u.state = .AVAILABLE;
      case "problem";     u.state = .AVAILABLE; u.problem = copy_string("This copy can't update itself: C:\\Program Files\\Tokimeki can't be written to. Download the new version from the releases page instead.");
      case "downloading";
        u.state = .DOWNLOADING;
        t := New(Update_Task);
        t.install = true;
        t.latest = update_manifest_copy(u.latest);
        t.done_bytes = 42;
        u.task = t;
      case "ready";       u.state = .READY;
      case "failed";      u.state = .FAILED; u.error = copy_string("The download doesn't match the release's checksum, so it wasn't used.");
      case "current";     u.state = .CURRENT; update_manifest_free(*u.latest);
    }
}

// settings.ini
update_settings_lines :: () -> string {
    return tprint("update_check=%\nupdate_last=%\n", ifx updater.auto_check then 1 else 0, updater.last_check);
}

update_settings_parse_line :: (l: string) -> bool {
    if begins_with(l, "update_check=") { updater.auto_check = slice(l, 13, l.count - 13) != "0"; return true; }
    if begins_with(l, "update_last=")  { updater.last_check = string_to_int(slice(l, 12, l.count - 12)); return true; }
    return false;
}

// `TokimekiPatcher --update [--check-only]`: the same without the window
// (and its tests). Exit code 0: up to date or updated; 1: failed; 3: an
// update exists (--check-only) or can't be installed here.
update_mode :: (args: [] string) -> s32 {
    check_only := array_find(args, "--check-only");
    update_cleanup();
    print("This is version % (%).\n", APP_VERSION, UPDATE_PLATFORM);
    latest, newer, problem, error := update_check_now();
    if error.count { print("Couldn't check for updates: %\n", error); return 1; }
    if !newer { print("Version % is the newest.\n", APP_VERSION); return 0; }
    print("Version % is available (%).\n", latest.version, update_release_page(latest.tag));
    if problem.count { print("%\n", problem); return 3; }
    if check_only  return 3;
    print("Downloading % (% bytes)...\n", latest.file, latest.size);
    relaunch, install_error := update_install_now(latest);
    if install_error.count { print("Couldn't update: %\n", install_error); return 1; }
    print("Updated to version %: %\n", latest.version, relaunch);
    return 0;
}

#load "manifest.jai";
#load "update_platform.jai";
