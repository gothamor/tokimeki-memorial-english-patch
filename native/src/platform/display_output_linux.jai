// The vertical blank on Linux, for frame pacing (render/pacing.jai).
// Neither X11 nor Wayland has a call that waits for one, so this is a
// clock: the window's display's refresh period and the time of one blank,
// and display_output_wait_blank sleeps until the clock's next tick
// (CLOCK_MONOTONIC, absolute). The pacing thread then measures the rate
// and ticks the game as on Windows (IDXGIOutput::WaitForVBlank). Like that
// call, it ticks with the window hidden or minimized.
//
// The period: on Wayland the compositor's own (wp_presentation's refresh,
// else the wl_output's mode); on X11 XRandR's mode of the CRTC showing the
// window (its dot clock over its totals: the exact rate, not the rounded
// one). The phase: on Wayland each presentation's timestamp
// (wp_presentation), so the game's frame is ready just after a blank, as
// with WaitForVBlank. X11 gives no blank times to a Vulkan client, so the
// phase there is the clock's own; the FIFO swapchain still shows every
// frame on its own refresh, the rate being the display's.

Display_Output :: struct {
    refs:      s32;
    period_ns: s64;     // the refresh period (the window thread may change it)
    anchor_ns: s64;     // the time of one blank
    last_ns:   s64;     // the last blank returned (the pacing thread's)
}

display_output_keep :: (o: *Display_Output) { atomic_add(*o.refs, 1); }

display_output_release :: (o: *Display_Output) {
    if atomic_add(*o.refs, -1) != 1  return;
    free(o);
}

display_output_wait_blank :: (o: *Display_Output) -> bool {
    period := o.period_ns;
    if period <= 0 { sleep_milliseconds(100); return false; }
    anchor := o.anchor_ns;
    now := monotonic_ns();
    // The first tick of the clock after now (and after the last one returned).
    k := (now - anchor) / period;
    if now - anchor < 0  k -= 1;
    next := anchor + (k + 1) * period;
    if next <= o.last_ns + period / 2  next += period;
    o.last_ns = next;
    t := timespec.{tv_sec = next / 1_000_000_000, tv_nsec = next % 1_000_000_000};
    while clock_nanosleep(.CLOCK_MONOTONIC, TIMER_ABSTIME, *t, null) == 4 /* EINTR */ {}
    return true;
}

// The display the game window is on: a clock at its rate (null when the
// rate isn't known: the game then keeps the console's clock).
display_output_for_window :: () -> *Display_Output {
    hz := game_window_refresh_hz();
    if hz < 20 || hz > 1000  return null;
    o := New(Display_Output);
    o.refs = 1;
    o.period_ns = cast(s64) (1_000_000_000 / hz + 0.5);
    o.anchor_ns = monotonic_ns();
    display_output_keep(o);   // ours (display_current)
    if display_current  display_output_release(display_current);
    display_current = o;
    return o;
}

// Now and then (the presenter, about once a second): the window may have
// moved to another display, or the display's mode may have changed.
display_output_check :: () {
    if !pacing.started  return;
    display_checks += 1;
    if display_checks % 60 != 0  return;
    hz := game_window_refresh_hz();
    if hz < 20 || hz > 1000  return;
    period := cast(s64) (1_000_000_000 / hz + 0.5);
    o := display_current;
    if !o {
        o = display_output_for_window();
        if o  pacing_set_output(o);
        return;
    }
    diff := period - o.period_ns;
    if diff < 0  diff = -diff;
    if diff * 1000 > o.period_ns  o.period_ns = period;   // more than 0.1% off
}

// A frame was shown at `ns` (CLOCK_MONOTONIC) on a display refreshing
// every `refresh_ns` (0 if not said): the clock's phase, and its period.
display_output_presented :: (ns: s64, refresh_ns: s64) {
    o := display_current;
    if !o || ns <= 0  return;
    if refresh_ns >= 1_000_000 && refresh_ns <= 50_000_000  o.period_ns = refresh_ns;
    o.anchor_ns = ns;
}

monotonic_ns :: () -> s64 {
    t: timespec;
    clock_gettime(.CLOCK_MONOTONIC, *t);
    return t.tv_sec * 1_000_000_000 + t.tv_nsec;
}

#scope_file

display_checks: s64;
display_current: *Display_Output;   // the window thread's (one reference)
