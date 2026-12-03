// File system access for the patch engine (macOS; the POSIX calls also suit
// Linux). The same procedures as files_windows.jai: paths are UTF-8, which
// is what the system takes, so nothing is converted.
// Needs #import "POSIX" in the program that loads it.

#scope_file
libc_files :: #library,system "libc";
corefoundation_files :: #library,system "CoreFoundation";

strerror_ :: (errnum: s32) -> *u8 #foreign libc_files "strerror";
clonefile_ :: (src: *u8, dst: *u8, flags: u32) -> s32 #foreign libc_files "clonefile";
_NSGetExecutablePath :: (buf: *u8, bufsize: *u32) -> s32 #foreign libc_files;

CFStringCreateWithBytes_ :: (alloc: *void, bytes: *u8, count: s64, encoding: u32, external: u8) -> *void #foreign corefoundation_files "CFStringCreateWithBytes";
CFStringGetLength_ :: (s: *void) -> s64 #foreign corefoundation_files "CFStringGetLength";
CFStringGetBytes_ :: (s: *void, range: CF_Range, encoding: u32, loss: u8, external: u8, buffer: *u8, max: s64, used: *s64) -> s64 #foreign corefoundation_files "CFStringGetBytes";
CFRelease_ :: (cf: *void) #foreign corefoundation_files "CFRelease";
CF_Range :: struct { location: s64; length: s64; }

CF_UTF8            :: 0x08000100;
CF_DOS_JAPANESE    :: 0x0420;      // code page 932, as Windows decodes the game's text


// Text in `encoding` to UTF-8 through CoreFoundation, "" when it doesn't decode.
cf_to_utf8 :: (s: string, encoding: u32) -> string {
    cf := CFStringCreateWithBytes_(null, s.data, s.count, encoding, 0);
    if !cf  return "";
    defer CFRelease_(cf);
    range := CF_Range.{0, CFStringGetLength_(cf)};
    needed: s64;
    CFStringGetBytes_(cf, range, CF_UTF8, 0, 0, null, 0, *needed);
    result := talloc_string(needed);
    CFStringGetBytes_(cf, range, CF_UTF8, 0, 0, result.data, needed, *needed);
    result.count = needed;
    return result;
}

valid_utf8 :: (s: string) -> bool {
    i := 0;
    while i < s.count {
        c := s[i];
        n := 0;
        if c < 0x80  n = 0;
        else if c & 0xE0 == 0xC0  n = 1;
        else if c & 0xF0 == 0xE0  n = 2;
        else if c & 0xF8 == 0xF0  n = 3;
        else return false;
        if i + n >= s.count && n > 0  return false;
        for 1..n  if s[i + it] & 0xC0 != 0x80  return false;
        i += n + 1;
    }
    return true;
}

stat_path :: (path: string, st: *stat_t) -> bool {
    return stat(temp_c_string(path), st) == 0;
}

#scope_export

OS_File :: struct {
    fd: s32 = -1;
}

os_error_string :: (code: u32 = 0) -> string {
    e := ifx code then cast(s32) code else cast(s32) errno();
    message := strerror_(e);
    if !message  return tprint("error %", e);
    return copy_temporary_string(to_string(message));
}

os_open_read :: (path: string, sequential := false) -> OS_File, bool {
    fd := open(temp_c_string(path), O_RDONLY | O_CLOEXEC);
    if fd >= 0 && sequential  fcntl(fd, F_RDAHEAD, 1);
    return .{fd}, fd >= 0;
}

os_open_read_write :: (path: string) -> OS_File, bool {
    fd := open(temp_c_string(path), O_RDWR | O_CLOEXEC);
    return .{fd}, fd >= 0;
}

os_close :: (f: *OS_File) {
    if f.fd >= 0  close(f.fd);
    f.fd = -1;
}

os_file_size :: (f: OS_File) -> s64 {
    st: stat_t;
    if fstat(f.fd, *st) != 0  return -1;
    return st.st_size;
}

// Positioned read; returns bytes read (short only at end of file), or -1.
os_read_at :: (f: OS_File, offset: s64, buffer: *void, count: s64) -> s64 {
    total: s64 = 0;
    while total < count {
        want := min(count - total, 1 << 30);
        got := pread(f.fd, cast(*u8) buffer + total, cast(u64) want, offset + total);
        if got < 0 {
            if errno() == EINTR  continue;
            return -1;
        }
        if got == 0  break;
        total += got;
    }
    return total;
}

