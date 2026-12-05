// Installing the launcher on this PC (Windows). TokimekiPatcher.exe is one
// self-contained file that runs from anywhere (a GitHub release's download);
// installing copies it where per-user programs go and registers it, with no
// administrator rights:
//
//   %LOCALAPPDATA%\Programs\TokimekiPatcher\TokimekiPatcher.exe
//   Start menu:  %APPDATA%\Microsoft\Windows\Start Menu\Programs\<INSTALL_NAME>.lnk
//   Desktop:     <Desktop>\<INSTALL_NAME>.lnk (if asked for)
//   Apps:        HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\TokimekiPatcher
//                (Settings ▸ Apps and the old Add/Remove Programs list it;
//                its Uninstall runs `TokimekiPatcher.exe --uninstall`)
//
// The app's data isn't moved or touched: settings, notes, the PC build,
// saves, music and pictures stay in AppData, so a downloaded copy and the
// installed one share them, and uninstalling keeps them.

INSTALL_NAME     :: "Tokimeki Memorial English Patch";
INSTALL_EXE_NAME :: "TokimekiPatcher.exe";

// Tests: TOKI_INSTALL_TEST=<folder> puts the program and both shortcuts in
// that folder and the registration under HKCU\Software\TokimekiPatcherTest
// (not read by Windows), so a test never touches the real Start menu or
// list of apps.
install_test_root :: () -> string { return env("TOKI_INSTALL_TEST"); }

install_key :: () -> string {
    if install_test_root().count  return "Software\\TokimekiPatcherTest\\Uninstall\\TokimekiPatcher";
    return "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\TokimekiPatcher";
}

Install_Info :: struct {
    checked:           bool;
    installed:         bool;     // registered and its exe is there
    running_installed: bool;     // this process is the installed copy
    same_build:        bool;     // the installed exe is byte for byte this one
    version:           string;   // the installed copy's version (DisplayVersion)
    desktop_link:      bool;     // a desktop shortcut is there
    folder:            string;   // where it goes (or is)
    this_exe:          string;
}

install_folder :: () -> string {
    test := install_test_root();
    if test.count  return tprint("%\\Programs\\TokimekiPatcher", test);
    local := env("LOCALAPPDATA");
    if !local.count  return "";
    return tprint("%\\Programs\\TokimekiPatcher", local);
}

install_start_menu_link :: () -> string {
    test := install_test_root();
    if test.count  return tprint("%\\Start Menu\\%.lnk", test, INSTALL_NAME);
    roaming := known_folder(.APPDATA);
    if !roaming.count  return "";
    return tprint("%\\Microsoft\\Windows\\Start Menu\\Programs\\%.lnk", roaming, INSTALL_NAME);
}

install_desktop_link :: () -> string {
    test := install_test_root();
    if test.count  return tprint("%\\Desktop\\%.lnk", test, INSTALL_NAME);
    desktop := known_folder(.DESKTOP);
    if !desktop.count  return "";
    return tprint("%\\%.lnk", desktop, INSTALL_NAME);
}

this_executable :: () -> string {
    buffer: [32768] u16;
    n := GetModuleFileNameW(null, buffer.data, buffer.count);
    if n <= 0  return "";
    return wide_to_utf8(buffer.data, n,, allocator = temp);
}

// What's installed, in temporary storage. Reads the installed exe to
// compare it with this one (8 MB) only when their sizes match.
install_check :: () -> Install_Info {
    info: Install_Info;
    info.checked = true;
    info.folder = install_folder();
    info.this_exe = this_executable();
    if !info.folder.count  return info;
    exe := path_combine(info.folder, INSTALL_EXE_NAME);
    info.running_installed = same_path(info.this_exe, exe);
    version, registered := reg_read_string(install_key(), "DisplayVersion");
    info.version = version;
    info.installed = registered && os_path_kind(exe) == .FILE;
    link := install_desktop_link();
    info.desktop_link = link.count > 0 && os_path_kind(link) == .FILE;
    if info.running_installed {
        info.same_build = true;
        // An update that couldn't delete the copy it replaced (it was running).
        old := tprint("%.old", exe);
        if os_path_kind(old) == .FILE  os_delete_file(old);
    } else if info.installed {
        info.same_build = files_identical(info.this_exe, exe);
    }
    return info;
}

