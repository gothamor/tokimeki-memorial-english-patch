// Running the build tools (clang) and the game's own process on macOS and
// Linux: the same procedures as process_windows.jai, with posix_spawn. A
// tool runs in its own process group, so cancelling stops it and anything
// it started. (Windows also kills the tools when the launcher quits,
// through a job object; macOS and Linux have nothing like it, so a launcher
// that crashes mid-build can leave a compiler running until it finishes.)
//
// No descriptor but the ones given leaks into a child: macOS's
// POSIX_SPAWN_CLOEXEC_DEFAULT, glibc's addclosefrom_np (2.34). It matters:
// the compile jobs run in parallel, and a sibling holding another job's
// pipe open would keep that job's read from ever seeing the end.

Process_Handle :: s32;   // a pid; 0 = none

// Runs a tool and waits for it. `cancel` (set by another thread) stops it.
// The output (stdout and stderr together) is in temporary storage.
run_tool :: (args: [] string, cancel: *s32 = null) -> ok: bool, output: string, cancelled: bool {
    if cancel && cancel.*  return false, "", true;
    fds: [2] s32;
    #if OS == .LINUX  made := pipe2(*fds, O_CLOEXEC);   // (the child gets its end through dup2, which clears the flag)
    else              made := pipe(*fds);
    if made != 0  return false, tprint("Couldn't create a pipe: %", os_error_string()), false;
    read_end, write_end := fds[0], fds[1];
    defer close(read_end);
    fcntl(read_end, F_SETFL, O_NONBLOCK);

    actions: Spawn_Actions;
    posix_spawn_file_actions_init(*actions);
    defer posix_spawn_file_actions_destroy(*actions);
    posix_spawn_file_actions_adddup2(*actions, write_end, 1);
    posix_spawn_file_actions_adddup2(*actions, write_end, 2);
    #if OS == .LINUX  posix_spawn_file_actions_addclosefrom_np(*actions, 3);
    attr: Spawn_Attr;
    posix_spawnattr_init(*attr);
    defer posix_spawnattr_destroy(*attr);
    posix_spawnattr_setflags(*attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawnattr_setpgroup(*attr, 0);   // its own group

    pid: s32;
    result := spawn(*pid, args, *actions, *attr);
    close(write_end);   // only the child writes now: reads see the end when it exits
    if result != 0  return false, tprint("Couldn't start %: %", args[0], to_string(strerror_p(result))), false;

    b: String_Builder;
    b.allocator = temp;
    cancelled := false;
    status: s32;
    while true {
        drain(read_end, *b);
        done := waitpid(pid, *status, WNOHANG_);
        if done == pid  break;
        if done < 0 && errno() != EINTR  break;
        if cancel && cancel.* && !cancelled {
            kill(-pid, SIGTERM_);
            cancelled = true;
        }
        usleep(10_000);
    }
    drain(read_end, *b);
    return !cancelled && exit_code_of(status) == 0, builder_to_string(*b,, temp), cancelled;
}

// This program's own path (the launcher starts itself to play).
own_exe_path :: () -> string { return os_executable_path(); }

// Starts a program that lives on after this one (the game, from the
// launcher), its output (crash reports) going to `log_path` ("": nowhere).
// Returns its pid; wait_process waits for it. The log's folder is made
// first: posix_spawn fails as a whole ("No such file or directory") when
// it can't open the file, and ~/Library/Logs/TokimekiNative doesn't exist
// until something makes it.
start_detached :: (args: [] string, log_path: string) -> Process_Handle, error: string {
    actions: Spawn_Actions;
    posix_spawn_file_actions_init(*actions);
    defer posix_spawn_file_actions_destroy(*actions);
    log := ifx log_path.count then log_path else "/dev/null";
    folder := path_parent(log);
    if folder.count && !os_make_directory(folder)  return 0, tprint("Couldn't create %: %", folder, os_error_string());
    log_c := to_c_string(log,, temp);
    posix_spawn_file_actions_addopen(*actions, 1, log_c, O_WRONLY | O_CREAT | O_TRUNC, 0x1A4 /* 0644 */);
    posix_spawn_file_actions_adddup2(*actions, 1, 2);
    #if OS == .LINUX  posix_spawn_file_actions_addclosefrom_np(*actions, 3);
    attr: Spawn_Attr;
    posix_spawnattr_init(*attr);
    defer posix_spawnattr_destroy(*attr);
    posix_spawnattr_setflags(*attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    pid: s32;
    result := spawn(*pid, args, *actions, *attr);
    if result != 0  return 0, tprint("Couldn't start the game: %", to_string(strerror_p(result)));
    return pid, "";
}

// Waits for a process start_detached started; its exit code (128 + the
// signal if one ended it).
wait_process :: (process: Process_Handle) -> u32 {
    status: s32;
    while waitpid(process, *status, 0) < 0 {
        if errno() != EINTR  return 1;
    }
    return exit_code_of(status);
}

#scope_file

#if OS == .MACOS {
    libsystem_p :: #library,system "libSystem";
    Spawn_Actions :: *void;   // opaque pointers that init fills
    Spawn_Attr    :: *void;
    Mode_T        :: u16;
    _NSGetEnviron :: () -> ***u8 #foreign libsystem_p;
    environment :: () -> **u8 { return _NSGetEnviron().*; }
    POSIX_SPAWN_CLOEXEC_DEFAULT :: 0x4000;
} else {
    libsystem_p :: #library,system "libc";
    // glibc's structs, filled in place (posix_spawn_file_actions_t is 80
    // bytes, posix_spawnattr_t 336).
    Spawn_Actions :: struct { bytes: [10] u64; }
    Spawn_Attr    :: struct { bytes: [42] u64; }
    Mode_T        :: u32;
    environment :: () -> **u8 { return environ; }
    POSIX_SPAWN_CLOEXEC_DEFAULT :: 0;   // (addclosefrom_np instead)
    posix_spawn_file_actions_addclosefrom_np :: (actions: *Spawn_Actions, from: s32) -> s32 #foreign libsystem_p;
}
posix_spawnp :: (pid: *s32, file: *u8, actions: *Spawn_Actions, attr: *Spawn_Attr, argv: **u8, envp: **u8) -> s32 #foreign libsystem_p;
posix_spawn_file_actions_init    :: (actions: *Spawn_Actions) -> s32 #foreign libsystem_p;
posix_spawn_file_actions_destroy :: (actions: *Spawn_Actions) -> s32 #foreign libsystem_p;
posix_spawn_file_actions_adddup2 :: (actions: *Spawn_Actions, fd: s32, new_fd: s32) -> s32 #foreign libsystem_p;
posix_spawn_file_actions_addopen :: (actions: *Spawn_Actions, fd: s32, path: *u8, flags: s32, mode: Mode_T) -> s32 #foreign libsystem_p;
posix_spawnattr_init     :: (attr: *Spawn_Attr) -> s32 #foreign libsystem_p;
posix_spawnattr_destroy  :: (attr: *Spawn_Attr) -> s32 #foreign libsystem_p;
posix_spawnattr_setflags :: (attr: *Spawn_Attr, flags: s16) -> s32 #foreign libsystem_p;
posix_spawnattr_setpgroup :: (attr: *Spawn_Attr, group: s32) -> s32 #foreign libsystem_p;
strerror_p :: (code: s32) -> *u8 #foreign libsystem_p "strerror";

POSIX_SPAWN_SETPGROUP       :: 0x0002;
WNOHANG_ :: 1;
SIGTERM_ :: 15;

spawn :: (pid: *s32, args: [] string, actions: *Spawn_Actions, attr: *Spawn_Attr) -> s32 {
    argv := NewArray(args.count + 1, *u8,, temp);
    for args  argv[it_index] = to_c_string(it,, temp);
    argv[args.count] = null;
    return posix_spawnp(pid, argv[0], actions, attr, argv.data, environment());
}

drain :: (fd: s32, b: *String_Builder) {
    buffer: [4096] u8;
    while true {
        n := read(fd, buffer.data, buffer.count);
        if n <= 0  return;
        append(b, buffer.data, n);
    }
}

exit_code_of :: (status: s32) -> u32 {
    if (status & 0x7F) == 0  return cast(u32) ((status >> 8) & 0xFF);   // exited
    return cast(u32) (128 + (status & 0x7F));                          // a signal
}
