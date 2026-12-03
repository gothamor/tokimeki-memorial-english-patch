// The game's window on macOS (AppKit): game_window.jai's procedures. An
// NSWindow whose view hosts the presenter's CAMetalLayer
// (render/present_metal.jai), the keyboard as the first controller, and the
// mouse as a PlayStation Mouse. Runs on the main thread (AppKit's rule); the
// game runs on its own.
//
// Keys are the player's (settings.jai), as Windows virtual-key codes
// (mac_keys.jai), so settings.ini means the same on both systems. Shift,
// Control and Option count as keys too (they may be remapped). F11 or
// Ctrl+Cmd+F: fullscreen (its own Space, as Mac apps do). F4/F5: the CRT
// display's TV and white. F10: a screenshot into --screenshots DIR. Esc:
// Game Properties (render/overlay_metal.jai takes every event first). Cmd
// combinations go to the menu (Cmd+Q quits, Cmd+H hides), never the game.
//
// Sizes are in points: N times 240 lines means N times 240 points, so a
// Retina display shows the same window size as a standard one. The mouse's
// place (mouse_x, mouse_y) and width/height are in the drawable's pixels,
// as display.jai's pointer maths expects.

MOUSE_LEFT  :: 0x08;
MOUSE_RIGHT :: 0x04;

Game_Window :: struct {
    hwnd:        *void;      // the NSWindow
    width, height: s32;      // the view in pixels
    resized:     bool;
    fullscreen:  bool;

    // The mouse (the window thread writes, the game thread reads).
    mouse_x, mouse_y: s32;   // the pointer, view pixels from the top left
    mouse_buttons: u8;       // MOUSE_LEFT | MOUSE_RIGHT held
    mouse_mode:  bool;       // the first port is a PlayStation Mouse
    mouse_travel: s32;       // the pointer's movement (pixels) while the port is a pad
}

game_window: Game_Window;

// The game's NSView (the Esc window takes its events: game_menu.jai).
game_window_view :: () -> *void { return gw_view; }

// Windows needs the game to hand the foreground back to the launcher;
// macOS lets the launcher activate itself.
game_allow_foreground :: () {}

mouse_mode_off :: () {
    game_window.mouse_travel = 0;
    if !game_window.mouse_mode  return;
    game_window.mouse_mode = false;
    print("The first controller is a pad again\n");
}

mouse_mode_on :: () {
    if !game_settings.mouse || game_window.mouse_mode  return;
    game_window.mouse_mode = true;
    print("The mouse is now the first controller (a PlayStation Mouse)\n");
}

game_window_create :: (title: string) -> bool {
    gw_context = context;
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);

    app := objc_msg(objc_class("NSApplication"), "sharedApplication", *void);
    // A plain executable (tkn) is a background app until it says otherwise.
    objc_msg(app, "setActivationPolicy:", s8, cast(s64) 0 /* Regular */);
    define_game_classes();
    gw_delegate = objc_make("TokiGameDelegate");
    objc_send(app, "setDelegate:", gw_delegate);
    make_game_menu(app);
    objc_send(app, "finishLaunching");

    // 4:3 at three times the PlayStation's height, or the player's size (N
    // times 240 lines, or the size it had last time), fitted to the screen.
    screen := objc_msg(objc_class("NSScreen"), "mainScreen", *void);
    visible := objc_rect(screen, "visibleFrame");
    ch: float64 = 720;
    cw := ch * 4 / 3;
    gs := *game_settings;
    if gs.window_scale > 0 { ch = 240.0 * gs.window_scale; cw = ch * 4 / 3; }
    else if gs.window_w > 0 && gs.window_h > 0 { cw = cast(float64) gs.window_w; ch = cast(float64) gs.window_h; }
    cw, ch = fit_to_screen(cw, ch, visible);
    rect := NSRect.{.{visible.origin.x + (visible.size.width - cw) / 2, visible.origin.y + (visible.size.height - ch) / 2}, .{cw, ch}};

    style: u64 = 1 /* Titled */ | 2 /* Closable */ | 4 /* Miniaturizable */ | 8 /* Resizable */;
    window := objc_msg(objc_class("NSWindow"), "alloc", *void);
    window = objc_msg(window, "initWithContentRect:styleMask:backing:defer:", *void, rect, style, cast(u64) 2 /* Buffered */, NO_);
    if !window  return false;
    game_window.hwnd = window;
    objc_send(window, "setReleasedWhenClosed:", NO_);
    objc_send(window, "setTitle:", ns_string(title));
    objc_send(window, "setBackgroundColor:", objc_msg(objc_class("NSColor"), "blackColor", *void));
    objc_send(window, "setAcceptsMouseMovedEvents:", YES_);
    objc_send(window, "setDelegate:", gw_delegate);
    objc_send(window, "setCollectionBehavior:", cast(u64) (1 << 7) /* FullScreenPrimary */);
    objc_send(window, "setContentMinSize:", NSSize.{320, 240});

    view := objc_msg(objc_class("TokiGameView"), "alloc", *void);
    view = objc_msg(view, "initWithFrame:", *void, NSRect.{.{0, 0}, .{cw, ch}});
    gw_view = view;
    objc_send(window, "setContentView:", view);
    objc_send(window, "makeFirstResponder:", view);
    area := objc_msg(objc_class("NSTrackingArea"), "alloc", *void);
    // MouseEnteredAndExited | MouseMoved | ActiveAlways | InVisibleRect
    area = objc_msg(area, "initWithRect:options:owner:userInfo:", *void, NSRect.{}, cast(u64) (0x01 | 0x02 | 0x80 | 0x200), view, cast(*void) null);
    objc_send(view, "addTrackingArea:", area);
    objc_send(area, "release");

    update_game_size();
    // --hidden: never shown nor brought to the front.
    if !runtime.screen.hidden {
        objc_send(window, "makeKeyAndOrderFront:", cast(*void) null);
        objc_send(app, "activateIgnoringOtherApps:", YES_);
    }
    if gs.fullscreen && !runtime.screen.hidden  toggle_fullscreen(save = false);
    print("Window: %x% pixels (% a point), number %\n", game_window.width, game_window.height, backing_scale(), objc_msg(window, "windowNumber", s64));
    return true;
}

