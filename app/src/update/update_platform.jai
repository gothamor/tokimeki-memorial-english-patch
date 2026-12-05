// The updater's per-system half (update.jai): what gets replaced, how the
// package is downloaded, how it's put in place, and starting the new copy.
//
//   Windows  the running .exe, wherever it is (the installed copy or a
//            download): the new one is written beside it, the running one
//            renamed to .old (Windows allows that), the new one renamed in.
//            The .old goes at the next start. WinHTTP downloads.
//   macOS    the running .app, if it isn't translocated (run from a
//            quarantined download, macOS runs it from a hidden read-only
//            copy) and its folder can be written: the zip is unpacked with
//            ditto beside it, the old .app renamed aside, the new one in.
//   Linux    the AppImage ($APPIMAGE) the same way; the installed copy
//            (~/.local/share/tokimeki-patcher) by running the new AppImage's
//            own --install, which copies its program over this one.
//   macOS and Linux download with curl (wget if there's no curl).
//
// A download that isn't the manifest's size and SHA-256 is deleted unused.

update_http_error :: (error: string) -> string {
    if contains(error, "404")  return "There's no update information on GitHub yet.";
    return tprint("Couldn't reach GitHub. Is this % online? (%)", HOST_MACHINE, error);
}

#if OS == .WINDOWS {

update_target :: () -> target: string, problem: string {
    exe := this_executable();
    if !exe.count  return "", "Couldn't find where this app is.";
    return exe, "";
}

update_download_path :: (target: string, m: Update_Manifest) -> string {
    return tprint("%.download", target);
}

update_fetch_text :: (url: string) -> string, error: string {
    buffer := NewArray(UPDATE_MANIFEST_MAX, u8,, temp);
    got, error := http_get(url, buffer);
    if error.count  return "", update_http_error(error);
    text: string;
    text.data = buffer.data;
    text.count = got;
    return text, "";
}

update_fetch_file :: (url: string, dest: string, size: s64, sha256: string, task: *Update_Task) -> error: string {
    buffer := NewArray(size, u8);
    defer array_free(buffer);
    progress :: (done: s64, data: *void) -> bool {
        t := cast(*Update_Task) data;
        if !t  return true;
        t.done_bytes = done;
        return !t.cancel;
    }
    got, error := http_get(url, buffer, progress = progress, progress_data = task);
    if error.count  return update_http_error(error);
    if got != size  return tprint("The download was % bytes, not %.", got, size);
    if sha256_hex(buffer.data, buffer.count) != sha256  return "The download doesn't match the release's checksum, so it wasn't used.";
    if !write_entire_file(dest, buffer.data, buffer.count)  return tprint("Couldn't write the update next to the app (%). If it's in a protected folder, download the new version from the releases page instead.", os_error_string());
    return "";
}

update_apply :: (download: string, target: string) -> relaunch: string, error: string {
    old := tprint("%.old", target);
    os_delete_file(old);
    if !os_move_replace(target, old)  return "", tprint("Couldn't move the old version aside: %", os_error_string());
    if !os_move_replace(download, target) {
        error := os_error_string();
        os_move_replace(old, target);
        return "", tprint("Couldn't put the new version in place: %", error);
    }
    return target, "";
}

update_start_program :: (path: string) -> bool {
    si: STARTUPINFOW;
    si.cb = size_of(STARTUPINFOW);
    pi: PROCESS_INFORMATION;
    if !CreateProcessW(null, utf8_to_wide(tprint("\"%\" --updated", path),, allocator = temp), null, null, 0, 0, null,
                       utf8_to_wide(path_parent(path),, allocator = temp), *si, *pi)  return false;
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return true;
}

