// The debugger: a GDB remote stub (docs/native-port.md "P6"), so the tools
// written for DuckStation's (tools/emu/gdbstub.py and everything on it: the
// force_*.py scripts, text_trace.py, scene.py) run against the native game.
//
// `tkn play/run --gdb PORT` builds and loads a debug game.dll: before every
// instruction it checks t->dbg and calls svc_debug, and every memory access
// calls svc_watch while watchpoints are set (native/c/tk_runtime.h TK_DBG,
// TK_WATCH). A stop blocks the game thread until the client continues; a
// client that sets pc resumes at that instruction if it is in the same
// function (each function has a switch over its labels). Without a debug
// build the game can still be stopped, at the next frame, for memory work.
//
// Packets: ? g p P m M Z0/z0 (Z1) Z2-Z4/z2-z4 c s D k, Ctrl-C, qSupported,
// qAttached. Registers as DuckStation numbers them: r0-r31, sr, lo, hi,
// bad, cause, pc.

Watch :: struct { addr: u32; size: u32; kind: u8; }   // 2 write, 3 read, 4 access

Debugger :: struct {
    port:        u16;
    attached:    bool;
    breakpoints: [..] u32;
    watches:     [..] Watch;
    halt:        bool;         // stop at the next check (or frame)
    halt_signal: u8 = 2;
    resumes:     u32;          // counts the game thread's resumes       // 2 (interrupt), 5 after a watchpoint
    stopped:     bool;
    signal:      u8;
    pc:          u32;          // where the game is stopped
    new_pc:      u32;          // where it resumes (a client may set it)
    can_redirect: bool;        // the stop was at an instruction check
    skip_pc:     u32;          // don't stop again at the instruction we resume at
    stop_event:  HANDLE;
    resume_event: HANDLE;
    ctx:         #Context;     // the server thread's
    temp:        Temporary_Storage;
    // Trace points (TKN_TRACE_PCS="8004351c,..." in the environment): each
    // hit is recorded in a ring, without stopping (a stop's round trip
    // changes the timing). debugger_dump_trace prints the ring.
    trace_pcs:   [..] u32;
    trace_ring:  [256] Trace_Hit;
    trace_count: u64;
}

Trace_Hit :: struct { pc: u32; ra: u32; a0: u32; a1: u32; vblank: u32; }

debugger_dump_trace :: (last: s64 = 48) {
    d := *debugger;
    if !d.trace_count  return;
    n := cast(s64) min(d.trace_count, cast(u64) min(last, d.trace_ring.count));
    print("[trace] last % of % hits:\n", n, d.trace_count);
    for k: 0..n - 1 {
        h := d.trace_ring[cast(s64) ((d.trace_count - cast(u64) (n - k)) % cast(u64) d.trace_ring.count)];
        print("[trace]   frame % pc % ra % a0 % a1 %\n", h.vblank, hex32(h.pc), hex32(h.ra), hex32(h.a0), hex32(h.a1));
    }
}

debugger: Debugger;

debugger_update_flags :: () {
    d := *debugger;
    f: u32 = 0;
    if (d.attached && (d.halt || d.breakpoints.count)) || d.trace_pcs.count  f |= 1;
    if d.attached && d.watches.count  f |= 2;
    runtime.tk.dbg = f;
}

// The game thread stops here until the client continues.
debugger_stop :: (pc: u32, signal: u8, can_redirect: bool) {
    d := *debugger;
    d.pc = pc; d.new_pc = pc; d.signal = signal; d.can_redirect = can_redirect;
    d.halt = false;
    d.halt_signal = 2;
    d.stopped = true;
    SetEvent_dbg(d.stop_event);
    WaitForSingleObject(d.resume_event, 0xFFFF_FFFF);
    d.stopped = false;
    d.resumes += 1;   // resume() waits for this, not for !stopped (the game may stop again at once)
    debugger_update_flags();
}

svc_debug :: (t: *Tk, pc: u32) -> u32 #c_call {
    d := *debugger;
    for d.trace_pcs  if it == pc {
        h := *d.trace_ring[cast(s64) (d.trace_count % cast(u64) d.trace_ring.count)];
        h.pc = pc; h.ra = t.r[31]; h.a0 = t.r[4]; h.a1 = t.r[5]; h.vblank = runtime.libetc.vblanks;
        d.trace_count += 1;
        break;
    }
    if !d.attached && !d.halt  return 0;
    if d.skip_pc == pc {
        d.skip_pc = 0;
        if !d.halt  return 0;
    }
    if !d.halt {
        found := false;
        for d.breakpoints  if it == pc { found = true; break; }
        if !found  return 0;
    }
    push_context runtime.ctx {
        debugger_stop(pc, ifx d.halt then d.halt_signal else 5, true);
    }
    if d.new_pc != pc {
        t.resume_pc = d.new_pc;
        d.skip_pc = d.new_pc;
        return 1;
    }
    return 0;
}