// Handle pending events; returns false when the game should end.
game_window_pump :: () -> bool {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    app := objc_msg(objc_class("NSApplication"), "sharedApplication", *void);
    past := objc_msg(objc_class("NSDate"), "distantPast", *void);
    mode := ns_string("kCFRunLoopDefaultMode");
    while true {
        event := objc_msg(app, "nextEventMatchingMask:untilDate:inMode:dequeue:", *void, cast(u64) 0xFFFF_FFFF_FFFF_FFFF, past, mode, YES_);
        if !event  break;
        objc_send(app, "sendEvent:", event);
    }
    input_poll();   // Xbox pads (GameController's objects are the main thread's)
    update_cursor();
    // TOKI_WINDOW_SHOT_FRAME=N (development): the window's picture once the
    // game reaches frame N, into --screenshots DIR (window_N.png), since a
    // test can't press F10 or capture the screen without permission.
    // TOKI_WINDOW_SHOT_WITH=menu opens the Esc window at frame N (the game
    // pauses), =notify shows a notification; the picture is taken 0.5 s on.
    if !gw_shot_taken && runtime.screenshot_dir {
        at := env("TOKI_WINDOW_SHOT_FRAME");
        if at.count && runtime.libetc.vblanks >= cast(u32) string_to_int(at) {
            now := seconds_since_init();
            if !gw_shot_start {
                gw_shot_start = now;
                with := env("TOKI_WINDOW_SHOT_WITH");
                if with == "menu"    overlay_open_menu();
                if with == "notify"  game_notify("TV", CRT_PRESET_TITLES[cast(s64) crt_preset]);
            }
            if now - gw_shot_start >= 0.5 || !env("TOKI_WINDOW_SHOT_WITH").count {
                gw_shot_taken = true;
                name := tprint("%/window_%.png", runtime.screenshot_dir, at);
                if save_window_picture(name)  print("Saved the window's picture: %\n", name);
            }
        }
    }
    return !runtime.screen.quit;
}

// Fullscreen in its own Space (AppKit animates it; the delegate sets
// `fullscreen` when it's done). Kept for the next start.
toggle_fullscreen :: (save := true) {
    if !game_window.hwnd  return;
    gw_save_fullscreen = save;
    objc_send(game_window.hwnd, "toggleFullScreen:", cast(*void) null);
}