update_cleanup :: () {
    exe := this_executable();
    if !exe.count  return;
    for string.[".old", ".download"] {
        path := tprint("%1%2", exe, it);
        if os_path_kind(path) == .FILE  os_delete_file(path);
    }
}

} else {

// --- macOS and Linux: curl ---

update_curl :: (url: string, dest: string, task: *Update_Task) -> error: string {
    cancel := ifx task then *task.cancel else null;
    args: [..] string;
    args.allocator = temp;
    for string.["curl", "-fsSL", "--connect-timeout", "30", "--max-time", "900", "-o", dest]  array_add(*args, it);
    if begins_with(url, "https://")  for string.["--proto", "=https", "--proto-redir", "=https"]  array_add(*args, it);
    array_add(*args, url);
    ok, output, cancelled := run_tool(args, cancel);
    if ok  return "";
    if cancelled  return "Cancelled.";
    if begins_with(output, "Couldn't start") {
        // No curl: wget (most Linux desktops have one or the other).
        ok2, output2, cancelled2 := run_tool(.["wget", "-q", "-T", "30", "-O", dest, url], cancel);
        if ok2  return "";
        if cancelled2  return "Cancelled.";
        if begins_with(output2, "Couldn't start")  return "Downloading needs curl or wget, and neither is installed.";
        return update_http_error(trim(output2));
    }
    return update_http_error(trim(output));
}

update_fetch_text :: (url: string) -> string, error: string {
    folder := update_work_folder();
    if !folder.count  return "", "Couldn't find a folder to download to.";
    path := path_combine(folder, "update.ini");
    os_delete_file(path);
    error := update_curl(url, path, null);
    if error.count { os_delete_file(path); return "", error; }
    text, ok := read_entire_file(path, log_errors = false,, temp);
    os_delete_file(path);
    if !ok  return "", "Couldn't read the downloaded update information.";
    if text.count > UPDATE_MANIFEST_MAX  return "", "The update information is too large.";
    return text, "";
}

update_fetch_file :: (url: string, dest: string, size: s64, sha256: string, task: *Update_Task) -> error: string {
    os_delete_file(dest);
    error := update_curl(url, dest, task);
    if error.count  return error;
    kind, got := os_path_kind(dest);
    if kind != .FILE || got != size  return tprint("The download was % bytes, not %.", got, size);
    data, ok := read_entire_file(dest, log_errors = false);
    if !ok  return "Couldn't read the download.";
    defer free(data);
    if sha256_hex(data.data, data.count) != sha256  return "The download doesn't match the release's checksum, so it wasn't used.";
    if task  task.done_bytes = size;
    return "";
}

remove_tree :: (path: string) {
    if os_path_kind(path) != .NONE  run_tool(.["/bin/rm", "-rf", path]);
}

#if OS == .MACOS {

update_target :: () -> target: string, problem: string {
    bundle := install_this_bundle();
    if !bundle.count  return "", "This copy isn't an app bundle (it's the bare program from a build), so it can't update itself.";
    if contains(bundle, "/AppTranslocation/")
        return "", "macOS runs this copy from a protected, read-only place, so it can't update itself. Move it to Applications first (the Start menu's Move to Applications...), open it from there, and update again.";
    parent := path_parent(bundle);
    if access(temp_c_string(parent), W_OK) != 0
        return "", tprint("This copy can't update itself: % can't be written to. Download the new version from the releases page instead.", parent);
    return bundle, "";
}

update_download_path :: (target: string, m: Update_Manifest) -> string {
    folder := update_work_folder();
    if !folder.count  return "";
    return path_combine(folder, m.file);
}

update_apply :: (zip: string, bundle: string) -> relaunch: string, error: string {
    parent := path_parent(bundle);
    name := path_name(bundle);
    staging := path_combine(parent, tprint(".%.update", name));
    old := path_combine(parent, tprint(".%.old", name));
    remove_tree(staging);
    ok, output := run_tool(.["/usr/bin/ditto", "-x", "-k", zip, staging]);
    os_delete_file(zip);
    if !ok { remove_tree(staging); return "", tprint("Couldn't unpack the update: %", trim(output)); }
    fresh := "";
    names := os_list_directory(staging);
    for names  if ends_with(it, ".app")  fresh = path_combine(staging, it);
    if !fresh.count || os_path_kind(path_combine(fresh, "Contents/MacOS/TokimekiPatcher")) != .FILE {
        remove_tree(staging);
        return "", "The update doesn't hold the app.";
    }
    remove_tree(old);
    if rename(temp_c_string(bundle), temp_c_string(old)) != 0 {
        error := os_error_string();
        remove_tree(staging);
        return "", tprint("Couldn't move the old version aside: %", error);
    }
    if rename(temp_c_string(fresh), temp_c_string(bundle)) != 0 {
        error := os_error_string();
        rename(temp_c_string(old), temp_c_string(bundle));
        remove_tree(staging);
        return "", tprint("Couldn't put the new version in place: %", error);
    }
    remove_tree(staging);
    return bundle, "";
}

update_start_program :: (path: string) -> bool {
    _, error := start_detached(.["/usr/bin/open", "-n", path, "--args", "--updated"], "");
    return !error.count;
}

update_cleanup :: () {
    bundle := install_this_bundle();
    if bundle.count  remove_tree(path_combine(path_parent(bundle), tprint(".%.old", path_name(bundle))));
    folder := update_work_folder();
    if folder.count  for os_list_directory(folder)  os_delete_file(path_combine(folder, it));
}

} else {   // Linux

update_appimage :: () -> string {
    appimage := update_env("APPIMAGE");
    if appimage.count && appimage[0] == #char "/"  return appimage;
    return "";
}

update_target :: () -> target: string, problem: string {
    appimage := update_appimage();
    if appimage.count {
        folder := path_parent(appimage);
        if access(temp_c_string(folder), W_OK) != 0
            return "", tprint("This copy can't update itself: % can't be written to. Download the new version from the releases page instead.", folder);
        return appimage, "";
    }
    info := install_check();
    if info.running_installed  return info.this_exe, "";
    return "", "This copy can't update itself: it isn't the AppImage or the installed copy. Download the new version from the releases page instead.";
}

update_download_path :: (target: string, m: Update_Manifest) -> string {
    return path_combine(path_parent(target), tprint(".%.download", m.file));
}

update_apply :: (download: string, target: string) -> relaunch: string, error: string {
    chmod(temp_c_string(download), 0x1ED /* 0755 */);
    if target == update_appimage() {
        if !os_move_replace(download, target) {
            error := os_error_string();
            os_delete_file(download);
            return "", tprint("Couldn't put the new version in place: %", error);
        }
        return target, "";
    }
    // The installed copy: the new AppImage installs its own program over
    // it, as Install does (its icons and menu entry too).
    args: [..] string;
    args.allocator = temp;
    for string.[download, "--appimage-extract-and-run", "--install", "--quiet"]  array_add(*args, it);
    if install_check().desktop_link  array_add(*args, "--desktop-shortcut");
    ok, output := run_tool(args);
    os_delete_file(download);
    if !ok  return "", tprint("Couldn't install the new version: %", trim(output));
    return target, "";
}

update_start_program :: (path: string) -> bool {
    _, error := start_detached(.[path, "--updated"], "/dev/null");
    return !error.count;
}

update_cleanup :: () {
    target := update_appimage();
    if !target.count {
        info := install_check();
        if info.running_installed  target = info.this_exe;
    }
    if !target.count  return;
    folder := path_parent(target);
    for os_list_directory(folder, files_only = true)
        if begins_with(it, ".TokimekiPatcher") && ends_with(it, ".download")  os_delete_file(path_combine(folder, it));
}

}   // Linux
}   // macOS and Linux
