// libetc, natively: callbacks, interrupt mask, VSync (game-internals §13,
// native/data/hooks.txt). There are no interrupts: "vertical blank" is the
// frame boundary, where the callbacks the game registered are called.

Libetc :: struct {
    irq_callbacks:   [11] u32;   // InterruptCallback, per IRQ (0 = vblank, 2 = CD, 3 = DMA, ...)
    dma_callbacks:   [7] u32;    // DMACallback, per channel
    vsync_callbacks: [8] u32;    // VSyncCallbacks
    inited:          bool;       // ResetCallback has run (startIntr's 0x800E2500)
    intr_mask:       u32;
    in_callback:     bool;
    vblanks:         u32;        // since start
    last_vsync:      u32;        // vblanks at the last VSync() return
    vsync_calls:     [4] s64;    // by mode: <0, 0, 1, >1 (diagnostics)
}

HSYNCS_PER_FRAME :: 263;   // NTSC

// One vertical blank: the frame boundary. The game's vblank handlers run
// here, as its interrupt handlers would.
frame_tick :: () {
    e := *runtime.libetc;
    e.vblanks += 1;
    runtime_frame_hook();
    e.in_callback = true;
    if runtime.rcnt.started[3]  deliver_event(RCNT_SPEC_BASE + 3, EVSP_INT);
    if e.irq_callbacks[0]  call_guest(e.irq_callbacks[0]);
    for e.vsync_callbacks  if it  call_guest(it);
    cd_deliver_sectors();
    e.in_callback = false;
}

// ResetCallback: as startIntr 0x800AD410, only the first call (until
// StopCallback) clears the handlers; later calls return at once (it tests
// its "initialized" halfword 0x800E2500). libsnd's _SsInit and libpress call
// it again after the game has set its callbacks.
hle_reset_callback :: (t: *Tk) {
    e := *runtime.libetc;
    if !e.inited {
        for * e.irq_callbacks    it.* = 0;
        for * e.dma_callbacks    it.* = 0;
        for * e.vsync_callbacks  it.* = 0;
        e.inited = true;
    }
    hle_ret(t, 0);
}

hle_interrupt_callback :: (t: *Tk) {
    e := *runtime.libetc;
    irq := hle_arg(t, 0);
    old: u32 = 0;
    if irq < e.irq_callbacks.count { old = e.irq_callbacks[irq]; e.irq_callbacks[irq] = hle_arg(t, 1); }
    hle_ret(t, old);
}

// A DMA transfer on `channel` has finished: run the game's callback for it,
// as libetc's interrupt dispatcher would (in callback mode).
dma_complete :: (channel: s64) {
    e := *runtime.libetc;
    if channel < 0 || channel >= e.dma_callbacks.count || !e.dma_callbacks[channel]  return;
    was := e.in_callback;
    e.in_callback = true;
    call_guest(e.dma_callbacks[channel]);
    e.in_callback = was;
}

hle_dma_callback :: (t: *Tk) {
    e := *runtime.libetc;
    ch := hle_arg(t, 0);
    old: u32 = 0;
    if ch < e.dma_callbacks.count { old = e.dma_callbacks[ch]; e.dma_callbacks[ch] = hle_arg(t, 1); }
    hle_ret(t, old);
}

// VSyncCallback(func) 0x800AD310: libetc's table +0x14 with slot 0 (the
// setter behind it, 0x800ADCC8, takes (slot, func)). libsnd's tick.
hle_vsync_callback :: (t: *Tk) {
    e := *runtime.libetc;
    old := e.vsync_callbacks[0];
    e.vsync_callbacks[0] = hle_arg(t, 0);
    hle_ret(t, old);
}

hle_stop_callback :: (t: *Tk) { runtime.libetc.inited = false; hle_ret(t, 0); }   // stopIntr: the next ResetCallback starts afresh

hle_check_callback :: (t: *Tk) { hle_ret(t, cast(u32) runtime.libetc.in_callback); }

hle_set_intr_mask :: (t: *Tk) {
    e := *runtime.libetc;
    old := e.intr_mask;
    e.intr_mask = hle_arg(t, 0) & 0xFFFF;
    hle_ret(t, old);
}

hle_get_video_mode :: (t: *Tk) { hle_ret(t, 0); }   // MODE_NTSC

// VSync(mode): <0 the vblank count; 1 hsyncs since the last vblank (no
// wait); 0 wait for the next vblank; n>1 wait until n vblanks after the
// previous VSync. Returns hsyncs elapsed, as libetc does.
hle_vsync :: (t: *Tk) {
    e := *runtime.libetc;
    mode := cast,no_check(s32) hle_arg(t, 0);
    e.vsync_calls[clamp(mode + 1, 0, 3)] += 1;
    if mode < 0 { hle_ret(t, e.vblanks); return; }
    if mode == 1 { hle_ret(t, 0); return; }
    start := e.vblanks;
    target := ifx mode == 0 then e.vblanks + 1 else max(e.vblanks + 1, e.last_vsync + cast(u32) mode);
    while e.vblanks < target  frame_tick();
    e.last_vsync = e.vblanks;
    hle_ret(t, (e.vblanks - start) * HSYNCS_PER_FRAME);
    state_point(t);   // a save state asked for: taken or loaded here (runtime/states.jai)
}

// --- Root counters (libapi rcnt; game-internals §13) ---
// Counter 3 is the vertical blank: the kernel delivers (0xF2000003,
// EvSpINT) every vblank once StartRCnt(3) unmasks it. Counters 0-2 are the
// hardware timers; their events are delivered when a native timer model
// needs them (not yet: nothing seen uses their interrupts).

RCNT_SPEC_BASE :: 0xF200_0000;
EVSP_INT       :: 0x0002;
EVMD_INTR      :: 0x1000;

Root_Counters :: struct {
    started: [4] bool;
    target:  [3] u32;
    mode:    [3] u32;
}

hle_set_rcnt :: (t: *Tk) {
    k := hle_arg(t, 0) & 0xFFFF;
    if k >= 3 { hle_ret(t, 0); return; }   // as libapi: only counters 0-2 are programmed
    runtime.rcnt.target[k] = hle_arg(t, 1) & 0xFFFF;
    runtime.rcnt.mode[k] = hle_arg(t, 2);
    hle_ret(t, 1);
}

hle_get_rcnt :: (t: *Tk) {
    k := hle_arg(t, 0) & 0xFFFF;
    // Counter 1 counts hblanks within the frame. The game's frame function
    // (0x80043510) reads it through GsGetVcount 0x80098650 and calls
    // VSync(0) only when the frame finished early (count below *0x800E7370).
    // Natively a frame's work takes no hblank time: 0, so every frame waits
    // for the next vblank, as a frame that fits does on the console.
    hle_ret(t, 0);
}

hle_start_rcnt :: (t: *Tk) {
    k := hle_arg(t, 0) & 0xFFFF;
    if k < 4  runtime.rcnt.started[k] = true;
    hle_ret(t, 1);
}

hle_stop_rcnt :: (t: *Tk) {
    k := hle_arg(t, 0) & 0xFFFF;
    if k < 4  runtime.rcnt.started[k] = false;
    hle_ret(t, 1);
}

hle_reset_rcnt :: (t: *Tk) { hle_ret(t, 1); }