svc_watch :: (t: *Tk, addr: u32, size: u32, is_write: u32, pc: u32) #c_call {
    d := *debugger;
    a := addr & 0x1FFF_FFFF;
    for d.watches {
        w := it.addr & 0x1FFF_FFFF;
        if a + size <= w || a >= w + it.size  continue;
        if it.kind == 2 && !is_write  continue;
        if it.kind == 3 && is_write  continue;
        // Stop after the access, at the next instruction, as DuckStation
        // does (a client reading a written word sees the new value).
        d.halt = true;
        d.halt_signal = 5;
        t.dbg |= 1;   // the next instruction check stops
        return;
    }
}

// At each frame boundary: a halt requested while no instruction check runs
// (a normal build, or the game waiting in native code) stops here.
debugger_frame :: () {
    d := *debugger;
    if d.attached && d.halt  debugger_stop(0x800A_D950 /* VSync */, d.halt_signal, false);
}

debugger_start :: (port: u16) {
    d := *debugger;
    d.port = port;
    trace := get_environment_variable_dbg("TKN_TRACE_PCS");
    for split(trace, ",") {
        v, ok := string_to_int(trim(it), 16);
        if ok && v  array_add(*d.trace_pcs, cast(u32) v);
    }
    if d.trace_pcs.count { print("[gdb] % trace point(s)\n", d.trace_pcs.count); debugger_update_flags(); }
    d.stop_event = CreateEventW_dbg(null, 0, 0, null);
    d.resume_event = CreateEventW_dbg(null, 0, 0, null);
    // The server thread gets its own context and temporary storage: sharing
    // the window thread's, each side's reset freed the other's strings
    // (a crash on the server thread after minutes of tracing).
    d.ctx = runtime.main_ctx;
    d.temp.data = alloc(256 * 1024);
    d.temp.size = 256 * 1024;
    d.ctx.temporary_storage = *d.temp;
    proc :: (param: *void) -> u32 #c_call {
        push_context debugger.ctx { gdb_server(); }
        return 0;
    }
    CreateThread(null, 0, cast(*void) proc, null, 0, null);
}

#scope_file

