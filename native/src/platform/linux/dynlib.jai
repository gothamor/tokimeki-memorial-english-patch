// System libraries opened at run time (dlopen), so one binary runs on any
// distro and a missing library is a message, not a failure to start
// (docs/native-app.md "On Linux"). A library is a struct of function
// pointers named as the C functions; dl_load fills them by name. A member
// noted @optional may be missing (it stays null).

dl_load :: (table: *$T, names: ..string) -> ok: bool, problem: string {
    handle: *void;
    used: string;
    for names {
        handle = dlopen(temp_c_string(it), RTLD_NOW | RTLD_LOCAL);
        if handle { used = it; break; }
    }
    if !handle  return false, tprint("% isn't installed", names[0]);
    info := type_info(T);
    for info.members {
        if it.flags & .CONSTANT  continue;
        slot := cast(**void) (cast(*u8) table + it.offset_in_bytes);
        slot.* = dlsym(handle, temp_c_string(it.name));
        if !slot.* && !array_find(it.notes, "optional") {
            return false, tprint("% has no % (too old?)", used, it.name);
        }
    }
    return true, "";
}

// A symbol of a library already opened (data, such as an exported table).
dl_symbol :: (library: string, name: string) -> *void {
    handle := dlopen(temp_c_string(library), RTLD_NOW | RTLD_LOCAL | RTLD_NOLOAD);
    if !handle  return null;
    return dlsym(handle, temp_c_string(name));
}

#scope_file
RTLD_NOLOAD :: 0x4;