// At startup: the copy an update replaced while it ran (renamed to .old),
// once that copy has quit. And when the installed copy was updated in
// place (update.jai), the version Windows' list of apps shows.
install_cleanup :: () {
    folder := install_folder();
    if !folder.count  return;
    exe := path_combine(folder, INSTALL_EXE_NAME);
    if !same_path(this_executable(), exe)  return;
    if os_path_kind(tprint("%.old", exe)) == .FILE  os_delete_file(tprint("%.old", exe));
    version, registered := reg_read_string(install_key(), "DisplayVersion");
    if registered && version != APP_VERSION {
        key, ok := reg_create(install_key());
        if ok {
            reg_set_string(key, "DisplayVersion", APP_VERSION);
            RegCloseKey_(key);
        }
    }
}

// Copies this exe into place and registers it. Safe on a worker thread
// (it initializes COM itself). Over an installed copy that's running, the
// running one is renamed out of the way first (Windows allows that).
install_launcher :: (desktop_shortcut: bool) -> ok: bool, error: string {
    folder := install_folder();
    if !folder.count  return false, "Couldn't find your AppData folder.";
    if !os_make_directory(folder)  return false, tprint("Couldn't create %: %", folder, os_error_string());
    src := this_executable();
    exe := path_combine(folder, INSTALL_EXE_NAME);
    if !same_path(src, exe) {
        fresh := tprint("%.new", exe);
        old   := tprint("%.old", exe);
        if !CopyFileW(wide_path(src), wide_path(fresh), 0)  return false, tprint("Couldn't copy the app to %: %", folder, os_error_string());
        if os_path_kind(exe) == .FILE {
            os_delete_file(old);
            if !os_move_replace(exe, old) {
                error := os_error_string();
                os_delete_file(fresh);
                return false, tprint("Couldn't replace the installed copy: %", error);
            }
        }
        if !os_move_replace(fresh, exe) {
            error := os_error_string();
            if os_path_kind(old) == .FILE  os_move_replace(old, exe);   // put it back
            return false, tprint("Couldn't put the app in %: %", folder, error);
        }
        os_delete_file(old);   // fails while that copy is running: removed on its next start
    }

    CoInitializeEx(null, 0x0 /* MULTITHREADED */ | 0x4 /* DISABLE_OLE1DDE */);
    defer CoUninitialize();
    start := install_start_menu_link();
    if !start.count || !make_shortcut(start, exe, folder, "Make an English copy of Tokimeki Memorial, and play it on this PC.")
        return false, "Couldn't add the app to the Start menu.";
    desktop := install_desktop_link();
    if desktop.count {
        if desktop_shortcut  make_shortcut(desktop, exe, folder, "Make an English copy of Tokimeki Memorial, and play it on this PC.");
        else if os_path_kind(desktop) == .FILE  os_delete_file(desktop);
    }

    key, ok := reg_create(install_key());
    if !ok  return false, "Couldn't register the app with Windows.";
    defer RegCloseKey_(key);
    calendar := to_calendar(current_time_consensus(), .LOCAL);
    size_kb: u32;
    kind, bytes := os_path_kind(exe);
    if kind == .FILE  size_kb = cast(u32) ((bytes + 1023) / 1024);
    reg_set_string(key, "DisplayName", INSTALL_NAME);
    reg_set_string(key, "DisplayVersion", APP_VERSION);
    reg_set_string(key, "DisplayIcon", tprint("\"%\",0", exe));
    reg_set_string(key, "Publisher", "Tokimeki Memorial English Patch project");
    reg_set_string(key, "InstallLocation", folder);
    reg_set_string(key, "InstallDate", tprint("%1%2%3", calendar.year, formatInt(calendar.month_starting_at_0 + 1, minimum_digits = 2), formatInt(calendar.day_of_month_starting_at_0 + 1, minimum_digits = 2)));
    reg_set_string(key, "URLInfoAbout", PROJECT_URL);
    reg_set_string(key, "UninstallString", tprint("\"%\" --uninstall", exe));
    reg_set_string(key, "QuietUninstallString", tprint("\"%\" --uninstall --quiet", exe));
    reg_set_dword(key, "NoModify", 1);
    reg_set_dword(key, "NoRepair", 1);
    reg_set_dword(key, "EstimatedSize", size_kb);

    SHChangeNotify_(0x08000000 /* SHCNE_ASSOCCHANGED */, 0, null, null);
    return true, "";
}