#if OS == .WINDOWS {
    kernel32_dbg :: #system_library "kernel32";
    ws2_32 :: #system_library "ws2_32";
    CreateEventW_dbg :: (attributes: *void, manual_reset: s32, initial: s32, name: *u16) -> HANDLE #foreign kernel32_dbg "CreateEventW";
    SetEvent_dbg :: (event: HANDLE) -> s32 #foreign kernel32_dbg "SetEvent";
    ResetEvent_dbg :: (event: HANDLE) -> s32 #foreign kernel32_dbg "ResetEvent";
    Sleep_dbg :: (ms: u32) #foreign kernel32_dbg "Sleep";
    GetEnvironmentVariableA_dbg :: (name: *u8, buffer: *u8, size: u32) -> u32 #foreign kernel32_dbg "GetEnvironmentVariableA";

    get_environment_variable_dbg :: (name: string) -> string {
        buffer: [1024] u8;
        n := GetEnvironmentVariableA_dbg(temp_c_string(name), buffer.data, buffer.count);
        if n == 0 || n >= buffer.count  return "";
        return copy_string(string.{n, buffer.data});
    }

    SOCKET_ :: u64;
    INVALID_SOCKET_ :: 0xFFFF_FFFF_FFFF_FFFF;
    sockaddr_in_ :: struct { family: u16; port: u16; addr: u32; zero: [8] u8; }
    WSADATA_ :: struct { data: [512] u8; }
    timeval_ :: struct { sec: s32; usec: s32; }
    fd_set_ :: struct { count: u32; sockets: [64] SOCKET_; }

    WSAStartup_  :: (version: u16, data: *WSADATA_) -> s32 #foreign ws2_32 "WSAStartup";
    socket_      :: (af: s32, type: s32, protocol: s32) -> SOCKET_ #foreign ws2_32 "socket";
    bind_        :: (s: SOCKET_, addr: *sockaddr_in_, len: s32) -> s32 #foreign ws2_32 "bind";
    listen_      :: (s: SOCKET_, backlog: s32) -> s32 #foreign ws2_32 "listen";
    accept_      :: (s: SOCKET_, addr: *void, len: *s32) -> SOCKET_ #foreign ws2_32 "accept";
    recv_        :: (s: SOCKET_, buf: *u8, len: s32, flags: s32) -> s32 #foreign ws2_32 "recv";
    send_        :: (s: SOCKET_, buf: *u8, len: s32, flags: s32) -> s32 #foreign ws2_32 "send";
    closesocket_ :: (s: SOCKET_) -> s32 #foreign ws2_32 "closesocket";
    select_      :: (n: s32, readfds: *fd_set_, writefds: *fd_set_, exceptfds: *fd_set_, timeout: *timeval_) -> s32 #foreign ws2_32 "select";
    setsockopt_  :: (s: SOCKET_, level: s32, name: s32, value: *u8, len: s32) -> s32 #foreign ws2_32 "setsockopt";
    htons_       :: (v: u16) -> u16 #foreign ws2_32 "htons";
} else {
    // POSIX (macOS, Linux): the same calls (platform/win32_posix.jai), and
    // BSD sockets in Winsock's shapes, so the server below stays one body.
    // Linux's sockaddr has no length byte, and its socket constants differ.
    CreateEventW_dbg :: CreateEventW;
    SetEvent_dbg     :: SetEvent;
    ResetEvent_dbg   :: ResetEvent;
    Sleep_dbg :: (ms: u32) { if ms  usleep(ms * 1000); else sched_yield(); }

    get_environment_variable_dbg :: (name: string) -> string {
        value := getenv(temp_c_string(name));
        if !value  return "";
        return copy_string(to_string(value));
    }

    libc_dbg :: #library,system "libc";
    socket_bsd     :: (af: s32, type: s32, protocol: s32) -> s32 #foreign libc_dbg "socket";
    bind_bsd       :: (s: s32, addr: *void, len: u32) -> s32 #foreign libc_dbg "bind";
    listen_bsd     :: (s: s32, backlog: s32) -> s32 #foreign libc_dbg "listen";
    accept_bsd     :: (s: s32, addr: *void, len: *u32) -> s32 #foreign libc_dbg "accept";
    recv_bsd       :: (s: s32, buf: *void, len: u64, flags: s32) -> s64 #foreign libc_dbg "recv";
    send_bsd       :: (s: s32, buf: *void, len: u64, flags: s32) -> s64 #foreign libc_dbg "send";
    setsockopt_bsd :: (s: s32, level: s32, name: s32, value: *void, len: u32) -> s32 #foreign libc_dbg "setsockopt";

    SOCKET_ :: u64;
    INVALID_SOCKET_ :: 0xFFFF_FFFF_FFFF_FFFF;
    #if OS == .LINUX {
        sockaddr_in_ :: struct { family: u16; port: u16; addr: u32; zero: [8] u8; }
        SOL_SOCKET_   :: 1;
        SO_REUSEADDR_ :: 2;
        SEND_FLAGS_   :: 0x4000;   // MSG_NOSIGNAL: a client gone is an error, not SIGPIPE
    } else {
        sockaddr_in_ :: struct { len: u8 = 16; family: u8; port: u16; addr: u32; zero: [8] u8; }
        SOL_SOCKET_   :: 0xFFFF;
        SO_REUSEADDR_ :: 4;
        SEND_FLAGS_   :: 0;        // (SO_NOSIGPIPE on the socket instead)
    }
    WSADATA_ :: struct { data: [512] u8; }
    timeval_ :: struct { sec: s32; usec: s32; }
    fd_set_ :: struct { count: u32; sockets: [64] SOCKET_; }

    WSAStartup_ :: (version: u16, data: *WSADATA_) -> s32 { return 0; }
    socket_ :: (af: s32, type: s32, protocol: s32) -> SOCKET_ {
        s := socket_bsd(af, type, protocol);
        return ifx s < 0 then INVALID_SOCKET_ else cast(SOCKET_) s;
    }
    bind_   :: (s: SOCKET_, addr: *sockaddr_in_, len: s32) -> s32 { return bind_bsd(cast(s32) s, addr, cast(u32) len); }
    listen_ :: (s: SOCKET_, backlog: s32) -> s32 { return listen_bsd(cast(s32) s, backlog); }
    accept_ :: (s: SOCKET_, addr: *void, len: *s32) -> SOCKET_ {
        c := accept_bsd(cast(s32) s, null, null);
        if c < 0  return INVALID_SOCKET_;
        #if OS == .MACOS {
            one: s32 = 1;
            setsockopt_bsd(c, 0xFFFF /* SOL_SOCKET */, 0x1022 /* SO_NOSIGPIPE */, *one, 4);   // a client gone: an error, not SIGPIPE
        }
        return cast(SOCKET_) c;
    }
    recv_ :: (s: SOCKET_, buf: *u8, len: s32, flags: s32) -> s32 { return cast(s32) recv_bsd(cast(s32) s, buf, cast(u64) len, flags); }
    send_ :: (s: SOCKET_, buf: *u8, len: s32, flags: s32) -> s32 { return cast(s32) send_bsd(cast(s32) s, buf, cast(u64) len, flags | SEND_FLAGS_); }
    closesocket_ :: (s: SOCKET_) -> s32 { return close(cast(s32) s); }
    // Only the read set, as the server uses it: the sockets left are the readable ones.
    select_ :: (n: s32, readfds: *fd_set_, writefds: *fd_set_, exceptfds: *fd_set_, timeout: *timeval_) -> s32 {
        fds: [64] pollfd;
        for i: 0..readfds.count - 1  fds[i] = .{fd = cast(s32) readfds.sockets[i], events = POLLIN};
        ms := ifx timeout then timeout.sec * 1000 + timeout.usec / 1000 else -1;
        ready := poll(fds.data, cast(nfds_t) readfds.count, ms);
        if ready <= 0  return ready;
        kept: u32;
        for i: 0..readfds.count - 1  if fds[i].revents { readfds.sockets[kept] = readfds.sockets[i]; kept += 1; }
        readfds.count = kept;
        return ready;
    }
    setsockopt_ :: (s: SOCKET_, level: s32, name: s32, value: *u8, len: s32) -> s32 { return setsockopt_bsd(cast(s32) s, level, name, value, cast(u32) len); }
    htons_ :: (v: u16) -> u16 { return (v >> 8) | (v << 8); }
}

