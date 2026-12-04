// File system access for the patch engine on macOS and Linux. The same
// procedures as files_windows.jai: paths are UTF-8, which is what the system
// takes, so nothing is converted.
// Needs #import "POSIX" in the program that loads it.

#scope_file
libc_files :: #library,system "libc";

strerror_ :: (errnum: s32) -> *u8 #foreign libc_files "strerror";

#if OS == .MACOS {
corefoundation_files :: #library,system "CoreFoundation";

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

// Shift-JIS as Windows decodes it (code page 932).
decode_cp932 :: (s: string) -> string { return cf_to_utf8(s, CF_DOS_JAPANESE); }

} else #if OS == .LINUX {

// glibc's converters (gconv): CP932 is Microsoft's Shift-JIS, the code page
// Windows decodes the game's text with (plain SHIFT_JIS differs in a few
// symbols: ～, ∥, －).
iconv_open_ :: (to: *u8, from: *u8) -> *void #foreign libc_files "iconv_open";
iconv_ :: (cd: *void, in: **u8, in_left: *u64, out: **u8, out_left: *u64) -> u64 #foreign libc_files "iconv";
iconv_close_ :: (cd: *void) -> s32 #foreign libc_files "iconv_close";

// Text in code page 932 to UTF-8, "" when it doesn't decode (or the
// system has no CP932 converter).
decode_cp932 :: (s: string) -> string {
    cd := iconv_open_("UTF-8", "CP932");
    if cd == cast(*void) -1  return "";
    defer iconv_close_(cd);
    result := talloc_string(s.count * 3 + 4);   // a CP932 character is 1-2 bytes, at most 3 in UTF-8
    in := s.data;
    in_left := cast(u64) s.count;
    out := result.data;
    out_left := cast(u64) result.count;
    if iconv_(cd, *in, *in_left, *out, *out_left) == 0xFFFF_FFFF_FFFF_FFFF  return "";
    result.count -= cast(s64) out_left;
    return result;
}

} else {
    #assert false "files_posix.jai: macOS or Linux only";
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
    if fd >= 0 && sequential {
        #if OS == .MACOS  fcntl(fd, F_RDAHEAD, 1);
        else              posix_fadvise(fd, 0, 0, POSIX_FADV_SEQUENTIAL);
    }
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

// rename() replaces an existing file atomically on the same volume. The
// file's data is flushed first, so a power cut can't leave the new name
// pointing at an empty file (Windows does the same with
// MOVEFILE_WRITE_THROUGH: memcard.jai saves the memory cards this way).
os_move_replace :: (from: string, to: string) -> bool {
    from_c := temp_c_string(from);
    fd := open(from_c, O_RDONLY | O_CLOEXEC);
    if fd >= 0 { fsync(fd); close(fd); }
    return rename(from_c, temp_c_string(to)) == 0;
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
        #if OS == .MACOS  name := copy_temporary_string(to_string(entry.d_name.data, entry.d_namlen));
        else              name := copy_temporary_string(to_string(entry.d_name.data));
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

// macOS: an APFS clone first (instant, shares the blocks until either copy
// is written). Linux: a reflink (FICLONE: Btrfs, XFS) first, else
// copy_file_range in 8 MB pieces (the kernel copies, and may share blocks
// itself). Then the plain copy in 8 MB pieces.
os_copy_file :: (from: string, to: string, status: *Copy_Status) -> bool, error: string {
    if os_path_kind(to) != .NONE  return false, "The file already exists";
    #if OS == .MACOS {
        if clonefile_(temp_c_string(from), temp_c_string(to), 0) == 0 {
            _, size := os_path_kind(to);
            status.copied = size;
            return true, "";
        }
    }
    src, ok := os_open_read(from, sequential = true);
    if !ok  return false, os_error_string();
    defer os_close(*src);
    fd := open(temp_c_string(to), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, cast(u32) 0x1A4 /* 0644 */);
    if fd < 0  return false, os_error_string();
    dst := OS_File.{fd};
    CHUNK :: 8 * 1024 * 1024;
    at: s64 = 0;
    error := "";
    #if OS == .LINUX {
        FICLONE :: 0x40049409;   // _IOW(0x94, 9, int)
        if ioctl(dst.fd, FICLONE, src.fd) == 0 {
            status.copied = os_file_size(dst);
            os_close(*dst);
            return true, "";
        }
        // In the kernel's own pieces; any failure before the first byte
        // (an old kernel, a file system that can't) falls back to the copy.
        while true {
            if status.cancel && status.cancel.* { error = "cancelled"; break; }
            in_at := at;
            out_at := at;
            got := copy_file_range(src.fd, *in_at, dst.fd, *out_at, CHUNK, 0);
            if got < 0 {
                if errno() == EINTR  continue;
                if at == 0  break;   // to the plain copy
                error = os_error_string();
                break;
            }
            if got == 0 {
                os_close(*dst);
                return true, "";
            }
            at += got;
            status.copied = at;
        }
        if error.count { os_close(*dst); os_delete_file(to); return false, error; }
        at = 0;
    }
    buffer := alloc(CHUNK);
    defer free(buffer);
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
    result := decode_cp932(s);
    return ifx result.count then result else s;
}

// Shift-JIS (code page 932, the game's text) to UTF-8, in temporary storage.
sjis_to_utf8 :: (s: string) -> string {
    if !s.count  return s;
    return decode_cp932(s);
}

// argv is UTF-8 on macOS, and in every UTF-8 locale on Linux.
os_command_line_arguments :: () -> [] string {
    return get_command_line_arguments();
}

// The path of this executable, symbolic links resolved.
os_executable_path :: () -> string {
    buffer: [4096] u8;
    #if OS == .MACOS {
        size: u32 = buffer.count;
        if _NSGetExecutablePath(buffer.data, *size) != 0  return "";
    } else {
        n := readlink("/proc/self/exe", buffer.data, buffer.count - 1);
        if n <= 0  return "";
        buffer[n] = 0;
        return copy_temporary_string(to_string(buffer.data, n));   // already resolved
    }
    resolved: [4096] u8;
    if realpath(buffer.data, resolved.data)  return copy_temporary_string(to_string(resolved.data));
    return copy_temporary_string(to_string(buffer.data));
}

// The folder holding this executable. From an AppImage, the folder holding
// the .AppImage file (the runtime sets APPIMAGE to its path): the executable
// itself is inside the AppImage's read-only mount, which is no place to look
// for the player's disc (scan.jai) or a bundle beside it (patch.jai).
os_executable_folder :: () -> string {
    #if OS == .LINUX {
        appimage := getenv("APPIMAGE");
        if appimage && appimage[0] == #char "/"  return path_parent(copy_temporary_string(to_string(appimage)));
    }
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
// building the game again takes minutes. On Linux both are $XDG_DATA_HOME
// (~/.local/share), not ~/.config, because SETTINGS also holds the saves
// and notes; LOGS is $XDG_STATE_HOME (~/.local/state).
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
        // An XDG variable counts only when it's an absolute path (the spec).
        xdg :: (name: *u8, fallback: string, home: string) -> string {
            v := getenv(name);
            if v && v[0] == #char "/"  return copy_temporary_string(to_string(v));
            return tprint("%/%", home, fallback);
        }
        if kind == .LOGS  return xdg("XDG_STATE_HOME", ".local/state", home);
        return xdg("XDG_DATA_HOME", ".local/share", home);
    }
}