// Removes the shortcuts, the registration and the installed exe. When this
// process is the installed copy, the folder goes once it has quit (a hidden
// cmd waits for it): `quit_now` says the caller must quit.
uninstall_launcher :: () -> ok: bool, error: string, quit_now: bool {
    folder := install_folder();
    if !folder.count  return false, "Couldn't find your AppData folder.", false;
    exe := path_combine(folder, INSTALL_EXE_NAME);
    running_installed := same_path(this_executable(), exe);
    if !running_installed && os_path_kind(exe) == .FILE {
        // Delete the exe first: if the installed copy is running, nothing else changes.
        if !os_delete_file(exe)  return false, "The installed copy is running. Close it first, then try again.", false;
    }
    for link: string.[install_start_menu_link(), install_desktop_link()]
        if link.count && os_path_kind(link) == .FILE  os_delete_file(link);
    RegDeleteTreeW_(HKCU, utf8_to_wide(install_key(),, allocator = temp));
    SHChangeNotify_(0x08000000, 0, null, null);
    if !running_installed {
        os_delete_file(tprint("%.old", exe));
        os_remove_directory_if_empty(folder);
        return true, "", false;
    }
    // This exe can't delete itself while it runs: cmd retries for 30 s
    // after it quits. Its working folder is TEMP, so the folder isn't held.
    temp_dir := env("TEMP");
    if !temp_dir.count  temp_dir = path_parent(folder);
    script := tprint("for /l %2i in (1,1,30) do @(ping -n 2 127.0.0.1 >nul & rmdir /s /q \"%1\" 2>nul & if not exist \"%1\" exit)", folder, "%");   // (%2: cmd's own %)
    command := tprint("cmd.exe /d /c \"%\"", script);
    si: STARTUPINFOW;
    si.cb = size_of(STARTUPINFOW);
    pi: PROCESS_INFORMATION;
    if CreateProcessW(null, utf8_to_wide(command,, allocator = temp), null, null, 0, .CREATE_NO_WINDOW, null,
                      utf8_to_wide(temp_dir,, allocator = temp), *si, *pi) {
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
    return true, "", true;
}

// --- A worker for the Control Panel (installing can wait on Explorer) ---

Install_Job :: struct {
    thread:    Thread;
    uninstall: bool;
    desktop:   bool;
    done:      bool;   // set last, by the worker
    ok:        bool;
    quit_now:  bool;
    error:     string;
}

install_start :: (uninstall: bool, desktop: bool) -> *Install_Job {
    job := New(Install_Job);
    job.uninstall = uninstall;
    job.desktop = desktop;
    proc :: (thread: *Thread) -> s64 {
        job := cast(*Install_Job) thread.data;
        error: string;
        if job.uninstall  job.ok, error, job.quit_now = uninstall_launcher();
        else              job.ok, error = install_launcher(job.desktop);
        job.error = copy_string(error);   // (the heap: freed by install_job_free)
        job.done = true;
        return 0;
    }
    thread_init(*job.thread, proc);
    job.thread.data = job;
    thread_start(*job.thread);
    return job;
}

install_job_free :: (job: *Install_Job) {
    thread_is_done(*job.thread, -1);
    thread_deinit(*job.thread);
    free(job.error);
    free(job);
}

// Starts the installed copy (after installing from a download).
install_open_installed :: () -> bool {
    exe := path_combine(install_folder(), INSTALL_EXE_NAME);
    si: STARTUPINFOW;
    si.cb = size_of(STARTUPINFOW);
    pi: PROCESS_INFORMATION;
    if !CreateProcessW(null, utf8_to_wide(tprint("\"%\"", exe),, allocator = temp), null, null, 0, 0, null,
                       utf8_to_wide(install_folder(),, allocator = temp), *si, *pi)  return false;
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return true;
}

#scope_file

advapi32x :: #library,system "advapi32";
shell32i  :: #library,system "shell32";

// (HKEY) (LONG) 0x80000001, sign-extended as the Windows headers do.
HKCU :: cast(HANDLE) 0xFFFF_FFFF_8000_0001;
KEY_WRITE_   :: 0x20006;
REG_SZ_      :: 1;
REG_DWORD_   :: 4;
RRF_RT_REG_SZ_ :: 0x2;

RegCreateKeyExW_ :: (key: HANDLE, sub: *u16, reserved: u32, class: *u16, options: u32, sam: u32, security: *void, result: *HANDLE, disposition: *u32) -> s32 #foreign advapi32x "RegCreateKeyExW";
RegSetValueExW_  :: (key: HANDLE, name: *u16, reserved: u32, type: u32, data: *void, size: u32) -> s32 #foreign advapi32x "RegSetValueExW";
RegGetValueW_    :: (key: HANDLE, sub: *u16, value: *u16, flags: u32, type: *u32, data: *void, size: *u32) -> s32 #foreign advapi32x "RegGetValueW";
RegDeleteTreeW_  :: (key: HANDLE, sub: *u16) -> s32 #foreign advapi32x "RegDeleteTreeW";
RegCloseKey_     :: (key: HANDLE) -> s32 #foreign advapi32x "RegCloseKey";
SHChangeNotify_  :: (event: s32, flags: u32, item1: *void, item2: *void) #foreign shell32i "SHChangeNotify";
CoInitializeEx :: (reserved: *void, flags: u32) -> HRESULT #foreign ole32i;
CoUninitialize :: () #foreign ole32i;
CoCreateInstance_ :: (clsid: *GUID, outer: *void, class_context: u32, iid: *GUID, out: **void) -> HRESULT #foreign ole32i "CoCreateInstance";
ole32i :: #library,system "ole32";

reg_create :: (sub: string) -> HANDLE, bool {
    key: HANDLE;
    disposition: u32;
    r := RegCreateKeyExW_(HKCU, utf8_to_wide(sub,, allocator = temp), 0, null, 0, KEY_WRITE_, null, *key, *disposition);
    return key, r == 0;
}

reg_set_string :: (key: HANDLE, name: string, value: string) {
    w := utf8_to_wide(value,, allocator = temp);
    n := 0;
    while w[n]  n += 1;
    RegSetValueExW_(key, utf8_to_wide(name,, allocator = temp), 0, REG_SZ_, w, cast(u32) ((n + 1) * 2));
}

reg_set_dword :: (key: HANDLE, name: string, value: u32) {
    v := value;
    RegSetValueExW_(key, utf8_to_wide(name,, allocator = temp), 0, REG_DWORD_, *v, 4);
}

reg_read_string :: (sub: string, name: string) -> string, bool {
    buffer: [512] u16;
    size: u32 = size_of(type_of(buffer));
    r := RegGetValueW_(HKCU, utf8_to_wide(sub,, allocator = temp), utf8_to_wide(name,, allocator = temp), RRF_RT_REG_SZ_, null, buffer.data, *size);
    if r != 0  return "", false;
    return wide_to_utf8(buffer.data,, allocator = temp), true;
}

same_path :: (a: string, b: string) -> bool {
    x := to_lower_copy(path_absolute(a),, allocator = temp);
    y := to_lower_copy(path_absolute(b),, allocator = temp);
    return x == y;
}

files_identical :: (a: string, b: string) -> bool {
    ka, na := os_path_kind(a);
    kb, nb := os_path_kind(b);
    if ka != .FILE || kb != .FILE || na != nb  return false;
    x, ok1 := read_entire_file(a, log_errors = false);
    if !ok1  return false;
    defer free(x);
    y, ok2 := read_entire_file(b, log_errors = false);
    if !ok2  return false;
    defer free(y);
    return x == y;
}

// A .lnk through IShellLinkW and IPersistFile (COM must be initialized).
make_shortcut :: (link: string, target: string, folder: string, description: string) -> bool {
    clsid := uid("00021401-0000-0000-C000-000000000046");   // CLSID_ShellLink
    iid   := uid("000214F9-0000-0000-C000-000000000046");   // IID_IShellLinkW
    shell: *void;
    if CoCreateInstance_(*clsid, null, 1 /* CLSCTX_INPROC_SERVER */, *iid, *shell) < 0 || !shell  return false;
    vt := (cast(**void) shell).*;
    call :: (vt: *void, index: s64, $T: Type) -> T #expand { return cast(T) (cast(**void) vt)[index]; }
    Release :: #type (this: *void) -> u32 #c_call;
    defer (call(vt, 2, Release))(shell);
    Set_String :: #type (this: *void, s: *u16) -> HRESULT #c_call;
    Set_Icon   :: #type (this: *void, s: *u16, index: s32) -> HRESULT #c_call;
    (call(vt, 20, Set_String))(shell, utf8_to_wide(target,, allocator = temp));        // SetPath
    (call(vt, 9,  Set_String))(shell, utf8_to_wide(folder,, allocator = temp));        // SetWorkingDirectory
    (call(vt, 7,  Set_String))(shell, utf8_to_wide(description,, allocator = temp));   // SetDescription
    (call(vt, 17, Set_Icon))(shell, utf8_to_wide(target,, allocator = temp), 0);       // SetIconLocation

    persist_iid := uid("0000010b-0000-0000-C000-000000000046");   // IID_IPersistFile
    persist: *void;
    Query :: #type (this: *void, iid: *GUID, out: **void) -> HRESULT #c_call;
    if (call(vt, 0, Query))(shell, *persist_iid, *persist) < 0 || !persist  return false;
    pvt := (cast(**void) persist).*;
    defer (call(pvt, 2, Release))(persist);
    Save :: #type (this: *void, name: *u16, remember: BOOL) -> HRESULT #c_call;
    os_make_directory(path_parent(link));
    return (call(pvt, 6, Save))(persist, utf8_to_wide(link,, allocator = temp), 1) >= 0;
}