Connection :: struct {
    s:   SOCKET_;
    buf: [..] u8;
}

HEX :: "0123456789abcdef";
INTERRUPT :: "!interrupt";   // stands for the Ctrl-C byte (not a packet)

hex_bytes :: (b: *String_Builder, data: *u8, count: s64) {
    for i: 0..count - 1 { append(b, HEX[data[i] >> 4]); append(b, HEX[data[i] & 15]); }
}

hex_u32le :: (b: *String_Builder, v: u32) {
    // cast,trunc: a plain cast(u8) of a register value fails the bounds check
    // in a non-release tkn.exe (every scene crashed at the forcer's first `g`).
    bytes: [4] u8 = .[cast,trunc(u8) v, cast,trunc(u8) (v >> 8), cast,trunc(u8) (v >> 16), cast,trunc(u8) (v >> 24)];
    hex_bytes(b, bytes.data, 4);
}

hex_value :: (s: string) -> u64 {
    v: u64;
    for i: 0..s.count - 1 {
        c := s[i];
        d: u64;
        if c >= #char "0" && c <= #char "9"  d = cast(u64) (c - #char "0");
        else if c >= #char "a" && c <= #char "f"  d = cast(u64) (c - #char "a" + 10);
        else if c >= #char "A" && c <= #char "F"  d = cast(u64) (c - #char "A" + 10);
        else break;
        v = (v << 4) | d;
    }
    return v;
}

// Bytes of a hex string, little-endian value of up to 4 of them.
le_value :: (s: string) -> u32 {
    v: u32;
    i := 0;
    while i + 1 < s.count && i < 8 {
        v |= (cast(u32) hex_value(slice(s, i, 2))) << (4 * i);
        i += 2;
    }
    return v;
}

send_raw :: (c: *Connection, data: string) { send_(c.s, data.data, cast(s32) data.count, 0); }

send_packet :: (c: *Connection, payload: string) {
    sum: u8 = 0;
    for i: 0..payload.count - 1  sum += payload[i];
    send_raw(c, tprint("$%#%", payload, formatInt(sum, base = 16, minimum_digits = 2)));
}

