// Looks for the game on this PC in the background, so it can be offered
// with one click: the app's own folder, the last folder used, Downloads,
// Desktop and Documents (two levels deep). Each .cue found is identified
// with the same quick check as a picked file.

Found_Disc :: struct {
    check: Disc_Check;    // heap copy
    name:  string;        // the .cue's file name
}

Scan :: struct {
    thread:  Thread;
    mutex:   Mutex;
    found:   [..] Found_Disc;    // guarded by mutex; reserved up front, never reallocated
    done:    bool;
    last_folder: string;
    folders: [..] string;        // only touched by the scan thread
    bundle:  *Bundle;
    seen:    Table(string, bool);
}

disc_scan: Scan;

MAX_FOUND :: 4;

scan_start :: (bundle: *Bundle, last_folder: string) {
    init(*disc_scan.mutex);
    disc_scan.bundle = bundle;
    disc_scan.last_folder = copy_string(last_folder);
    // The UI reads entries without holding the lock (it copies the count
    // under it): the array must never move, so it gets all its room now.
    array_reserve(*disc_scan.found, MAX_FOUND);
    thread_init(*disc_scan.thread, scan_proc);
    thread_start(*disc_scan.thread);
}

scan_finished :: () -> bool { return disc_scan.done; }

// The discs found so far (a stable view: entries are complete before they're counted).
scan_results :: () -> [] Found_Disc {
    lock(*disc_scan.mutex);
    result := disc_scan.found;
    unlock(*disc_scan.mutex);
    return result;
}

#scope_file
scan_proc :: (thread: *Thread) -> s64 {
    // Even finding the known folders can be slow (redirected to a network
    // drive), so it happens here, not on the UI thread.
    add :: (path: string) {
        if !path.count  return;
        for disc_scan.folders  if equal_nocase(it, path)  return;
        array_add(*disc_scan.folders, copy_string(path));
    }
    add(disc_scan.last_folder);
    add(path_parent(disc_scan.last_folder));
    add(os_executable_folder());
    add(known_folder(.DOWNLOADS));
    add(known_folder(.DESKTOP));
    add(known_folder(.DOCUMENTS));
    for disc_scan.folders {
        scan_folder(it, 0);
        reset_temporary_storage();   // nothing temporary outlives one top folder
    }
    disc_scan.done = true;
    return 0;
}

scan_folder :: (folder: string, depth: s64) {
    if found_count() >= MAX_FOUND  return;
    names, ok := os_list_directory(folder);
    if !ok  return;
    // Files first, then subfolders.
    for names {
        name := it;
        if !ends_with_nocase(name, ".cue")  continue;
        path := path_combine(folder, name);
        key := to_lower_copy(path,, allocator = temp);
        if table_find_pointer(*disc_scan.seen, key)  continue;
        table_set(*disc_scan.seen, copy_string(key), true);
        check := check_disc(path, disc_scan.bundle);
        // Offer only what could be this game: skip other games' cues.
        if check.status == .WRONG_GAME || check.status == .NOT_A_CUE || check.status == .MISSING_FILE  continue;
        f: Found_Disc;
        f.check = disc_check_to_heap(check);
        f.name = copy_string(name);
        lock(*disc_scan.mutex);
        if disc_scan.found.count < MAX_FOUND  array_add(*disc_scan.found, f);   // within the reserved room
        unlock(*disc_scan.mutex);
    }
    if depth >= 2  return;
    for names {
        if it.count && it[0] == #char "."  continue;
        lower := to_lower_copy(it,, allocator = temp);
        if lower == "node_modules" || lower == "$recycle.bin" || lower == "appdata"  continue;
        sub := path_combine(folder, it);
        if os_path_kind(sub) == .DIRECTORY  scan_folder(sub, depth + 1);
    }
}

found_count :: () -> s64 {
    lock(*disc_scan.mutex);
    n := disc_scan.found.count;
    unlock(*disc_scan.mutex);
    return n;
}

ends_with_nocase :: (s: string, suffix: string) -> bool {
    if s.count < suffix.count  return false;
    return equal_nocase(slice(s, s.count - suffix.count, suffix.count), suffix);
}

#scope_export
// Called only after the worker has finished and before changing app.bundle.
scan_reset :: () {
    thread_deinit(*disc_scan.thread);
    destroy(*disc_scan.mutex);
    for *f: disc_scan.found { disc_check_free(*f.check); free(f.name); }
    array_free(disc_scan.found);
    for disc_scan.folders  free(it);
    array_free(disc_scan.folders);
    for value, key: disc_scan.seen  free(key);
    table_reset(*disc_scan.seen);
    free(disc_scan.last_folder);
    disc_scan = .{};
}