// The window at N times 240 points (4:3), fitted to its screen, kept
// centred where it is. Not while fullscreen or zoomed.
game_window_set_scale :: (scale: s32) {
    w := game_window.hwnd;
    if scale <= 0 || !w || game_window.fullscreen || objc_msg(w, "isZoomed", s8)  return;
    screen := objc_msg(w, "screen", *void);
    if !screen  screen = objc_msg(objc_class("NSScreen"), "mainScreen", *void);
    visible := objc_rect(screen, "visibleFrame");
    ch := 240.0 * cast(float64) scale; cw := ch * 4 / 3;
    cw, ch = fit_to_screen(cw, ch, visible);
    now := objc_rect(w, "frame");
    content := objc_msg(w, "contentRectForFrameRect:", NSRect, now);
    // The frame for the new content size, centred on the old one.
    extra_w := now.size.width - content.size.width;
    extra_h := now.size.height - content.size.height;
    nw := cw + extra_w; nh := ch + extra_h;
    x := now.origin.x + (now.size.width - nw) / 2;
    y := now.origin.y + (now.size.height - nh) / 2;
    x = clamp(x, visible.origin.x, max(visible.origin.x, visible.origin.x + visible.size.width - nw));
    y = clamp(y, visible.origin.y, max(visible.origin.y, visible.origin.y + visible.size.height - nh));
    objc_send(w, "setFrame:display:", NSRect.{.{x, y}, .{nw, nh}}, YES_);
    print("Window: % times 240 lines\n", scale);
}

#scope_file

gw_context:  #Context;
gw_view:     *void;
gw_shot_start: float64;   // TOKI_WINDOW_SHOT_WITH: when it was shown
gw_delegate: *void;
gw_timer:    *void;          // presents while AppKit runs its own loop (live resize)
gw_inside:   bool;           // the pointer is over the view
gw_cursor_hidden: bool;
gw_save_fullscreen := true;
gw_flags:    u64;            // the modifier flags last seen
gw_shot_taken: bool;

MASK_SHIFT   :: 1 << 17;
MASK_CONTROL :: 1 << 18;
MASK_OPTION  :: 1 << 19;
MASK_COMMAND :: 1 << 20;

backing_scale :: () -> float64 {
    if !game_window.hwnd  return 1;
    s := objc_msg(game_window.hwnd, "backingScaleFactor", float64);
    return ifx s > 0 then s else 1;
}

fit_to_screen :: (cw: float64, ch: float64, visible: NSRect) -> float64, float64 {
    w, h := cw, ch;
    max_h := visible.size.height * 0.9;
    max_w := visible.size.width * 0.95;
    if h > max_h { w = w * max_h / h; h = max_h; }
    if w > max_w { h = h * max_w / w; w = max_w; }
    return cast(float64) cast(s64) w, cast(float64) cast(s64) h;
}

update_game_size :: () {
    if !gw_view  return;
    bounds := objc_rect(gw_view, "bounds");
    scale := backing_scale();
    w := cast(s32) (bounds.size.width * scale + 0.5);
    h := cast(s32) (bounds.size.height * scale + 0.5);
    if w != game_window.width || h != game_window.height {
        game_window.width = w;
        game_window.height = h;
        game_window.resized = true;
    }
    layer := objc_msg(gw_view, "layer", *void);
    if layer  objc_send(layer, "setContentsScale:", scale);
}

// The game draws its own pointer while the mouse is its controller: the
// Mac's arrow is hidden over the view then. NSCursor's hide/unhide count,
// so they're kept in balance.
update_cursor :: () {
    want := game_window.mouse_mode && gw_inside && !overlay_menu_open();
    if want && !gw_cursor_hidden { objc_send(objc_class("NSCursor"), "hide"); gw_cursor_hidden = true; }
    else if !want && gw_cursor_hidden { objc_send(objc_class("NSCursor"), "unhide"); gw_cursor_hidden = false; }
}

// The event's place in view pixels, from the top left.
event_point :: (event: *void) -> s32, s32 {
    p := objc_msg(event, "locationInWindow", NSPoint);
    p = objc_msg(gw_view, "convertPoint:fromView:", NSPoint, p, cast(*void) null);
    bounds := objc_rect(gw_view, "bounds");
    scale := backing_scale();
    // Floored (a point left of the view is negative, not 0).
    fx := p.x * scale; fy := (bounds.size.height - p.y) * scale;
    x := cast(s32) fx; y := cast(s32) fy;
    if cast(float64) x > fx  x -= 1;
    if cast(float64) y > fy  y -= 1;
    return x, y;
}

keyboard_update :: () {
    b: u16;
    for down, vk: controllers.keys_down  if down  b |= key_buttons(cast(u32) vk);
    controllers.keyboard = b;
}