// The next packet's payload; INTERRUPT for Ctrl-C; "" when the client is gone.
read_packet :: (c: *Connection) -> string, ok: bool {
    while true {
        // An interrupt byte or a complete packet in the buffer.
        start := -1;
        for c.buf {
            if it == 0x03 && start < 0 {
                array_ordered_remove_by_index(*c.buf, it_index);
                return INTERRUPT, true;
            }
            if it == #char "$" { start = it_index; break; }
        }
        if start >= 0 {
            end := -1;
            for i: start + 1..c.buf.count - 1  if c.buf[i] == #char "#" { end = i; break; }
            if end >= 0 && c.buf.count >= end + 3 {
                payload := copy_string(string.{end - start - 1, c.buf.data + start + 1},, temp);
                rest := c.buf.count - (end + 3);
                memcpy(c.buf.data, c.buf.data + end + 3, rest);
                c.buf.count = rest;
                send_raw(c, "+");
                return payload, true;
            }
        } else {
            c.buf.count = 0;   // acks and noise
        }
        chunk: [4096] u8;
        n := recv_(c.s, chunk.data, chunk.count, 0);
        if n <= 0  return "", false;
        array_add(*c.buf, ..array_view(chunk, 0, n));
    }
}

// Wait for the game to stop, still listening for Ctrl-C; false if the client left.
wait_for_stop :: (c: *Connection) -> bool {
    d := *debugger;
    while true {
        if WaitForSingleObject(d.stop_event, 20) == 0  return true;
        if d.stopped  return true;
        fds: fd_set_;
        fds.count = 1; fds.sockets[0] = c.s;
        tv := timeval_.{0, 0};
        if select_(0, *fds, null, null, *tv) > 0 {
            chunk: [256] u8;
            n := recv_(c.s, chunk.data, chunk.count, 0);
            if n <= 0  return false;
            for i: 0..n - 1 {
                if chunk[i] == 0x03 { d.halt = true; debugger_update_flags(); }
                else array_add(*c.buf, chunk[i]);
            }
        }
    }
    return true;
}

// Let the game run again; returns once it really runs, with any stale stop
// signal cleared (so the next wait sees the next stop, not an old one).
resume :: () {
    d := *debugger;
    ResetEvent_dbg(d.stop_event);
    if !d.stopped  return;
    before := d.resumes;
    SetEvent_dbg(d.resume_event);
    // Until the game thread has really run on. Waiting for !stopped instead
    // deadlocked: two breakpoint hits in a row (add_text twice) set stopped
    // again before this thread looked.
    while d.resumes == before  Sleep_dbg(0);
}

reg_value :: (n: s64) -> u32 {
    t := *runtime.tk;
    if n < 32  return t.r[n];
    if n == 33  return t.lo;
    if n == 34  return t.hi;
    if n == 37  return debugger.pc;
    return 0;
}

set_reg :: (n: s64, v: u32) {
    t := *runtime.tk;
    if n > 0 && n < 32  t.r[n] = v;
    else if n == 33  t.lo = v;
    else if n == 34  t.hi = v;
    else if n == 37 {
        if !debugger.can_redirect && v != debugger.pc  print("[gdb] pc can only change at an instruction stop of a debug build\n");
        else debugger.new_pc = v;
    }
}

memory_byte :: (addr: u32) -> *u8 {
    p := addr & 0x1FFF_FFFF;
    if p < 0x0080_0000  return runtime.ram.data + (p & 0x1F_FFFF);
    if (p & 0xFFFF_FC00) == 0x1F80_0000  return runtime.scratch.data + (p & 0x3FF);
    return null;
}

