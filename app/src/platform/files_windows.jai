// File system access for the patch engine (Windows).
// Paths are UTF-8 in the program and become \\?\-prefixed wide strings
// here, so Japanese folder names and paths over 260 characters work.
// A Linux/macOS port provides the same procedures in files_posix.jai.

#scope_file
kernel32x :: #library,system "kernel32";

COPY_FILE_FAIL_IF_EXISTS   :: 0x1;
PROGRESS_CONTINUE          :: 0;
PROGRESS_CANCEL            :: 1;
MOVEFILE_REPLACE_EXISTING  :: 0x1;
MOVEFILE_COPY_ALLOWED      :: 0x2;
MOVEFILE_WRITE_THROUGH     :: 0x8;
FILE_FLAG_SEQUENTIAL_SCAN_ :: 0x08000000;
INVALID_FILE_ATTRIBUTES_   :: 0xFFFFFFFF;
ERROR_REQUEST_ABORTED      :: 1235;
ERROR_FILE_NOT_FOUND       :: 2;
ERROR_PATH_NOT_FOUND       :: 3;

Copy_Progress_Routine :: #type (total_size: s64, transferred: s64, stream_size: s64, stream_transferred: s64,
                                stream_number: u32, reason: u32, source: HANDLE, dest: HANDLE, data: *void) -> u32 #c_call;

CopyFileExW :: (existing: *u16, new: *u16, progress: Copy_Progress_Routine, data: *void, cancel: *s32, flags: u32) -> BOOL #foreign kernel32x;
MoveFileExW :: (existing: *u16, new: *u16, flags: u32) -> BOOL #foreign kernel32x;
GetFileAttributesExW :: (name: *u16, level: s32, info: *WIN32_FILE_ATTRIBUTE_DATA) -> BOOL #foreign kernel32x;
ReadFile_ :: (file: HANDLE, buffer: *void, to_read: u32, did_read: *u32, overlapped: *OVERLAPPED) -> BOOL #foreign kernel32x "ReadFile";
shell32x :: #library,system "shell32";
GetCommandLineW :: () -> *u16 #foreign kernel32x;
CommandLineToArgvW :: (command_line: *u16, count: *s32) -> **u16 #foreign shell32x;
WriteFile_ ::(file: HANDLE, buffer: *void, to_write: u32, written: *u32, overlapped: *OVERLAPPED) -> BOOL #foreign kernel32x "WriteFile";

WIN32_FILE_ATTRIBUTE_DATA :: struct {
    attributes: u32;
    creation:   FILETIME;
    access:     FILETIME;
    write:      FILETIME;
    size_high:  u32;
    size_low:   u32;
}

#scope_export

OS_File :: struct {
    handle: HANDLE = INVALID_HANDLE_VALUE;
}

// UTF-8 path -> zero-terminated wide path usable beyond MAX_PATH.
wide_path :: (path: string) -> *u16 {
    p := copy_temporary_string(path);
    for i: 0..p.count - 1  if p[i] == #char "/"  p[i] = #char "\\";
    if !p.count || begins_with(p, "\\\\?\\")  return utf8_to_wide(p,, allocator = temp);
    full := path_absolute(p);
    if begins_with(full, "\\\\")  full = tprint("\\\\?\\UNC\\%", slice(full, 2, full.count - 2));
    else                         full = tprint("\\\\?\\%", full);
    return utf8_to_wide(full,, allocator = temp);
}

os_error_string :: (code: u32 = 0) -> string {
    if code == 0  code = cast(u32) GetLastError();
    buffer: *u16;
    n := FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
                        null, code, 0, *buffer, 0, null);
    if n <= 0 || !buffer  return tprint("Windows error %", code);
    s := wide_to_utf8(buffer, n,, allocator = temp);
    LocalFree(buffer);
    while s.count && (s[s.count - 1] == #char "\n" || s[s.count - 1] == #char "\r" || s[s.count - 1] == #char ".")  s.count -= 1;
    return s;
}

os_open_read :: (path: string, sequential := false) -> OS_File, bool {
    flags: u32 = ifx sequential then cast(u32) FILE_FLAG_SEQUENTIAL_SCAN_ else 0;
    h := CreateFileW(wide_path(path), FILE_GENERIC_READ, FILE_SHARE_READ, null, OPEN_EXISTING, flags, null);
    return .{h}, h != INVALID_HANDLE_VALUE;
}