// A key the game (or a hotkey) may use went down.
key_down :: (vk: u32, repeat: bool) {
    if vk == 0 || vk >= 256  return;
    hotkey := hotkey_of(vk);
    if hotkey >= 0 {
        controllers.keys_down[vk] = true;
        if !repeat  hotkey_pressed(cast(Hotkey) hotkey);
        return;
    }
    pressed := key_buttons(vk);
    if pressed {
        controllers.keys_down[vk] = true;
        keyboard_update();
        controllers.keyboard_tapped |= pressed;
        mouse_mode_off();
    }
}

key_up :: (vk: u32) {
    if vk == 0 || vk >= 256 || !controllers.keys_down[vk]  return;
    controllers.keys_down[vk] = false;
    keyboard_update();
}

release_everything :: () {
    input_release_all();
    game_window.mouse_buttons = 0;
    gw_flags = 0;
}

screenshot :: () {
    if !runtime.screenshot_dir  return;
    runtime.screenshot_count += 1;
    lock(*runtime.screen.lock);
    name := tprint("shot_%.png", formatInt(runtime.screenshot_count, minimum_digits = 4));
    // TOKI_BEAM_SHOTS=1 (development): each refresh of the beam simulator;
    // TOKI_WINDOW_SHOTS=1: the window as it's shown.
    if env("TOKI_BEAM_SHOTS") == "1" && beam_wanted() {
        print("Saved % beam refreshes\n", save_beam_pictures(runtime.screenshot_dir, cast(float) pacing.beam_fph));
    } else if env("TOKI_WINDOW_SHOTS") == "1" { if save_window_picture(tprint("%/%", runtime.screenshot_dir, name))  print("Saved the window's picture: %\n", name); }
    else save_screenshot(tprint("%/%", runtime.screenshot_dir, name));
    unlock(*runtime.screen.lock);
    game_notify("Screenshot", name);
}

// --- The view's and the delegate's methods (AppKit calls these) ---

view_key_down :: (self: *void, cmd: *void, event: *void) #c_call {
    push_context gw_context {
        flags := objc_msg(event, "modifierFlags", u64);
        if flags & MASK_COMMAND {
            // Ctrl+Cmd+F: fullscreen, as in Mac apps. Other Cmd keys belong
            // to the menu (they reach here only when no item took them).
            vk := mac_keycode_to_vk(objc_msg(event, "keyCode", u16));
            if vk == 0x46 && (flags & MASK_CONTROL) { if !objc_msg(event, "isARepeat", s8)  toggle_fullscreen(); }
            else if overlay_menu_open()  overlay_event(event);   // Cmd+C, Cmd+V... in the Esc window's notes
            return;
        }
        if overlay_event(event)  return;   // Esc, and every key while its window is open
        vk := mac_keycode_to_vk(objc_msg(event, "keyCode", u16));
        repeat := objc_msg(event, "isARepeat", s8) != 0;
        if vk == {
          case 0x7A;   // F11
            if !repeat  toggle_fullscreen();
            return;
          case 0x73;   // F4: the next TV, Shift+F4 its curvature
            if !repeat { if flags & MASK_SHIFT  present_toggle_curvature(); else present_next_crt(); }
            return;
          case 0x74;   // F5: its colour temperature
            if !repeat  present_next_white();
            return;
          case 0x79;   // F10: a screenshot
            if !repeat  screenshot();
            return;
        }
        key_down(vk, repeat);
    }
}

view_key_up :: (self: *void, cmd: *void, event: *void) #c_call {
    push_context gw_context {
        if overlay_event(event)  return;
        key_up(mac_keycode_to_vk(objc_msg(event, "keyCode", u16)));
    }
}

// Shift, Control and Option: down or up by their flag (either side).
view_flags_changed :: (self: *void, cmd: *void, event: *void) #c_call {
    push_context gw_context {
        flags := objc_msg(event, "modifierFlags", u64);
        if overlay_event(event) { gw_flags = flags; return; }
        MASKS :: u64.[MASK_SHIFT, MASK_CONTROL, MASK_OPTION];
        VKS   :: u32.[0x10, 0x11, 0x12];   // VK_SHIFT, VK_CONTROL, VK_MENU
        for mask, i: MASKS {
            vk := VKS[i];
            was := (gw_flags & mask) != 0;
            now := (flags & mask) != 0;
            if now && !was  key_down(vk, false);
            else if !now && was  key_up(vk);
        }
        gw_flags = flags;
    }
}