os_write_at :: (f: OS_File, offset: s64, buffer: *void, count: s64) -> bool {
    total: s64 = 0;
    while total < count {
        want := min(count - total, 1 << 30);
        put := pwrite(f.fd, cast(*u8) buffer + total, cast(u64) want, offset + total);
        if put < 0 && errno() == EINTR  continue;
        if put <= 0  return false;
        total += put;
    }
    return true;
}

Path_Kind :: enum u8 { NONE; FILE; DIRECTORY; }

os_path_kind :: (path: string) -> Path_Kind, size: s64 {
    st: stat_t;
    if !stat_path(path, *st)  return .NONE, 0;
    if S_ISDIR(st.st_mode)  return .DIRECTORY, 0;
    return .FILE, st.st_size;
}

os_make_directory :: (path: string) -> bool {
    kind := os_path_kind(path);
    if kind == .DIRECTORY  return true;
    if kind == .FILE  return false;
    parent := path_parent(path);
    if parent.count && parent != path && os_path_kind(parent) == .NONE {
        if !os_make_directory(parent)  return false;
    }
    if mkdir(temp_c_string(path), 0x1ED /* 0755 */) == 0  return true;
    return os_path_kind(path) == .DIRECTORY;
}

os_remove_directory_if_empty :: (path: string) {
    rmdir(temp_c_string(path));
}

os_delete_file :: (path: string) -> bool { return unlink(temp_c_string(path)) == 0; }

// rename() replaces an existing file atomically on the same volume.
os_move_replace :: (from: string, to: string) -> bool {
    return rename(temp_c_string(from), temp_c_string(to)) == 0;
}

// Names (not paths) of the entries in a directory, without "." and "..".
os_list_directory :: (path: string, files_only := false) -> [] string, ok: bool {
    names: [..] string;
    names.allocator = temp;
    folder := ifx path.count then path else ".";
    dir := opendir(temp_c_string(folder));
    if !dir  return names, errno() == ENOENT;
    while true {
        entry := readdir(dir);
        if !entry  break;
        name := copy_temporary_string(to_string(entry.d_name.data, entry.d_namlen));
        if name == "." || name == ".."  continue;
        if files_only {
            is_dir := entry.d_type == .DIR;
            if entry.d_type == .UNKNOWN || entry.d_type == .LNK  is_dir = os_path_kind(path_combine(folder, name)) == .DIRECTORY;
            if is_dir  continue;
        }
        array_add(*names, name);
    }
    closedir(dir);
    return names, true;
}

os_directory_is_empty :: (path: string) -> bool {
    names, ok := os_list_directory(path);
    return ok && names.count == 0;
}

// `copied` gets the bytes copied so far by this call; `cancel` aborts the
// copy when it becomes nonzero.
Copy_Status :: struct {
    copied:   s64;    // written by the copy, read by anyone
    cancel:   *s32;
}

// An APFS clone first (instant, shares the blocks until either copy is
// written), else a copy in 8 MB pieces.
os_copy_file :: (from: string, to: string, status: *Copy_Status) -> bool, error: string {
    if os_path_kind(to) != .NONE  return false, "The file already exists";
    if clonefile_(temp_c_string(from), temp_c_string(to), 0) == 0 {
        _, size := os_path_kind(to);
        status.copied = size;
        return true, "";
    }
    src, ok := os_open_read(from, sequential = true);
    if !ok  return false, os_error_string();
    defer os_close(*src);
    fd := open(temp_c_string(to), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, cast(u16) 0x1A4 /* 0644 */);
    if fd < 0  return false, os_error_string();
    dst := OS_File.{fd};
    CHUNK :: 8 * 1024 * 1024;
    buffer := alloc(CHUNK);
    defer free(buffer);
    at: s64 = 0;
    error := "";
    while true {
        if status.cancel && status.cancel.* { error = "cancelled"; break; }
        got := os_read_at(src, at, buffer, CHUNK);
        if got < 0 { error = os_error_string(); break; }
        if got == 0  break;
        if !os_write_at(dst, at, buffer, got) { error = os_error_string(); break; }
        at += got;
        status.copied = at;
    }
    os_close(*dst);
    if error.count { os_delete_file(to); return false, error; }
    return true, "";
}

