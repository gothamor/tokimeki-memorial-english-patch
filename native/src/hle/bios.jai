// The BIOS, natively (docs/native-port.md "Native libraries"). The game
// reaches it through 57 stubs (game-internals §13); each lands here with
// the vector in `vector` and the function number in t1. Only what the game
// calls is implemented; anything else stops with a report.

// --- Guest memory ---

guest_ptr :: (addr: u32, size: s64 = 1) -> *u8 {
    p := addr & 0x1FFF_FFFF;
    if p < 0x80_0000 {
        o := p & 0x1F_FFFF;
        if o + cast(u32) size <= 0x20_0000  return runtime.ram.data + o;
    }
    if (p & 0xFFFF_FC00) == 0x1F80_0000 && (p & 0x3FF) + cast(u32) size <= 0x400  return runtime.scratch.data + (p & 0x3FF);
    return null;
}

guest_u32 :: (addr: u32) -> u32 { p := guest_ptr(addr, 4); return ifx p then (cast(*u32) p).* else 0; }
guest_set_u32 :: (addr: u32, v: u32) { p := guest_ptr(addr, 4); if p { (cast(*u32) p).* = v; } }

// A NUL-terminated guest string (no copy; at most `limit` bytes).
guest_cstring :: (addr: u32, limit := 4096) -> string {
    p := guest_ptr(addr);
    if !p  return "";
    n := 0;
    while n < limit && guest_ptr(addr + cast(u32) n) && p[n]  n += 1;
    return string.{n, p};
}

// The n-th argument of a guest call (a0-a3, then the stack from sp+16).
guest_arg :: (t: *Tk, n: s64) -> u32 {
    if n < 4  return t.r[4 + n];
    return guest_u32(t.r[29] + cast(u32) (4 * n));
}

