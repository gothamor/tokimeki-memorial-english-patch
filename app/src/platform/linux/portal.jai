// The desktop's own file dialog through the XDG desktop portal
// (org.freedesktop.portal.FileChooser over the session D-Bus), the one
// GNOME, KDE, XFCE, Cinnamon and sandboxes all answer with their native
// dialog. libdbus-1 is opened with dlopen. window_linux.jai's pick_file
// tries this first, then zenity and kdialog; TOKI_FILE_DIALOG=portal,
// zenity or kdialog picks one (tests).
//
// The call returns a request object at once; the answer comes later as its
// Response signal (0 chosen, 1 cancelled, 2 failed) with the chosen URIs.
// This runs on the picker's worker thread (ui/tasks.jai) on a private
// connection of its own, so it can simply wait for that signal.

Portal_Result :: enum u8 { UNAVAILABLE; CHOSEN; CANCELLED; }

// `parent`: "x11:XID", or "" (Wayland needs xdg-foreign's handle).
portal_pick_file :: (title: string, start_folder: string, pick_folder: bool, cards: bool, translations: bool, parent: string) -> Portal_Result, path: string {
    if !dbus_load()  return .UNAVAILABLE, "";
    err: DBusError;
    dbus.dbus_error_init(*err);
    conn := dbus.dbus_bus_get_private(DBUS_BUS_SESSION, *err);
    if !conn { dbus.dbus_error_free(*err); return .UNAVAILABLE, ""; }
    dbus.dbus_connection_set_exit_on_disconnect(conn, 0);
    defer { dbus.dbus_connection_close(conn); dbus.dbus_connection_unref(conn); }

    // The request's path is known before the call (the sender's name with
    // its ':' dropped and '.' as '_', and our token), so its signal is
    // listened for first: it can't come before the match is in place.
    token := tprint("toki%_%", getpid(), cast(u64) (seconds_since_init() * 1_000_000));
    sender := replace(slice(to_string(dbus.dbus_bus_get_unique_name(conn)), 1, 1000), ".", "_",, temp);
    expected := tprint("/org/freedesktop/portal/desktop/request/%/%", sender, token);
    match_rule :: (path: string) -> string {
        return tprint("type='signal',interface='org.freedesktop.portal.Request',member='Response',path='%'", path);
    }
    dbus.dbus_bus_add_match(conn, temp_c_string(match_rule(expected)), *err);
    if dbus.dbus_error_is_set(*err) { dbus.dbus_error_free(*err); return .UNAVAILABLE, ""; }

    msg := dbus.dbus_message_new_method_call("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                                             "org.freedesktop.portal.FileChooser", "OpenFile");
    if !msg  return .UNAVAILABLE, "";
    defer dbus.dbus_message_unref(msg);
    args: Iter;
    dbus.dbus_message_iter_init_append(msg, *args);
    append_string(*args, parent);
    append_string(*args, title);
    options: Iter;
    dbus.dbus_message_iter_open_container(*args, #char "a", "{sv}", *options);
    {
        entry, value: Iter;
        open_entry :: (key: string, signature: *u8) #expand {
            dbus.dbus_message_iter_open_container(*options, #char "e", null, *entry);
            append_string(*entry, key);
            dbus.dbus_message_iter_open_container(*entry, #char "v", signature, *value);
        }
        close_entry :: () #expand {
            dbus.dbus_message_iter_close_container(*entry, *value);
            dbus.dbus_message_iter_close_container(*options, *entry);
        }
        open_entry("handle_token", "s"); append_string(*value, token); close_entry();
        open_entry("modal", "b"); append_bool(*value, true); close_entry();
        if pick_folder { open_entry("directory", "b"); append_bool(*value, true); close_entry(); }
        else {
            open_entry("filters", "a(sa(us))");
            filters: Iter;
            dbus.dbus_message_iter_open_container(*value, #char "a", "(sa(us))", *filters);
            if translations  add_filter(*filters, "Translation", .["*.tkp", "*.TKP"]);
            else if cards  add_filter(*filters, "Memory cards", .["*.mcd", "*.mcr", "*.gme", "*.MCD", "*.MCR", "*.GME"]);
            else      add_filter(*filters, "Disc images (.cue, .bin)", .["*.cue", "*.bin", "*.CUE", "*.BIN"]);
            add_filter(*filters, "All files", .["*"]);
            dbus.dbus_message_iter_close_container(*value, *filters);
            close_entry();
        }
        if start_folder.count && os_path_kind(start_folder) == .DIRECTORY {
            // A byte string with its NUL, as the portal takes paths.
            open_entry("current_folder", "ay");
            bytes: Iter;
            dbus.dbus_message_iter_open_container(*value, #char "a", "y", *bytes);
            for 0..start_folder.count {
                b: u8 = ifx it < start_folder.count then start_folder[it] else 0;
                dbus.dbus_message_iter_append_basic(*bytes, #char "y", *b);
            }
            dbus.dbus_message_iter_close_container(*value, *bytes);
            close_entry();
        }
    }
    dbus.dbus_message_iter_close_container(*args, *options);

    reply := dbus.dbus_connection_send_with_reply_and_block(conn, msg, 10_000, *err);
    if !reply {
        // No portal, or one without a file chooser (ServiceUnknown,
        // UnknownMethod): the caller tries the next dialog.
        dbus.dbus_error_free(*err);
        return .UNAVAILABLE, "";
    }
    // An old portal may answer on another path than the one asked for.
    handle := expected;
    it: Iter;
    if dbus.dbus_message_iter_init(reply, *it) && dbus.dbus_message_iter_get_arg_type(*it) == #char "o" {
        p: *u8;
        dbus.dbus_message_iter_get_basic(*it, *p);
        handle = copy_string(to_string(p),, temp);
    }
    dbus.dbus_message_unref(reply);
    if handle != expected  dbus.dbus_bus_add_match(conn, temp_c_string(match_rule(handle)), null);

    // The answer: as long as the dialog is open (the user takes their time).
    while dbus.dbus_connection_read_write(conn, 1000) {
        while true {
            signal := dbus.dbus_connection_pop_message(conn);
            if !signal  break;
            defer dbus.dbus_message_unref(signal);
            if !dbus.dbus_message_is_signal(signal, "org.freedesktop.portal.Request", "Response")  continue;
            if to_string(dbus.dbus_message_get_path(signal)) != handle  continue;
            result, path := read_response(signal);
            return result, path;
        }
    }
    return .UNAVAILABLE, "";   // the bus went away
}

#scope_file

DBUS_BUS_SESSION :: 0;

DBusError :: struct {
    name:    *u8;
    message: *u8;
    dummy:   u32;
    padding: *void;
}

// DBusMessageIter is 72 bytes of opaque fields on 64-bit.
Iter :: struct { data: [10] u64; }

Dbus :: struct {
    dbus_error_init:      (err: *DBusError) #c_call;
    dbus_error_free:      (err: *DBusError) #c_call;
    dbus_error_is_set:    (err: *DBusError) -> u32 #c_call;
    dbus_threads_init_default: () -> u32 #c_call;
    dbus_bus_get_private: (type: s32, err: *DBusError) -> *void #c_call;
    dbus_bus_get_unique_name: (conn: *void) -> *u8 #c_call;
    dbus_bus_add_match:   (conn: *void, rule: *u8, err: *DBusError) #c_call;
    dbus_connection_set_exit_on_disconnect: (conn: *void, exit: u32) #c_call;
    dbus_connection_close: (conn: *void) #c_call;
    dbus_connection_unref: (conn: *void) #c_call;
    dbus_connection_send_with_reply_and_block: (conn: *void, msg: *void, timeout_ms: s32, err: *DBusError) -> *void #c_call;
    dbus_connection_read_write: (conn: *void, timeout_ms: s32) -> u32 #c_call;
    dbus_connection_pop_message: (conn: *void) -> *void #c_call;
    dbus_message_new_method_call: (dest: *u8, path: *u8, iface: *u8, method: *u8) -> *void #c_call;
    dbus_message_unref:   (msg: *void) #c_call;
    dbus_message_is_signal: (msg: *void, iface: *u8, name: *u8) -> u32 #c_call;
    dbus_message_get_path: (msg: *void) -> *u8 #c_call;
    dbus_message_iter_init_append: (msg: *void, iter: *Iter) #c_call;
    dbus_message_iter_append_basic: (iter: *Iter, type: s32, value: *void) -> u32 #c_call;
    dbus_message_iter_open_container: (iter: *Iter, type: s32, signature: *u8, sub: *Iter) -> u32 #c_call;
    dbus_message_iter_close_container: (iter: *Iter, sub: *Iter) -> u32 #c_call;
    dbus_message_iter_init: (msg: *void, iter: *Iter) -> u32 #c_call;
    dbus_message_iter_get_arg_type: (iter: *Iter) -> s32 #c_call;
    dbus_message_iter_get_basic: (iter: *Iter, value: *void) #c_call;
    dbus_message_iter_next: (iter: *Iter) -> u32 #c_call;
    dbus_message_iter_recurse: (iter: *Iter, sub: *Iter) #c_call;
}
dbus: Dbus;
dbus_state: enum u8 { UNTRIED; LOADED; MISSING; };

dbus_load :: () -> bool {
    if dbus_state == .UNTRIED {
        ok := dl_load(*dbus, "libdbus-1.so.3", "libdbus-1.so");
        if ok  dbus.dbus_threads_init_default();
        dbus_state = ifx ok then .LOADED else .MISSING;
    }
    return dbus_state == .LOADED;
}

append_string :: (iter: *Iter, s: string) {
    c := temp_c_string(s);
    dbus.dbus_message_iter_append_basic(iter, #char "s", *c);
}

append_bool :: (iter: *Iter, b: bool) {
    v: u32 = xx b;
    dbus.dbus_message_iter_append_basic(iter, #char "b", *v);
}

// One filter: a name and its glob patterns (a(us): 0 = glob).
add_filter :: (filters: *Iter, name: string, patterns: [] string) {
    filter, list, pattern: Iter;
    dbus.dbus_message_iter_open_container(filters, #char "r", null, *filter);
    append_string(*filter, name);
    dbus.dbus_message_iter_open_container(*filter, #char "a", "(us)", *list);
    for patterns {
        dbus.dbus_message_iter_open_container(*list, #char "r", null, *pattern);
        kind: u32 = 0;
        dbus.dbus_message_iter_append_basic(*pattern, #char "u", *kind);
        append_string(*pattern, it);
        dbus.dbus_message_iter_close_container(*list, *pattern);
    }
    dbus.dbus_message_iter_close_container(*filter, *list);
    dbus.dbus_message_iter_close_container(filters, *filter);
}

// Response(u response, a{sv} results): the first of results["uris"].
read_response :: (signal: *void) -> Portal_Result, string {
    it: Iter;
    if !dbus.dbus_message_iter_init(signal, *it) || dbus.dbus_message_iter_get_arg_type(*it) != #char "u"  return .CANCELLED, "";
    response: u32;
    dbus.dbus_message_iter_get_basic(*it, *response);
    if response != 0  return .CANCELLED, "";
    if !dbus.dbus_message_iter_next(*it) || dbus.dbus_message_iter_get_arg_type(*it) != #char "a"  return .CANCELLED, "";
    results: Iter;
    dbus.dbus_message_iter_recurse(*it, *results);
    while dbus.dbus_message_iter_get_arg_type(*results) == #char "e" {
        entry, value, uris: Iter;
        dbus.dbus_message_iter_recurse(*results, *entry);
        key: *u8;
        dbus.dbus_message_iter_get_basic(*entry, *key);
        dbus.dbus_message_iter_next(*entry);
        if to_string(key) == "uris" && dbus.dbus_message_iter_get_arg_type(*entry) == #char "v" {
            dbus.dbus_message_iter_recurse(*entry, *value);
            if dbus.dbus_message_iter_get_arg_type(*value) == #char "a" {
                dbus.dbus_message_iter_recurse(*value, *uris);
                if dbus.dbus_message_iter_get_arg_type(*uris) == #char "s" {
                    uri: *u8;
                    dbus.dbus_message_iter_get_basic(*uris, *uri);
                    path := first_file_of_uri_list(to_string(uri));
                    if path.count  return .CHOSEN, copy_string(path);
                }
            }
        }
        dbus.dbus_message_iter_next(*results);
    }
    return .CANCELLED, "";
}