handle :: (c: *Connection, packet: string) -> reply: string, keep_going: bool {
    d := *debugger;
    if !packet.count  return "", true;
    kind := packet[0];
    rest := slice(packet, 1, packet.count - 1);
    b: String_Builder;
    b.allocator = temp;
    if kind == {
      case #char "?";
        return tprint("S%", formatInt(d.signal, base = 16, minimum_digits = 2)), true;
      case #char "g";
        for n: 0..37  hex_u32le(*b, reg_value(n));
        return builder_to_string(*b,, temp), true;
      case #char "p";
        hex_u32le(*b, reg_value(cast(s64) hex_value(rest)));
        return builder_to_string(*b,, temp), true;
      case #char "P";
        eq := find_index_from_left(rest, #char "=");
        if eq < 0  return "E01", true;
        set_reg(cast(s64) hex_value(slice(rest, 0, eq)), le_value(slice(rest, eq + 1, rest.count - eq - 1)));
        return "OK", true;
      case #char "m";
        comma := find_index_from_left(rest, #char ",");
        if comma < 0  return "E01", true;
        addr := cast(u32) hex_value(slice(rest, 0, comma));
        len := cast(s64) hex_value(slice(rest, comma + 1, rest.count - comma - 1));
        for i: 0..len - 1 {
            p := memory_byte(addr + cast(u32) i);
            v: u8 = ifx p then p.* else 0;
            append(*b, HEX[v >> 4]); append(*b, HEX[v & 15]);
        }
        return builder_to_string(*b,, temp), true;
      case #char "M";
        comma := find_index_from_left(rest, #char ",");
        colon := find_index_from_left(rest, #char ":");
        if comma < 0 || colon < 0  return "E01", true;
        addr := cast(u32) hex_value(slice(rest, 0, comma));
        data := slice(rest, colon + 1, rest.count - colon - 1);
        i := 0;
        while i + 1 < data.count {
            p := memory_byte(addr + cast(u32) (i / 2));
            if p  p.* = cast(u8) hex_value(slice(data, i, 2));
            i += 2;
        }
        return "OK", true;
      case #char "Z"; #through;
      case #char "z";
        parts := split(rest, ",",, temp);
        if parts.count < 2  return "E01", true;
        type := hex_value(parts[0]);
        addr := cast(u32) hex_value(parts[1]);
        size := ifx parts.count > 2 then cast(u32) hex_value(parts[2]) else 4;
        if type <= 1 {
            if kind == #char "Z" { if !array_find(d.breakpoints, addr)  array_add(*d.breakpoints, addr); }
            else array_unordered_remove_by_value(*d.breakpoints, addr);
        } else if type <= 4 {
            if kind == #char "Z"  array_add(*d.watches, .{addr = addr, size = size, kind = cast(u8) type});
            else for d.watches  if it.addr == addr && it.kind == cast(u8) type { remove it; break; }
        } else return "", true;
        debugger_update_flags();
        return "OK", true;
      case #char "c"; #through;
      case #char "s";
        if kind == #char "s"  d.halt = true;
        debugger_update_flags();
        resume();
        if !wait_for_stop(c)  return "", false;
        return tprint("S%", formatInt(d.signal, base = 16, minimum_digits = 2)), true;
      case #char "D";
        return "OK", false;
      case #char "k";
        return "", false;
      case #char "H";
        return "OK", true;
      case #char "q";
        if begins_with(packet, "qSupported")  return "PacketSize=4000", true;
        if begins_with(packet, "qAttached")  return "1", true;
        return "", true;
    }
    return "", true;
}

serve :: (c: *Connection) {
    d := *debugger;
    while true {
        packet, ok := read_packet(c);
        if !ok  return;
        if packet == INTERRUPT {
            d.halt = true;
            debugger_update_flags();
            if !wait_for_stop(c)  return;
            send_packet(c, "S02");
            continue;
        }
        // The first packet after connecting (usually "?") answers once the game has stopped.
        if !d.stopped && !wait_for_stop(c)  return;
        reply, keep_going := handle(c, packet);
        send_packet(c, reply);
        if !keep_going  return;
        reset_temporary_storage();
    }
}

gdb_server :: () {
    d := *debugger;
    data: WSADATA_;
    WSAStartup_(0x0202, *data);
    listener := socket_(2 /* AF_INET */, 1 /* SOCK_STREAM */, 6 /* TCP */);
    one: s32 = 1;
    #if OS == .WINDOWS  setsockopt_(listener, 0xFFFF /* SOL_SOCKET */, 4 /* SO_REUSEADDR */, cast(*u8) *one, 4);
    else                setsockopt_(listener, SOL_SOCKET_, SO_REUSEADDR_, cast(*u8) *one, 4);
    address := sockaddr_in_.{family = 2, port = htons_(d.port), addr = 0x0100_007F /* 127.0.0.1 */};
    if bind_(listener, *address, size_of(sockaddr_in_)) != 0 || listen_(listener, 1) != 0 {
        print("[gdb] can't listen on 127.0.0.1:%\n", d.port);
        return;
    }
    print("[gdb] listening on 127.0.0.1:%\n", d.port);
    while true {
        s := accept_(listener, null, null);
        if s == INVALID_SOCKET_  continue;
        c: Connection;
        c.s = s;
        // Connecting stops the game, as DuckStation's stub does.
        d.attached = true;
        d.halt = true;
        debugger_update_flags();
        serve(*c);
        // Detached or gone: forget breakpoints and watches, let the game run.
        array_reset(*d.breakpoints);
        array_reset(*d.watches);
        d.halt = false;
        d.attached = false;
        debugger_update_flags();
        resume();
        closesocket_(s);
        array_free(c.buf);
    }
}
