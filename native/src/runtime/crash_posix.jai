// Crash and stall reports on macOS and Linux: runtime.jai's Windows
// versions, with signals (and Mach thread states on macOS). Development
// aids: they say where the code was, as offsets into game.dylib/game.so and
// the runtime's own executable, for
//   atos -o game.dylib -l 0 0xOFFSET      (or llvm-symbolizer --obj=...)
//   llvm-symbolizer --obj=game.so 0xOFFSET   (Linux; or addr2line -e)
//
// A crash: SIGSEGV, SIGBUS, SIGILL, SIGFPE or SIGTRAP, on any thread. The
// handler runs on an alternate stack (a stack overflow leaves none), writes
// with write(2) only (no allocation, no context), walks the frame pointers
// (both macOS ABIs keep them) and ends the process with code 5, as on
// Windows. The alternate stack is per thread: the game thread sets its own
// (crash_thread_setup), the window thread gets one in install_crash_report.
//
// A stall: the game thread is suspended, its registers read with
// thread_get_state, its frames walked, and it's resumed. Linux has no
// thread_suspend: the game thread gets SIGUSR2, and its handler walks its
// own frames (the thread is stopped in the handler meanwhile) while the
// reporting thread waits.

crash_thread_setup :: () #c_call {
    size :: 256 * 1024;
    ss: stack_t;
    ss.ss_sp = malloc(size);
    ss.ss_size = size;
    if ss.ss_sp  sigaltstack(*ss, null);
}

install_crash_report :: () {
    if crash_installed  return;
    crash_installed = true;
    crash_thread_setup();
    handler :: (sig: s32, info: *siginfo_t, uc: *void) #c_call {
        if crash_reporting  _exit(5);
        crash_reporting = 1;
        regs := registers_of(cast(*ucontext_t) uc);
        pc, sp, fp := regs.pc, regs.sp, regs.fp;
        bounds := stack_bounds();
        low, top := bounds.low, bounds.top;
        on_game := sp <= runtime.stack_top && sp > runtime.stack_top - GAME_STACK;
        crash_out("\n== Crash (signal "); crash_num(cast(u64) sig, 10); crash_out(") at "); crash_where(pc);
        crash_out(" (frame "); crash_num(runtime.libetc.vblanks, 10);
        if on_game { crash_out(", game thread, stack depth "); crash_num((runtime.stack_top - sp) / 1024, 10); crash_out(" KB"); }
        else crash_out(", another thread");
        crash_out("), reading/writing "); crash_num(fault_address(info), 16); crash_out("\n");
        walk_frames(fp, low, top);
        t := *runtime.tk;
        crash_out("   v0 "); crash_num(t.r[2], 16); crash_out(" a0 "); crash_num(t.r[4], 16); crash_out(" a1 "); crash_num(t.r[5], 16);
        crash_out(" sp "); crash_num(t.r[29], 16); crash_out(" ra "); crash_num(t.r[31], 16); crash_out("\n");
        _exit(5);
    }
    sa: sigaction_t;
    sa.sa_sigaction = handler;
    sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
    for sig: s32.[SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP]  sigaction(sig, *sa, null);
}

// Where the game thread is when no frame has passed for 5 s.
report_stall :: (thread: HANDLE) {
    #if OS == .LINUX {
        t, ok := thread_pthread(thread);
        if !ok { print("Couldn't find the game thread\n"); return; }
        if !stall_installed {
            stall_installed = true;
            handler :: (sig: s32, info: *siginfo_t, uc: *void) #c_call {
                regs := registers_of(cast(*ucontext_t) uc);
                crash_out("\n== No frame for 5 s (frame "); crash_num(runtime.libetc.vblanks, 10); crash_out("). Game thread at ");
                crash_where(regs.pc);
                crash_out("; return addresses:\n");
                walk_frames(regs.fp, runtime.stack_top - GAME_STACK, runtime.stack_top + 4096);
                atomic_swap(*stall_done, 1);
            }
            sa: sigaction_t;
            sa.sa_sigaction = handler;
            sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
            sigaction(SIGUSR2, *sa, null);
        }
        atomic_swap(*stall_done, 0);
        if pthread_kill(t, SIGUSR2) != 0 { print("Couldn't signal the game thread\n"); return; }
        for 1..200 { if stall_done  break; usleep(5000); }   // up to 1 s
        if !stall_done { print("\n== No frame for 5 s; the game thread didn't answer\n"); return; }
    } else {
    port := thread_mach_port(thread);
    if !port || thread_suspend(port) != 0 { print("Couldn't suspend the game thread\n"); return; }
    defer thread_resume(port);
    state: [80] u64;
    count := cast(u32) THREAD_STATE_COUNT;
    if thread_get_state(port, THREAD_STATE_FLAVOR, cast(*u32) state.data, *count) != 0 { print("thread_get_state failed\n"); return; }
    regs := state_registers(state.data);
    pc, fp := regs.pc, regs.fp;
    print("\n== No frame for 5 s (frame %). Game thread at ", runtime.libetc.vblanks);
    crash_where(pc);
    print("; return addresses:\n");
    walk_frames(fp, runtime.stack_top - GAME_STACK, runtime.stack_top + 4096);
    }
    print("   overlay %, v0 % a0 % ra %\n", runtime.tk.overlay, hex32(runtime.tk.r[2]), hex32(runtime.tk.r[4]), hex32(runtime.tk.r[31]));
    e := *runtime.libetc;
    print("   VSync calls by mode (<0, 0, 1, >1): % % % %; CdReads %; OT entries %\n", e.vsync_calls[0], e.vsync_calls[1], e.vsync_calls[2], e.vsync_calls[3], runtime.libcd.reads, runtime.gpu.packets);
}

