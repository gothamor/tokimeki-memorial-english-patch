// Running the build tools (clang, lld) and the game's own process.
//
// Process's run_command opens a console window for every console program
// a GUI program starts (the launcher is one: a build would flash a window
// per clang). run_tool starts them with CREATE_NO_WINDOW, at below-normal
// priority so the PC stays responsive while every core compiles, collects
// their output (stdout and stderr together), and stops them when asked to
// cancel. Every tool is in one job object that kills it if this process
// ends, so closing the launcher mid-build leaves no clang behind.

#scope_file
tool_job: HANDLE;

kill_with_this_process :: (process: HANDLE) {
    if !tool_job {
        job := CreateJobObjectA(null, null);
        if !job  return;
        info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION;
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(job, .ExtendedLimitInformation, *info, size_of(type_of(info)));
        if !compare_and_swap(*tool_job, null, job)  CloseHandle(job);   // another thread was first
    }
    AssignProcessToJobObject(tool_job, process);
}

drain_pipe :: (pipe: HANDLE, b: *String_Builder) {
    buffer: [4096] u8;
    while true {
        available: u32;
        if !PeekNamedPipe(pipe, null, 0, null, *available, null) || !available  return;
        read: u32;
        if !ReadFile(pipe, buffer.data, xx min(available, buffer.count), *read) || !read  return;
        append(b, buffer.data, read);
    }
}
#scope_export

// Runs a tool and waits for it. `cancel` (set by another thread) stops it.
// The output is in temporary storage.
run_tool :: (args: [] string, cancel: *s32 = null) -> ok: bool, output: string, cancelled: bool {
    if cancel && cancel.*  return false, "", true;
    sa: SECURITY_ATTRIBUTES;
    sa.nLength = size_of(SECURITY_ATTRIBUTES);
    sa.bInheritHandle = 1;
    read_end, write_end: HANDLE;
    if !CreatePipe(*read_end, *write_end, *sa, 0)  return false, tprint("Couldn't create a pipe: %", os_error_string()), false;
    defer CloseHandle(read_end);
    SetHandleInformation(read_end, HANDLE_FLAG_INHERIT, 0);

    si: STARTUPINFOW;
    si.cb = size_of(STARTUPINFOW);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = write_end;
    si.hStdError = write_end;
    pi: PROCESS_INFORMATION;
    command := get_quoted_command_string(args,, temp);
    flags := Creation_Flags.CREATE_NO_WINDOW | .BELOW_NORMAL_PRIORITY_CLASS | .CREATE_SUSPENDED;
    started := CreateProcessW(null, utf8_to_wide(command,, temp), null, null, 1, flags, null, null, *si, *pi);
    CloseHandle(write_end);   // only the child writes now: reads see the end when it exits
    if !started  return false, tprint("Couldn't start %: %", args[0], os_error_string()), false;
    defer { CloseHandle(pi.hThread); CloseHandle(pi.hProcess); }
    kill_with_this_process(pi.hProcess);
    ResumeThread(pi.hThread);

    b: String_Builder;
    b.allocator = temp;
    cancelled := false;
    while true {
        drain_pipe(read_end, *b);
        if WaitForSingleObject(pi.hProcess, 30) == WAIT_OBJECT_0  break;
        if cancel && cancel.* && !cancelled {
            TerminateProcess(pi.hProcess, 1);
            cancelled = true;
        }
    }
    drain_pipe(read_end, *b);
    code: u32;
    GetExitCodeProcess(pi.hProcess, *code);
    return !cancelled && code == 0, builder_to_string(*b,, temp), cancelled;
}

// This program's own path (the launcher starts itself to play).
own_exe_path :: () -> string {
    buffer: [1024] u16;
    n := GetModuleFileNameW(null, buffer.data, buffer.count);
    if n <= 0 || n >= buffer.count  return "";
    return wide_to_utf8(buffer.data, n,, temp);
}

Process_Handle :: HANDLE;

// Starts a program that lives on after this one (the game, from the
// launcher), its output (crash reports) going to `log_path`. Returns the
// process handle; wait_process waits for it and closes it.
start_detached :: (args: [] string, log_path: string) -> Process_Handle, error: string {
    sa: SECURITY_ATTRIBUTES;
    sa.nLength = size_of(SECURITY_ATTRIBUTES);
    sa.bInheritHandle = 1;
    log := CreateFileW(utf8_to_wide(log_path,, temp), GENERIC_WRITE, FILE_SHARE_READ, *sa, CREATE_ALWAYS, 0, null);
    si: STARTUPINFOW;
    si.cb = size_of(STARTUPINFOW);
    if log != INVALID_HANDLE_VALUE {
        si.dwFlags = STARTF_USESTDHANDLES;
        si.hStdOutput = log;
        si.hStdError = log;
    }
    pi: PROCESS_INFORMATION;
    command := get_quoted_command_string(args,, temp);
    ok := CreateProcessW(null, utf8_to_wide(command,, temp), null, null, 1, 0, null, null, *si, *pi);
    if log != INVALID_HANDLE_VALUE  CloseHandle(log);
    if !ok  return null, tprint("Couldn't start the game: %", os_error_string());
    CloseHandle(pi.hThread);
    return pi.hProcess, "";
}

// Waits for a process start_detached started, and closes it: its exit code.
wait_process :: (process: Process_Handle) -> u32 {
    code: u32;
    WaitForSingleObject(process, INFINITE);
    GetExitCodeProcess(process, *code);
    CloseHandle(process);
    return code;
}
