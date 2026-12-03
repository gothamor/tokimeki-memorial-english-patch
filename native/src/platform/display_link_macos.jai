// The vertical blank on macOS, for frame pacing (render/pacing.jai): a
// CVDisplayLink on the window's display, whose callback (on CoreVideo's own
// thread) signals an event that display_output_wait_blank waits for. The
// pacing thread then measures the rate and ticks the game as on Windows
// (IDXGIOutput::WaitForVBlank). The link runs whether the window is shown,
// hidden or minimized.

Display_Output :: struct {
    link:    *void;     // CVDisplayLinkRef
    display: u32;       // CGDirectDisplayID
    blank:   HANDLE;    // auto-reset: a vertical blank
    refs:    s32;       // keep/release (the pacing thread and the window thread)
}

display_output_keep :: (o: *Display_Output) { atomic_add(*o.refs, 1); }   // (Atomics: returns the old value)

display_output_release :: (o: *Display_Output) {
    if atomic_add(*o.refs, -1) != 1  return;
    CVDisplayLinkStop(o.link);
    CVDisplayLinkRelease(o.link);
    free(o);   // (its event is left: the runtime makes a handful)
}

display_output_wait_blank :: (o: *Display_Output) -> bool {
    return WaitForSingleObject(o.blank, 100) == WAIT_OBJECT_0;
}

// The display the game window is on (the main display for a hidden one).
display_output_for_window :: () -> *Display_Output {
    id := window_display_id();
    o := New(Display_Output);
    o.display = id;
    o.blank = CreateEventW(null, 0, 0, null);
    o.refs = 1;
    if CVDisplayLinkCreateWithCGDisplay(id, *o.link) != 0 || !o.link { free(o); return null; }
    callback :: (link: *void, now: *void, output_time: *void, flags_in: u64, flags_out: *u64, user: *void) -> s32 #c_call {
        SetEvent_c((cast(*Display_Output) user).blank);
        return 0;
    }
    CVDisplayLinkSetOutputCallback(o.link, cast(*void) callback, o);
    if CVDisplayLinkStart(o.link) != 0 { CVDisplayLinkRelease(o.link); free(o); return null; }
    return o;
}

// Now and then (the presenter, about once a second): the window may have
// moved to another display.
display_output_check :: () {
    if !pacing.started  return;
    display_checks += 1;
    if display_checks % 60 != 0  return;
    id := window_display_id();
    if id == display_current  return;
    o := display_output_for_window();
    if !o  return;
    display_current = id;
    pacing_set_output(o);
}

#scope_file

display_checks: s64;
display_current: u32;

window_display_id :: () -> u32 {
    screen: *void;
    if game_window.hwnd  screen = objc_msg(game_window.hwnd, "screen", *void);
    if !screen  return CGMainDisplayID();
    description := objc_msg(screen, "deviceDescription", *void);
    number := objc_msg(description, "objectForKey:", *void, ns_string("NSScreenNumber"));
    if !number  return CGMainDisplayID();
    return objc_msg(number, "unsignedIntValue", u32);
}

corevideo_lib :: #library,system "CoreVideo";
CVDisplayLinkCreateWithCGDisplay :: (display: u32, link: **void) -> s32 #foreign corevideo_lib;
CVDisplayLinkSetOutputCallback :: (link: *void, callback: *void, user: *void) -> s32 #foreign corevideo_lib;
CVDisplayLinkStart   :: (link: *void) -> s32 #foreign corevideo_lib;
CVDisplayLinkStop    :: (link: *void) -> s32 #foreign corevideo_lib;
CVDisplayLinkRelease :: (link: *void) #foreign corevideo_lib;
CGMainDisplayID :: () -> u32 #foreign coregraphics_lib;