view_mouse_moved :: (self: *void, cmd: *void, event: *void) #c_call {
    push_context gw_context {
        x, y := event_point(event);
        moved := iabs(x - game_window.mouse_x) + iabs(y - game_window.mouse_y);
        game_window.mouse_x = x;
        game_window.mouse_y = y;
        gw_inside = true;
        if overlay_event(event) { overlay_cursor(); return; }
        // A real move, not a nudge: a twentieth of the window's height.
        if game_settings.mouse && !game_window.mouse_mode {
            game_window.mouse_travel += moved;
            if game_window.mouse_travel > max(game_window.height / 20, 8)  mouse_mode_on();
        }
    }
}

view_mouse_exited :: (self: *void, cmd: *void, event: *void) #c_call {
    push_context gw_context { gw_inside = false; overlay_event(event); }
}

mouse_button :: (event: *void, button: u8, down: bool) {
    if overlay_event(event) { game_window.mouse_buttons = 0; return; }
    if down {
        if !game_settings.mouse  return;
        game_window.mouse_x, game_window.mouse_y = event_point(event);
        mouse_mode_on();
        game_window.mouse_buttons |= button;
    } else {
        game_window.mouse_buttons &= ~button;
    }
}

view_left_down  :: (self: *void, cmd: *void, event: *void) #c_call { push_context gw_context { mouse_button(event, MOUSE_LEFT, true); } }
view_left_up    :: (self: *void, cmd: *void, event: *void) #c_call { push_context gw_context { mouse_button(event, MOUSE_LEFT, false); } }
view_right_down :: (self: *void, cmd: *void, event: *void) #c_call { push_context gw_context { mouse_button(event, MOUSE_RIGHT, true); } }
view_right_up   :: (self: *void, cmd: *void, event: *void) #c_call { push_context gw_context { mouse_button(event, MOUSE_RIGHT, false); } }

view_scroll :: (self: *void, cmd: *void, event: *void) #c_call { push_context gw_context { overlay_event(event); } }   // only the Esc window scrolls

view_yes :: (self: *void, cmd: *void) -> s8 #c_call { return YES_; }
view_no  :: (self: *void, cmd: *void) -> s8 #c_call { return NO_; }
view_yes_for :: (self: *void, cmd: *void, event: *void) -> s8 #c_call { return YES_; }

delegate_should_close :: (self: *void, cmd: *void, sender: *void) -> s8 #c_call {
    push_context gw_context { overlay_quit_game(); }
    return NO_;   // the runtime ends the process once the cards are written
}

delegate_should_terminate :: (self: *void, cmd: *void, sender: *void) -> u64 #c_call {
    push_context gw_context { overlay_quit_game(); }
    return 0;     // NSTerminateCancel: the same way out as closing the window
}

delegate_resized :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context gw_context { update_game_size(); }
}

delegate_resigned_key :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context gw_context { release_everything(); }
}

delegate_entered_fullscreen :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context gw_context { fullscreen_changed(true); }
}

delegate_exited_fullscreen :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context gw_context { fullscreen_changed(false); }
}

fullscreen_changed :: (on: bool) {
    game_window.fullscreen = on;
    update_game_size();
    game_window.resized = true;
    print("Fullscreen: % (%x%)\n", ifx on then "on" else "off", game_window.width, game_window.height);
    if gw_save_fullscreen && game_settings.fullscreen != on {
        game_settings.fullscreen = on;
        game_settings_save();
    }
    gw_save_fullscreen = true;
}

// AppKit runs its own loop while the window is resized by hand: a timer
// keeps the picture coming meanwhile.
delegate_live_start :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context gw_context {
        if gw_timer  return;
        gw_timer = objc_msg(objc_class("NSTimer"), "timerWithTimeInterval:target:selector:userInfo:repeats:", *void,
                            cast(float64) (1.0 / 60), gw_delegate, objc_sel("tick:"), cast(*void) null, YES_);
        loop := objc_msg(objc_class("NSRunLoop"), "currentRunLoop", *void);
        objc_send(loop, "addTimer:forMode:", gw_timer, ns_string("kCFRunLoopCommonModes"));
    }
}

// A size the player gave it by hand is its size next time (in points).
delegate_live_end :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context gw_context {
        if gw_timer { objc_send(gw_timer, "invalidate"); gw_timer = null; }
        if game_window.fullscreen || objc_msg(game_window.hwnd, "isZoomed", s8)  return;
        bounds := objc_rect(gw_view, "bounds");
        w := cast(s32) bounds.size.width; h := cast(s32) bounds.size.height;
        if w > 0 && h > 0 && (w != game_settings.window_w || h != game_settings.window_h) {
            game_settings.window_w = w;
            game_settings.window_h = h;
            game_settings_save();
        }
    }
}