#scope_file

crash_installed: bool;
crash_reporting: s32;   // set while a report is written: a fault inside it just exits

Regs :: struct { pc, sp, fp: u64; }
Stack_Bounds :: struct { low, top: u64; }

// The address a SIGSEGV/SIGBUS touched (Linux keeps si_addr in a union,
// 16 bytes in).
fault_address :: (info: *siginfo_t) -> u64 #c_call {
    #if OS == .LINUX  return (cast(*u64) (cast(*u8) info + 16)).*;
    else              return cast(u64) info.si_addr;
}

#if OS == .LINUX {

libc_crash :: #library,system "libc";
malloc :: (size: u64) -> *void #foreign libc_crash;
pthread_kill :: (thread: pthread_t, sig: s32) -> s32 #foreign libc_crash;

stall_installed: bool;
stall_done: s32;

// The current thread's stack, [low, top). Not async-signal-safe in theory
// (glibc reads /proc/self/maps for the main thread), but the report is the
// last thing the process does.
stack_bounds :: () -> Stack_Bounds #c_call {
    attr: pthread_attr_t;
    if pthread_getattr_np(pthread_self(), *attr) != 0  return .{0, 0xFFFF_FFFF_FFFF_FFFF};
    base: *void;
    size: u64;
    pthread_attr_getstack(*attr, *base, *size);
    pthread_attr_destroy(*attr);
    return .{cast(u64) base, cast(u64) base + size};
}

#assert CPU == .X64 "crash_posix.jai: Linux on x86-64 only (the registers' places in mcontext)";
// glibc's x86-64 gregs: REG_RBP 10, REG_RSP 15, REG_RIP 16.
registers_of :: (uc: *ucontext_t) -> Regs #c_call {
    g := uc.uc_mcontext.gregs;
    return .{cast(u64) g[16], cast(u64) g[15], cast(u64) g[10]};
}

} else {

libsystem_crash :: #library,system "libSystem";
thread_suspend   :: (thread: u32) -> s32 #foreign libsystem_crash;
thread_resume    :: (thread: u32) -> s32 #foreign libsystem_crash;
thread_get_state :: (thread: u32, flavor: s32, state: *u32, count: *u32) -> s32 #foreign libsystem_crash;
malloc :: (size: u64) -> *void #foreign libsystem_crash;

stack_bounds :: () -> Stack_Bounds #c_call {
    top := cast(u64) pthread_get_stackaddr_np(pthread_self());
    return .{top - pthread_get_stacksize_np(pthread_self()), top};
}

#if CPU == .ARM64 {
    THREAD_STATE_FLAVOR :: 6;    // ARM_THREAD_STATE64: x0..x28, fp, lr, sp, pc, cpsr
    THREAD_STATE_COUNT  :: 68;
    state_registers :: (s: *u64) -> Regs #c_call { return .{s[32], s[31], s[29]}; }
    // mcontext64: the exception state (16 bytes), then the thread state.
    registers_of :: (uc: *ucontext_t) -> Regs #c_call {
        return state_registers(cast(*u64) (cast(*u8) uc.uc_mcontext + 16));
    }
} else {
    THREAD_STATE_FLAVOR :: 4;    // x86_THREAD_STATE64: rax .. r15, rip, ...
    THREAD_STATE_COUNT  :: 42;
    state_registers :: (s: *u64) -> Regs #c_call { return .{s[16], s[7], s[6]}; }
    registers_of :: (uc: *ucontext_t) -> Regs #c_call {
        return state_registers(cast(*u64) (cast(*u8) uc.uc_mcontext + 16));
    }
}

}   // macOS

// The return addresses up the frame-pointer chain, within [low, high).
walk_frames :: (fp_start: u64, low: u64, high: u64) #c_call {
    fp := fp_start;
    for 0..23 {
        if fp < low || fp + 16 > high || (fp & 7)  break;
        ret := (cast(*u64) (fp + 8)).*;
        if !ret  break;
        crash_out("  "); crash_where(ret); crash_out("\n");
        next := (cast(*u64) fp).*;
        if next <= fp  break;   // the chain only goes up the stack
        fp = next;
    }
}

crash_out :: (s: string) #c_call { write(1, s.data, cast(u64) s.count); }

crash_num :: (v: u64, radix: u64) #c_call {
    DIGITS :: "0123456789abcdef";
    buf: [24] u8;
    k := 24;
    x := v;
    while true {
        k -= 1;
        (buf.data + k).* = (DIGITS.data + x % radix).*;
        x /= radix;
        if !x || k == 2  break;
    }
    if radix == 16 { k -= 2; (buf.data + k).* = #char "0"; (buf.data + k + 1).* = #char "x"; }
    s: string;
    s.data = buf.data + k; s.count = 24 - k;
    crash_out(s);
}

// "game.dylib +0x1234 (nearest_symbol)" ("game.so" on Linux), or the bare address.
crash_where :: (address: u64) #c_call {
    info: Dl_info;
    if !dladdr(cast(*void) address, *info) || !info.dli_fname { crash_num(address, 16); return; }
    path := info.dli_fname;
    n := 0;
    start := 0;
    while (path + n).* { if (path + n).* == #char "/"  start = n + 1; n += 1; }
    name: string;
    name.data = path + start; name.count = n - start;
    crash_out(name); crash_out(" +"); crash_num(address - cast(u64) info.dli_fbase, 16);
    if info.dli_sname {
        s: string;
        s.data = info.dli_sname;
        while (s.data + s.count).*  s.count += 1;
        crash_out(" ("); crash_out(s); crash_out(")");
    }
}