// printf for the game's debug messages (to the TTY log).
guest_format :: (t: *Tk, format: string, first_arg: s64) -> string {
    b: String_Builder;
    b.allocator = temp;
    arg := first_arg;
    i := 0;
    while i < format.count {
        c := format[i];
        if c != #char "%" || i + 1 >= format.count { append(*b, c); i += 1; continue; }
        i += 1;
        flags: string;
        start := i;
        while i < format.count && (format[i] == #char "-" || format[i] == #char "0" || format[i] == #char " " || format[i] == #char "#" || format[i] == #char "+")  i += 1;
        zero := slice(format, start, i - start).count > 0 && find_index_from_left(slice(format, start, i - start), #char "0") >= 0;
        width := 0;
        while i < format.count && format[i] >= #char "0" && format[i] <= #char "9" { width = width * 10 + (format[i] - #char "0"); i += 1; }
        if i < format.count && format[i] == #char "." { i += 1; while i < format.count && format[i] >= #char "0" && format[i] <= #char "9"  i += 1; }
        while i < format.count && (format[i] == #char "l" || format[i] == #char "h")  i += 1;
        if i >= format.count  break;
        conv := format[i];
        i += 1;
        if conv == {
          case #char "%"; append(*b, "%");
          case #char "d"; #through;
          case #char "i"; v := cast,no_check(s32) guest_arg(t, arg); arg += 1; print_to_builder(*b, "%", formatInt(v, minimum_digits = ifx zero then width else 1));
          case #char "u"; v := guest_arg(t, arg); arg += 1; print_to_builder(*b, "%", formatInt(v, minimum_digits = ifx zero then width else 1));
          case #char "x"; #through;
          case #char "X"; #through;
          case #char "p"; v := guest_arg(t, arg); arg += 1; print_to_builder(*b, "%", formatInt(v, base = 16, minimum_digits = ifx zero then width else 1));
          case #char "c"; v := guest_arg(t, arg); arg += 1; append(*b, cast(u8) (v & 0xFF));
          case #char "s"; v := guest_arg(t, arg); arg += 1; append(*b, guest_cstring(v));
          case; append(*b, "%"); append(*b, conv);
        }
    }
    return builder_to_string(*b,, temp);
}

tty_log :: (text: string) {
    if !text.count  return;
    print("[tty] %", text);
    if text[text.count - 1] != #char "\n"  print("\n");
}

// --- Events (B0 08-0D): the native libraries deliver them ---

Bios_Event :: struct { class: u32; spec: u32; mode: u32; func: u32; enabled: bool; ready: bool; open: bool; }
MAX_EVENTS :: 32;   // SYSTEM.CNF EVENT = 32
EVENT_HANDLE_BASE :: 0xF100_0000;

Bios :: struct {
    events:      [MAX_EVENTS] Bios_Event;
    rand_seed:   u32 = 0x2404_0001;   // nocash: the BIOS's initial rand seed
    pad_buffers: [2] struct { addr: u32; size: u32; };
    pad_started: bool;
    heap_base, heap_size: u32;
}

// As the kernel's DeliverEvent: an enabled event in handler mode (EvMdINTR,
// 0x1000) calls its function; otherwise it is marked for TestEvent/WaitEvent.
deliver_event :: (class: u32, spec: u32) {
    for * runtime.bios.events {
        if !(it.open && it.class == class && it.spec == spec && it.enabled)  continue;
        if it.mode == 0x1000 && it.func  call_guest(it.func);
        else it.ready = true;
    }
}

// --- Dispatch ---

svc_bios :: (t: *Tk, vector: u32, pc: u32) #c_call {
    push_context runtime.ctx {
        n := t.r[9];
        if !bios_call(t, vector, n) {
            report_and_stop(tprint("BIOS call %(%) % isn't implemented natively, called from %", formatInt(vector, base = 16),
                                   formatInt(n, base = 16, minimum_digits = 2), bios_function_name(vector, n), hex32(t.r[31] - 8)), pc);
        }
    }
}

#scope_file

a0 :: (t: *Tk) -> u32 #expand { return t.r[4]; }
a1 :: (t: *Tk) -> u32 #expand { return t.r[5]; }
a2 :: (t: *Tk) -> u32 #expand { return t.r[6]; }
ret :: (t: *Tk, v: u32) #expand { t.r[2] = v; }

bios_call :: (t: *Tk, vector: u32, n: u32) -> bool {
    b := *runtime.bios;
    if vector == 0xA0 {
        if n == {
          case 0x0E; v := cast,no_check(s32) a0(t); ret(t, cast,no_check(u32) ifx v < 0 then -v else v);   // abs
          case 0x13;   // setjmp(buf): ra, sp, fp, s0-s7, gp; returns 0 (longjmp isn't used)
            buf := a0(t);
            guest_set_u32(buf, t.r[31]); guest_set_u32(buf + 4, t.r[29]); guest_set_u32(buf + 8, t.r[30]);
            for k: 0..7  guest_set_u32(buf + 12 + cast(u32) (4 * k), t.r[16 + k]);
            guest_set_u32(buf + 44, t.r[28]);
            ret(t, 0);
          case 0x15; ret(t, a0(t)); s := copy_string(guest_cstring(a1(t)),, temp); d := guest_cstring(a0(t)); copy_guest(a0(t) + cast(u32) d.count, s, true);   // strcat
          case 0x16;   // strncat
            s := guest_cstring(a1(t)); if s.count > cast(s64) a2(t)  s.count = a2(t);
            s = copy_string(s,, temp); d := guest_cstring(a0(t)); copy_guest(a0(t) + cast(u32) d.count, s, true); ret(t, a0(t));
          case 0x17; ret(t, cast,no_check(u32) compare_c(guest_cstring(a0(t)), guest_cstring(a1(t)), -1));     // strcmp
          case 0x18; ret(t, cast,no_check(u32) compare_c(guest_cstring(a0(t)), guest_cstring(a1(t)), a2(t)));  // strncmp
          case 0x19; s := copy_string(guest_cstring(a1(t)),, temp); copy_guest(a0(t), s, true); ret(t, a0(t));  // strcpy
          case 0x1A;   // strncpy: copies up to n, pads with NULs
            s := guest_cstring(a1(t)); n := cast(s64) a2(t);
            if s.count > n  s.count = n;
            s = copy_string(s,, temp); copy_guest(a0(t), s, false);
            for k: s.count..n - 1 { p := guest_ptr(a0(t) + cast(u32) k); if p  p.* = 0; }
            ret(t, a0(t));
          case 0x1B; ret(t, cast(u32) guest_cstring(a0(t)).count);   // strlen
          case 0x27; guest_move(a1(t), a0(t), a2(t)); ret(t, a1(t));  // bcopy(src, dst, n)
          case 0x28; for k: 0..cast(s64) a1(t) - 1 { p := guest_ptr(a0(t) + cast(u32) k); if p  p.* = 0; } ret(t, a0(t));   // bzero
          case 0x2A; guest_move(a0(t), a1(t), a2(t)); ret(t, a0(t));  // memcpy(dst, src, n)
          case 0x2E;   // memchr
            r: u32 = 0;
            for k: 0..cast(s64) a2(t) - 1 { p := guest_ptr(a0(t) + cast(u32) k); if p && p.* == cast(u8) (a1(t) & 0xFF) { r = a0(t) + cast(u32) k; break; } }
            ret(t, r);
          case 0x2F; b.rand_seed = b.rand_seed * 0x41C6_4E6D + 0x3039; ret(t, (b.rand_seed >> 16) & 0x7FFF);   // rand
          case 0x30; b.rand_seed = a0(t); ret(t, 0);   // srand
          case 0x39; b.heap_base = a0(t); b.heap_size = a1(t); ret(t, 0);   // InitHeap: the game never calls malloc
          case 0x3F; tty_log(guest_format(t, guest_cstring(a0(t)), 1)); ret(t, 0);   // printf
          case 0x44; ret(t, 0);   // FlushCache: nothing to flush for native code
          case 0x71; #through;   // CdInit (the BIOS's own CD set-up; the native CD layer needs none)
          case 0x72; ret(t, 1);   // CdRemove
          case 0x70; ret(t, 1);   // _bu_init
          case 0xAB; #through;    // _card_info(port)
          case 0xAC; card_finish(a0(t)); ret(t, 1);   // _card_async_load_directory(port)
          case 0xAD; runtime.memcards.auto_format = a0(t) != 0; ret(t, 0);   // set_card_auto_format
          case; return false;
        }
        return true;
    }
    if vector == 0xB0 {
        if n == {
          case 0x08;   // OpenEvent(class, spec, mode, func)
            for * b.events {
                if it.open  continue;
                it.* = .{class = a0(t), spec = a1(t), mode = a2(t), func = t.r[7], open = true};
                ret(t, EVENT_HANDLE_BASE + cast(u32) it_index);
                return true;
            }
            ret(t, 0xFFFF_FFFF);
          case 0x09; e := event(a0(t)); if e  e.open = false; ret(t, 1);              // CloseEvent
          case 0x0A; e := event(a0(t)); r: u32 = 0; if e && e.ready { e.ready = false; r = 1; } ret(t, r);   // WaitEvent (no blocking: native work is done)
          case 0x0B; e := event(a0(t)); r: u32 = 0; if e && e.ready { e.ready = false; r = 1; } ret(t, r);   // TestEvent
          case 0x0C; e := event(a0(t)); if e  e.enabled = true; ret(t, 1);            // EnableEvent
          case 0x0D; e := event(a0(t)); if e  e.enabled = false; ret(t, 1);           // DisableEvent
          case 0x12; b.pad_buffers[0] = .{a0(t), a1(t)}; b.pad_buffers[1] = .{a2(t), t.r[7]}; ret(t, 1);   // InitPad
          case 0x13; b.pad_started = true; ret(t, 1);   // StartPad
          case 0x14; b.pad_started = false; ret(t, 1);  // StopPad
          case 0x5B; ret(t, 0);   // ChangeClearPad
          case 0x32; ret(t, cast,no_check(u32) card_file_open(guest_cstring(a0(t)), a1(t)));                 // FileOpen(name, mode)
          case 0x34; ret(t, cast,no_check(u32) card_file_transfer(cast,no_check(s32) a0(t), a1(t), a2(t), false));   // FileRead(fd, dst, len)
          case 0x35; ret(t, cast,no_check(u32) card_file_transfer(cast,no_check(s32) a0(t), a1(t), a2(t), true));    // FileWrite(fd, src, len)
          case 0x36; ret(t, cast,no_check(u32) card_file_close(cast,no_check(s32) a0(t)));                  // FileClose(fd)
          case 0x45; ret(t, cast,no_check(u32) card_file_delete(guest_cstring(a0(t))));                     // FileDelete(name)
          case 0x41; ret(t, cast,no_check(u32) card_format(guest_cstring(a0(t))));                          // FormatDevice(device)
          case 0x4A; #through;    // InitCard(pad_enable)
          case 0x4B; ret(t, 1);   // StartCard
          case 0x50; ret(t, 1);   // allow_new_card
          // get_card_status(slot) / wait_card_status(slot): 0x01 ready,
          // 0x02/0x04/0x08 busy reading/writing/getting info, 0x11 no card or
          // timeout, 0x21 error (psx-spx; the game's switch at 0x80053E08
          // handles exactly these). Card work here finishes at once.
          case 0x5C; #through;
          case 0x5D; c := card_for_port(ifx a0(t) == 1 then 0x10 else a0(t)); ret(t, ifx c.present then cast(u32) 0x01 else 0x11);
          case 0x17; #through;    // ReturnFromException
          case 0x18; ret(t, 0);   // SetDefaultExitFromException
          case 0x19; ret(t, 0);   // SetCustomExitFromException: libetc's interrupt hook; interrupts are native
          case; return false;
        }
        return true;
    }
    if vector == 0xC0 {
        if n == {
          case 0x0A; ret(t, 0);   // ChangeClearRCnt
          case; return false;
        }
        return true;
    }
    return false;
}

event :: (handle: u32) -> *Bios_Event {
    k := cast(s64) handle - EVENT_HANDLE_BASE;
    if k < 0 || k >= MAX_EVENTS  return null;
    return *runtime.bios.events[k];
}

copy_guest :: (dst: u32, s: string, terminate: bool) {
    for k: 0..s.count - 1 { p := guest_ptr(dst + cast(u32) k); if p  p.* = s[k]; }
    if terminate { p := guest_ptr(dst + cast(u32) s.count); if p  p.* = 0; }
}

// Forward byte by byte, as the BIOS's memcpy/bcopy (an overlapping copy
// behaves as it does on the console).
guest_move :: (dst: u32, src: u32, count: u32) {
    if !count  return;
    d := guest_ptr(dst, count);
    s := guest_ptr(src, count);
    if d && s { for k: 0..cast(s64) count - 1  d[k] = s[k]; return; }
    for k: 0..cast(s64) count - 1 { pd := guest_ptr(dst + cast(u32) k); ps := guest_ptr(src + cast(u32) k); if pd && ps  pd.* = ps.*; }
}

// strcmp/strncmp result sign (limit < 0: no limit).
compare_c :: (a: string, b: string, limit: s64) -> s32 {
    i := 0;
    while limit < 0 || i < limit {
        ca := ifx i < a.count then cast(s32) a[i] else 0;
        cb := ifx i < b.count then cast(s32) b[i] else 0;
        if ca != cb  return ca - cb;
        if ca == 0  return 0;
        i += 1;
    }
    return 0;
}