delegate_tick :: (self: *void, cmd: *void, timer: *void) #c_call {
    push_context gw_context {
        update_game_size();
        present_frame();
        reset_temporary_storage();
    }
}

define_game_classes :: () {
    if objc_class("TokiGameView")  return;
    objc_define_class("TokiGameView".data, "NSView", (c: *void) {
        objc_add_method(c, "acceptsFirstResponder", xx view_yes, "c@:");
        objc_add_method(c, "acceptsFirstMouse:", xx view_yes_for, "c@:@");
        objc_add_method(c, "isOpaque", xx view_yes, "c@:");
        objc_add_method(c, "wantsUpdateLayer", xx view_yes, "c@:");
        objc_add_method(c, "mouseDownCanMoveWindow", xx view_no, "c@:");
        objc_add_method(c, "keyDown:", xx view_key_down, "v@:@");
        objc_add_method(c, "keyUp:", xx view_key_up, "v@:@");
        objc_add_method(c, "flagsChanged:", xx view_flags_changed, "v@:@");
        objc_add_method(c, "mouseMoved:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "mouseDragged:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "rightMouseDragged:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "mouseEntered:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "mouseExited:", xx view_mouse_exited, "v@:@");
        objc_add_method(c, "mouseDown:", xx view_left_down, "v@:@");
        objc_add_method(c, "mouseUp:", xx view_left_up, "v@:@");
        objc_add_method(c, "rightMouseDown:", xx view_right_down, "v@:@");
        objc_add_method(c, "rightMouseUp:", xx view_right_up, "v@:@");
        objc_add_method(c, "scrollWheel:", xx view_scroll, "v@:@");
    });
    objc_define_class("TokiGameDelegate".data, "NSObject", (c: *void) {
        objc_add_method(c, "windowShouldClose:", xx delegate_should_close, "c@:@");
        objc_add_method(c, "applicationShouldTerminate:", xx delegate_should_terminate, "Q@:@");
        objc_add_method(c, "windowDidResize:", xx delegate_resized, "v@:@");
        objc_add_method(c, "windowDidChangeBackingProperties:", xx delegate_resized, "v@:@");
        objc_add_method(c, "windowDidResignKey:", xx delegate_resigned_key, "v@:@");
        objc_add_method(c, "windowDidEnterFullScreen:", xx delegate_entered_fullscreen, "v@:@");
        objc_add_method(c, "windowDidExitFullScreen:", xx delegate_exited_fullscreen, "v@:@");
        objc_add_method(c, "windowWillStartLiveResize:", xx delegate_live_start, "v@:@");
        objc_add_method(c, "windowDidEndLiveResize:", xx delegate_live_end, "v@:@");
        objc_add_method(c, "tick:", xx delegate_tick, "v@:@");
    });
}

// The menu bar: the app's menu (Hide, Quit) and View ▸ Enter Full Screen.
make_game_menu :: (app: *void) {
    bar := objc_make("NSMenu");
    add_menu :: (title: string) -> *void #expand {
        item := objc_make("NSMenuItem");
        objc_send(bar, "addItem:", item);
        menu := objc_msg(objc_msg(objc_class("NSMenu"), "alloc", *void), "initWithTitle:", *void, ns_string(title));
        objc_send(item, "setSubmenu:", menu);
        objc_send(menu, "release");
        objc_send(item, "release");
        return menu;
    }
    add :: (menu: *void, text: string, action: *void, key: string, mask: u64 = MASK_COMMAND) {
        it := objc_msg(objc_msg(objc_class("NSMenuItem"), "alloc", *void), "initWithTitle:action:keyEquivalent:", *void, ns_string(text), action, ns_string(key));
        objc_send(it, "setKeyEquivalentModifierMask:", mask);
        objc_send(menu, "addItem:", it);
        objc_send(it, "release");
    }
    app_menu := add_menu("Tokimeki Memorial");
    add(app_menu, "Hide Tokimeki Memorial", objc_sel("hide:"), "h");
    add(app_menu, "Quit Tokimeki Memorial", objc_sel("terminate:"), "q");
    view_menu := add_menu("View");
    add(view_menu, "Enter Full Screen", objc_sel("toggleFullScreen:"), "f", MASK_COMMAND | MASK_CONTROL);
    objc_send(app, "setMainMenu:", bar);
    objc_send(bar, "release");
}