os_open_read_write :: (path: string) -> OS_File, bool {
    h := CreateFileW(wide_path(path), FILE_GENERIC_READ | FILE_GENERIC_WRITE, 0, null, OPEN_EXISTING, 0, null);
    return .{h}, h != INVALID_HANDLE_VALUE;
}

os_close :: (f: *OS_File) {
    if f.handle != INVALID_HANDLE_VALUE  CloseHandle(f.handle);
    f.handle = INVALID_HANDLE_VALUE;
}

os_file_size :: (f: OS_File) -> s64 {
    size: LARGE_INTEGER;
    if !GetFileSizeEx(f.handle, *size)  return -1;
    return size.QuadPart;
}

// Positioned read; returns bytes read (short only at end of file), or -1.
os_read_at :: (f: OS_File, offset: s64, buffer: *void, count: s64) -> s64 {
    total: s64 = 0;
    while total < count {
        o: OVERLAPPED;
        o.Offset64 = cast(u64) (offset + total);
        want := cast(u32) min(count - total, 1 << 30);
        got: u32;
        if !ReadFile_(f.handle, cast(*u8) buffer + total, want, *got, *o) {
            if GetLastError() == 38 /* ERROR_HANDLE_EOF */  break;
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
        o: OVERLAPPED;
        o.Offset64 = cast(u64) (offset + total);
        want := cast(u32) min(count - total, 1 << 30);
        put: u32;
        if !WriteFile_(f.handle, cast(*u8) buffer + total, want, *put, *o) || put == 0  return false;
        total += put;
    }
    return true;
}

Path_Kind :: enum u8 { NONE; FILE; DIRECTORY; }

os_path_kind :: (path: string) -> Path_Kind, size: s64 {
    info: WIN32_FILE_ATTRIBUTE_DATA;
    if !GetFileAttributesExW(wide_path(path), 0, *info)  return .NONE, 0;
    if info.attributes & FILE_ATTRIBUTE_DIRECTORY  return .DIRECTORY, 0;
    return .FILE, (cast(s64) info.size_high << 32) | info.size_low;
}

os_make_directory :: (path: string) -> bool {
    kind := os_path_kind(path);
    if kind == .DIRECTORY  return true;
    if kind == .FILE  return false;
    parent := path_parent(path);
    if parent.count && parent != path && os_path_kind(parent) == .NONE {
        if !os_make_directory(parent)  return false;
    }
    if CreateDirectoryW(wide_path(path), null)  return true;
    return os_path_kind(path) == .DIRECTORY;
}

os_remove_directory_if_empty :: (path: string) {
    RemoveDirectoryW(wide_path(path));
}

os_delete_file :: (path: string) -> bool { return DeleteFileW(wide_path(path)) != 0; }

os_move_replace :: (from: string, to: string) -> bool {
    return MoveFileExW(wide_path(from), wide_path(to), MOVEFILE_REPLACE_EXISTING) != 0;
}

// Names (not paths) of the entries in a directory, without "." and "..".
os_list_directory :: (path: string, files_only := false) -> [] string, ok: bool {
    names: [..] string;
    names.allocator = temp;
    pattern := tprint("%\\*", trim_right(path, "\\/"));
    data: WIN32_FIND_DATAW;
    h := FindFirstFileW(wide_path(pattern), *data);
    if h == INVALID_HANDLE_VALUE  return names, GetLastError() == ERROR_FILE_NOT_FOUND;
    while true {
        name := wide_to_utf8(data.cFileName.data,, allocator = temp);
        is_dir := (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
        if name != "." && name != ".." && !(files_only && is_dir)  array_add(*names, name);
        if !FindNextFileW(h, *data)  break;
    }
    FindClose(h);
    return names, true;
}

os_directory_is_empty :: (path: string) -> bool {
    names, ok := os_list_directory(path);
    return ok && names.count == 0;
}

// Copies with the OS's own fast path. `progress` gets the bytes copied so
// far by this call; `cancel` aborts the copy when it becomes nonzero.
Copy_Status :: struct {
    copied:   s64;    // written by the copy, read by anyone
    cancel:   *s32;
}

os_copy_file :: (from: string, to: string, status: *Copy_Status) -> bool, error: string {
    routine :: (total_size: s64, transferred: s64, stream_size: s64, stream_transferred: s64,
                stream_number: u32, reason: u32, source: HANDLE, dest: HANDLE, data: *void) -> u32 #c_call {
        s := cast(*Copy_Status) data;
        s.copied = transferred;
        if s.cancel && s.cancel.*  return PROGRESS_CANCEL;
        return PROGRESS_CONTINUE;
    }
    if CopyFileExW(wide_path(from), wide_path(to), routine, status, status.cancel, 0)  return true, "";
    code := cast(u32) GetLastError();
    if code == ERROR_REQUEST_ABORTED  return false, "cancelled";
    return false, os_error_string(code);
}

// Text in the system's ANSI code page (Shift-JIS on a Japanese Windows) to UTF-8.
os_ansi_to_utf8 :: (s: string) -> string {
    if !s.count  return s;
    n := MultiByteToWideChar(0 /* CP_ACP */, 0, s.data, cast(s32) s.count, null, 0);
    if n <= 0  return s;
    w := cast(*u16) talloc((n + 1) * size_of(u16));
    MultiByteToWideChar(0, 0, s.data, cast(s32) s.count, w, n);
    return wide_to_utf8(w, n,, allocator = temp);
}

// Shift-JIS (code page 932, the game's text) to UTF-8, in temporary storage.
sjis_to_utf8 :: (s: string) -> string {
    if !s.count  return s;
    n := MultiByteToWideChar(932, 0, s.data, cast(s32) s.count, null, 0);
    if n <= 0  return "";
    w := cast(*u16) talloc((n + 1) * size_of(u16));
    MultiByteToWideChar(932, 0, s.data, cast(s32) s.count, w, n);
    return wide_to_utf8(w, n,, allocator = temp);
}

// The command line as UTF-8 (the C runtime's argv is in the ANSI code page,
// which loses Japanese folder names on most systems).
os_command_line_arguments :: () -> [] string {
    count: s32;
    argv := CommandLineToArgvW(GetCommandLineW(), *count);
    if !argv  return get_command_line_arguments();
    result := NewArray(count, string);
    for i: 0..count - 1  result[i] = wide_to_utf8(argv[i]);
    LocalFree(argv);
    return result;
}

// The folder holding this executable.
os_executable_folder :: () -> string {
    buffer: [32768] u16;
    n := GetModuleFileNameW(null, buffer.data, buffer.count);
    if n <= 0  return ".";
    return path_parent(wide_to_utf8(buffer.data, n,, allocator = temp));
}

// Parent folder of a path ("C:\a\b.cue" -> "C:\a"), "" if none.
path_parent :: (path: string) -> string {
    p := trim_right(path, "\\/");
    i := p.count - 1;
    while i >= 0 && p[i] != #char "\\" && p[i] != #char "/"  i -= 1;
    if i < 0  return "";
    if i == 2 && p[1] == #char ":"  return slice(p, 0, 3);   // keep "C:\"
    return slice(p, 0, i);
}

path_name :: (path: string) -> string {
    p := trim_right(path, "\\/");
    i := p.count - 1;
    while i >= 0 && p[i] != #char "\\" && p[i] != #char "/"  i -= 1;
    return slice(p, i + 1, p.count - i - 1);
}

path_combine :: (folder: string, name: string) -> string {
    if !folder.count  return copy_temporary_string(name);
    last := folder[folder.count - 1];
    if last == #char "\\" || last == #char "/"  return tprint("%1%2", folder, name);
    return tprint("%1\\%2", folder, name);
}

path_absolute :: (path: string) -> string {
    w := utf8_to_wide(path,, allocator = temp);
    needed := GetFullPathNameW(w, 0, null, null);
    if needed == 0  return path;
    buffer := cast(*u16) talloc(needed * size_of(u16));
    got := GetFullPathNameW(w, needed, buffer, null);
    if got == 0  return path;
    return wide_to_utf8(buffer, cast(s32) got,, allocator = temp);
}

// Where the app keeps its files (temporary storage, "" if unknown):
// SETTINGS for settings, notes and saves (%APPDATA%), LOCAL for what can be
// made again (%LOCALAPPDATA%: the game's build, the Music and Pictures
// libraries), LOGS for logs. Callers add their own folder name.
App_Folder :: enum u8 { SETTINGS; LOCAL; LOGS; }

app_folder :: (kind: App_Folder) -> string {
    name := ifx kind == .SETTINGS then "APPDATA" else "LOCALAPPDATA";
    value := _wgetenv(cast(*s16) utf8_to_wide(name,, temp));
    if !value  return "";
    return wide_to_utf8(cast(*u16) value,, temp);
}