// A .cue's text: UTF-8 when it is valid UTF-8, else Shift-JIS (a cue made
// on a Japanese Windows), as Windows reads it in its ANSI code page.
os_ansi_to_utf8 :: (s: string) -> string {
    if !s.count || valid_utf8(s)  return s;
    result := cf_to_utf8(s, CF_DOS_JAPANESE);
    return ifx result.count then result else s;
}

// Shift-JIS (code page 932, the game's text) to UTF-8, in temporary storage.
sjis_to_utf8 :: (s: string) -> string {
    if !s.count  return s;
    return cf_to_utf8(s, CF_DOS_JAPANESE);
}

// argv is UTF-8 on macOS.
os_command_line_arguments :: () -> [] string {
    return get_command_line_arguments();
}

// The path of this executable, symbolic links resolved.
os_executable_path :: () -> string {
    buffer: [4096] u8;
    size: u32 = buffer.count;
    if _NSGetExecutablePath(buffer.data, *size) != 0  return "";
    resolved: [4096] u8;
    if realpath(buffer.data, resolved.data)  return copy_temporary_string(to_string(resolved.data));
    return copy_temporary_string(to_string(buffer.data));
}

// The folder holding this executable.
os_executable_folder :: () -> string {
    path := os_executable_path();
    if !path.count  return ".";
    return path_parent(path);
}

// Parent folder of a path ("/a/b.cue" -> "/a"), "" if none.
path_parent :: (path: string) -> string {
    p := trim_right(path, "/");
    if !p.count && path.count  return "/";
    i := p.count - 1;
    while i >= 0 && p[i] != #char "/"  i -= 1;
    if i < 0  return "";
    if i == 0  return "/";   // keep the root
    return slice(p, 0, i);
}

path_name :: (path: string) -> string {
    p := trim_right(path, "/");
    i := p.count - 1;
    while i >= 0 && p[i] != #char "/"  i -= 1;
    return slice(p, i + 1, p.count - i - 1);
}

path_combine :: (folder: string, name: string) -> string {
    if !folder.count  return copy_temporary_string(name);
    if folder[folder.count - 1] == #char "/"  return tprint("%1%2", folder, name);
    return tprint("%1/%2", folder, name);
}

// An absolute path with "." and ".." resolved, without touching the disk
// (as GetFullPathNameW does): the path may not exist yet.
path_absolute :: (path: string) -> string {
    if !path.count  return path;
    full := path;
    if path[0] == #char "~" && (path.count == 1 || path[1] == #char "/") {
        home := to_string(getenv("HOME"));
        full = tprint("%1%2", home, slice(path, 1, path.count - 1));
    } else if path[0] != #char "/" {
        cwd: [4096] u8;
        if !getcwd(cwd.data, cwd.count)  return path;
        full = path_combine(to_string(cwd.data), path);
    }
    parts: [..] string;
    parts.allocator = temp;
    for split(full, "/",, allocator = temp) {
        if it == "" || it == "."  continue;
        if it == ".." { if parts.count  parts.count -= 1; continue; }
        array_add(*parts, it);
    }
    if !parts.count  return "/";
    builder: String_Builder;
    builder.allocator = temp;
    for parts { append(*builder, "/"); append(*builder, it); }
    return builder_to_string(*builder,, allocator = temp);
}

// Where the app keeps its files (temporary storage, "" if unknown):
// SETTINGS for settings, notes and saves, LOCAL for what can be made again
// (the game's build, the Music and Pictures libraries), LOGS for logs.
// Callers add their own folder name. On macOS both SETTINGS and LOCAL are
// ~/Library/Application Support: Caches may be emptied by the system, and
// building the game again takes minutes.
App_Folder :: enum u8 { SETTINGS; LOCAL; LOGS; }

app_folder :: (kind: App_Folder) -> string {
    home_c := getenv("HOME");
    if !home_c  return "";
    home := to_string(home_c);
    if !home.count  return "";
    #if OS == .MACOS {
        if kind == .LOGS  return tprint("%/Library/Logs", home);
        return tprint("%/Library/Application Support", home);
    } else {
        if kind == .SETTINGS  return tprint("%/.config", home);
        return tprint("%/.local/share", home);
    }
}
