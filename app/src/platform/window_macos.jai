// The app window on macOS (AppKit): the same procedures, `Input` fields and
// globals as window_windows.jai. A titled window with a transparent,
// full-size title bar and no traffic lights, so the app draws its own
// chrome as on Windows while macOS keeps the shadow, the rounded corners
// and resizing at the edges. Sizes are physical pixels (backing pixels),
// as on Windows; `window_dpi` is 96 times the screen's backing scale, so a
// Retina screen lays the UI out at 2x.
//
// Keys: Command stands for Ctrl (Cmd+C copies), Option for Alt (Option
// alone opens a menu bar, Option+letter is a mnemonic), Cmd+W for Alt+F4.
// `vk_pressed` is the Windows virtual-key code of the key (mac_keycode_to_vk),
// so key bindings saved in settings.ini mean the same key on both systems.

Key :: enum u8 { NONE; TAB; ENTER; SPACE; ESCAPE; LEFT; RIGHT; UP; DOWN; O; F5; BACKSPACE; DELETE; HOME; END; V; A; C; X; Z; F2; MENU; S; N; F4; F10; ALT; F1; F3; PAGE_UP; PAGE_DOWN; F; H; W; }

Input :: struct {
    mouse_x, mouse_y:   float;     // physical pixels, client area
    mouse_inside:       bool;
    mouse_down:         bool;
    mouse_pressed:      bool;      // this frame
    mouse_released:     bool;      // this frame
    right_pressed:      bool;      // the right button, this frame
    right_released:     bool;
    shift, ctrl, alt:   bool;
    alt_char:           u8;        // Alt+letter this frame (lower case): a menu's mnemonic
    alt_alone:          bool;      // Alt went down with no other key yet: its release activates the menu bar
    keys:               [16] Key;  // pressed this frame
    key_count:          s64;
    vk_pressed:         u32;       // the last key pressed this frame, as its Windows virtual-key code (any key)
    text:               [64] u8;   // typed this frame (UTF-8)
    text_count:         s64;
    high_surrogate:     u32;       // (Windows only)
    wheel:              float;     // mouse wheel notches this frame, up positive

    drag_hover:         bool;      // a file is being dragged over the window
    drag_name:          string;    // its name (first file)
    drag_x, drag_y:     float;
    dropped:            string;    // full path of a file just dropped, "" if none

    closing:            bool;
    close_requested:    bool;      // the window's close button, Cmd+Q, Cmd+W: the app may ask first (app_request_close)
    focused:            bool = true;
}

input: Input;
window_handle: *void;              // the NSWindow
window_dpi: u32 = 96;
window_w, window_h: s64;           // client size, physical pixels
window_minimized: bool;
window_maximized: bool;

// Set by the UI each frame: the draggable title bar height and the rects in
// it that are buttons (physical pixels).
chrome_caption_height: float;
chrome_buttons: [8] Rect;
chrome_button_count: s64;
Cursor_Kind :: enum u8 { ARROW; HAND; IBEAM; SIZE_WE; SIZE_NS; SIZE_NWSE; SIZE_NESW; }
chrome_cursor: Cursor_Kind;

// Called whenever the window needs a frame right away (resize).
window_frame_callback: () -> ();
// True while the window is being resized: frames are then presented with
// the window's new size in the same transaction (renderer_frame).
window_live_resize: bool;
last_size_time: float64 = -10;

window_resizing :: () -> bool {
    return window_live_resize || seconds_since_init() - last_size_time < 0.25;
}
resize_buffers_ms, resize_frame_ms: float64;

ui_scale :: () -> float { return window_dpi / 96.0; }

#scope_file
saved_context: #Context;
content_view: *void;
delegate: *void;            // the window's and the application's delegate
resize_timer: *void;
cursor_shown: Cursor_Kind = 255;
minimize_requested: bool;

libsystem_w :: #library,system "libSystem";
pthread_main_np :: () -> s32 #foreign libsystem_w;

MASK_SHIFT   :: 1 << 17;
MASK_CONTROL :: 1 << 18;
MASK_OPTION  :: 1 << 19;
MASK_COMMAND :: 1 << 20;

#scope_export

window_create :: (title: string, logical_w: s32, logical_h: s32) -> bool {
    saved_context = context;
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);

    app := objc_msg(objc_class("NSApplication"), "sharedApplication", *void);
    objc_msg(app, "setActivationPolicy:", s8, cast(s64) 0 /* Regular */);
    define_classes();
    delegate = objc_make("TokiDelegate");
    objc_send(app, "setDelegate:", delegate);
    make_menu(app, title);
    objc_send(app, "finishLaunching");

    // Size for the main screen, centred in its visible area (points).
    screen := objc_msg(objc_class("NSScreen"), "mainScreen", *void);
    visible := objc_rect(screen, "visibleFrame");
    w := min(cast(float64) logical_w, visible.size.width);
    h := min(cast(float64) logical_h, visible.size.height);
    rect := NSRect.{.{visible.origin.x + (visible.size.width - w) / 2, visible.origin.y + (visible.size.height - h) / 2}, .{w, h}};

    style: u64 = 1 /* Titled */ | 2 /* Closable */ | 4 /* Miniaturizable */ | 8 /* Resizable */ | (1 << 15) /* FullSizeContentView */;
    window := objc_msg(objc_class("NSWindow"), "alloc", *void);
    window = objc_msg(window, "initWithContentRect:styleMask:backing:defer:", *void, rect, style, cast(u64) 2 /* Buffered */, NO_);
    if !window  return false;
    window_handle = window;
    objc_send(window, "setReleasedWhenClosed:", NO_);
    objc_send(window, "setTitle:", ns_string(title));
    objc_send(window, "setTitlebarAppearsTransparent:", YES_);
    objc_send(window, "setTitleVisibility:", cast(s64) 1 /* Hidden */);
    for b: 0..2 {   // close, miniaturize, zoom: the app draws its own
        button := objc_msg(window, "standardWindowButton:", *void, cast(u64) b);
        if button  objc_send(button, "setHidden:", YES_);
    }
    objc_send(window, "setContentMinSize:", NSSize.{720, 640});
    // Until Metal draws, the window shows the backdrop color (#FFEAF2).
    color := objc_msg(objc_class("NSColor"), "colorWithSRGBRed:green:blue:alpha:", *void, cast(float64) 1, cast(float64) (0xEA / 255.0), cast(float64) (0xF2 / 255.0), cast(float64) 1);
    objc_send(window, "setBackgroundColor:", color);
    objc_send(window, "setAcceptsMouseMovedEvents:", YES_);
    objc_send(window, "setDelegate:", delegate);
    objc_send(window, "setCollectionBehavior:", cast(u64) (1 << 7) /* FullScreenPrimary */);

    view := objc_msg(objc_class("TokiView"), "alloc", *void);
    view = objc_msg(view, "initWithFrame:", *void, NSRect.{.{0, 0}, .{w, h}});
    content_view = view;
    objc_send(window, "setContentView:", view);
    objc_send(window, "makeFirstResponder:", view);
    area := objc_msg(objc_class("NSTrackingArea"), "alloc", *void);
    area = objc_msg(area, "initWithRect:options:owner:userInfo:", *void, NSRect.{}, cast(u64) (0x01 | 0x02 | 0x04 | 0x80 | 0x200), view, cast(*void) null);
    objc_send(view, "addTrackingArea:", area);
    objc_send(area, "release");
    types := objc_msg(objc_class("NSArray"), "arrayWithObject:", *void, ns_string("public.file-url"));
    objc_send(view, "registerForDraggedTypes:", types);

    update_size();
    return true;
}

window_hide :: () { objc_send(window_handle, "orderOut:", cast(*void) null); }

window_show :: () {
    objc_send(window_handle, "makeKeyAndOrderFront:", cast(*void) null);
    bring_to_front();
    input.focused = objc_msg(window_handle, "isKeyWindow", s8) != 0;
}

// Started from a terminal, the app isn't the active one: ask to be.
bring_to_front :: () {
    app := objc_msg(objc_class("NSApplication"), "sharedApplication", *void);
    objc_send(app, "activateIgnoringOtherApps:", YES_);
}

// The window and its view after the app is done with them.
window_destroy :: () {
    if !window_handle  return;
    objc_send(window_handle, "orderOut:", cast(*void) null);
    objc_send(window_handle, "close");
}

// Handles pending events. When `wait` is set, sleeps until there is input
// (or `timeout_ms`).
window_pump :: (wait: bool, timeout_ms: u32 = 0xFFFFFFFF) {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    app := objc_msg(objc_class("NSApplication"), "sharedApplication", *void);
    date_class := objc_class("NSDate");
    until: *void;
    if !wait                        until = objc_msg(date_class, "distantPast", *void);
    else if timeout_ms == 0xFFFFFFFF until = objc_msg(date_class, "distantFuture", *void);
    else                            until = objc_msg(date_class, "dateWithTimeIntervalSinceNow:", *void, cast(float64) timeout_ms / 1000);
    mode := ns_string("kCFRunLoopDefaultMode");
    while true {
        event := objc_msg(app, "nextEventMatchingMask:untilDate:inMode:dequeue:", *void, cast(u64) 0xFFFF_FFFF_FFFF_FFFF, until, mode, YES_);
        if !event  break;
        objc_send(app, "sendEvent:", event);
        until = objc_msg(date_class, "distantPast", *void);
    }
    update_cursor();
}

// Clears the per-frame input edges; call after the UI used them.
input_end_frame :: () {
    input.mouse_pressed = false;
    input.mouse_released = false;
    input.right_pressed = false;
    input.right_released = false;
    input.key_count = 0;
    input.vk_pressed = 0;
    input.alt_char = 0;
    input.text_count = 0;
    input.wheel = 0;
    input.dropped = "";
}

// Minimizing is done between frames (window_apply_requests), as on Windows.
window_minimize :: () { minimize_requested = true; }

window_apply_requests :: () {
    if minimize_requested { minimize_requested = false; objc_send(window_handle, "miniaturize:", cast(*void) null); }
}

window_release_input :: () {
    input.mouse_down = false;
    input.shift = false;
    input.ctrl = false;
    input.alt = false;
    input.alt_alone = false;
}

// An event of another view (the game's, while its Esc window is open:
// game_menu.jai) for the UI's `input`, as if it were this window's.
input_handle_event :: (event: *void, view: *void) -> bool {
    saved_view, saved_window := content_view, window_handle;
    content_view = view;
    window_handle = objc_msg(view, "window", *void);
    defer { content_view = saved_view; window_handle = saved_window; }
    type := objc_msg(event, "type", u64);
    if type == {
      case 1;  on_mouse_down(event);
      case 2;  on_mouse_up(event);
      case 3;  on_right_down(event);
      case 4;  on_right_up(event);
      case 5; #through; case 6; #through; case 7; #through; case 8; on_mouse_moved(event);
      case 9;  on_mouse_exited(event);
      case 10; on_key_down(event);
      case 12; on_flags_changed(event);
      case 22; on_scroll(event);
      case;    return false;
    }
    return true;
}

// Where the mouse is over another view, in its pixels (input_handle_event).
input_mouse_over :: (view: *void) {
    saved_view, saved_window := content_view, window_handle;
    content_view = view;
    window_handle = objc_msg(view, "window", *void);
    defer { content_view = saved_view; window_handle = saved_window; }
    screen := objc_msg(objc_class("NSEvent"), "mouseLocation", NSPoint);
    in_window := objc_msg(window_handle, "convertPointFromScreen:", NSPoint, screen);
    input.mouse_x, input.mouse_y = view_point(in_window);
    bounds := objc_rect(view, "bounds");
    scale := objc_msg(window_handle, "backingScaleFactor", float64);
    input.mouse_inside = input.mouse_x >= 0 && input.mouse_y >= 0 && input.mouse_x < bounds.size.width * scale && input.mouse_y < bounds.size.height * scale;
}

// The cursor the UI asked for this frame (chrome_cursor), shown.
input_show_cursor :: () { update_cursor(); }

window_toggle_maximize :: () { objc_send(window_handle, "zoom:", cast(*void) null); }
window_close :: () { input.close_requested = true; }

window_focus_popup :: () {}   // the open panel is modal: it stays in front by itself

window_restore :: () {
    if objc_msg(window_handle, "isMiniaturized", s8)  objc_send(window_handle, "deminiaturize:", cast(*void) null);
    objc_send(window_handle, "makeKeyAndOrderFront:", cast(*void) null);
    bring_to_front();
}

shell_requests_pending :: () -> bool { return false; }   // NSWorkspace calls return at once
com_thread_begin :: () {}
com_thread_end   :: () {}

// A message box of the system's (before or without the window).
Message_Kind :: enum u8 { ERROR; INFO; QUESTION; }
os_message_box :: (title: string, text: string, kind: Message_Kind) -> yes: bool {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    objc_msg(objc_class("NSApplication"), "sharedApplication", *void);
    alert := objc_make("NSAlert");
    defer objc_send(alert, "release");
    objc_send(alert, "setMessageText:", ns_string(title));
    objc_send(alert, "setInformativeText:", ns_string(text));
    objc_send(alert, "setAlertStyle:", cast(u64) ifx kind == .ERROR then 2 /* Critical */ else 1 /* Informational */);
    if kind == .QUESTION {
        objc_msg(alert, "addButtonWithTitle:", *void, ns_string("Yes"));
        objc_msg(alert, "addButtonWithTitle:", *void, ns_string("No"));
    }
    bring_to_front();
    return objc_msg(alert, "runModal", s64) == 1000 /* first button */;
}

// The screen the window is on, in physical pixels, and the height of its
// visible area (without the menu bar and the Dock). 0s if unknown.
monitor_size :: () -> w: s64, h: s64, work_h: s64 {
    screen := ifx window_handle then objc_msg(window_handle, "screen", *void) else null;
    if !screen  screen = objc_msg(objc_class("NSScreen"), "mainScreen", *void);
    if !screen  return 0, 0, 0;
    frame := objc_rect(screen, "frame");
    visible := objc_rect(screen, "visibleFrame");
    scale := objc_msg(screen, "backingScaleFactor", float64);
    return cast(s64) (frame.size.width * scale), cast(s64) (frame.size.height * scale), cast(s64) (visible.size.height * scale);
}

// --- File and folder pickers ---

// Returns the chosen path, "" if cancelled. Called on a worker thread
// (ui/tasks.jai): AppKit's panel runs on the main thread, which this waits
// for (performSelectorOnMainThread wakes it from window_pump's wait).
pick_file :: (title: string, start_folder: string, pick_folder := false, cards := false, translations := false) -> string {
    picker = .{title = title, start_folder = start_folder, pick_folder = pick_folder, cards = cards, translations = translations};
    if pthread_main_np() {
        run_picker();
    } else {
        objc_send(delegate, "performSelectorOnMainThread:withObject:waitUntilDone:", objc_sel("pickFile:"), cast(*void) null, YES_);
    }
    result := picker.result;
    picker = .{};
    return result;
}

// --- Shell helpers ---

// Shows the file in a Finder window, selected.
show_in_explorer :: (path: string) {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    url := objc_msg(objc_class("NSURL"), "fileURLWithPath:", *void, ns_string(path));
    urls := objc_msg(objc_class("NSArray"), "arrayWithObject:", *void, url);
    objc_send(workspace(), "activateFileViewerSelectingURLs:", urls);
}

open_url :: (url: string) {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    u := objc_msg(objc_class("NSURL"), "URLWithString:", *void, ns_string(url));
    if u  objc_msg(workspace(), "openURL:", s8, u);
}

// Opens a folder in the Finder, creating it first if needed.
open_folder :: (path: string) {
    make_directory_if_it_does_not_exist(path, recursive = true);
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    url := objc_msg(objc_class("NSURL"), "fileURLWithPath:", *void, ns_string(path));
    objc_msg(workspace(), "openURL:", s8, url);
}

Known_Folder :: enum { DOWNLOADS; DESKTOP; DOCUMENTS; APPDATA; }

known_folder :: (which: Known_Folder) -> string {
    home_c := getenv("HOME");
    if !home_c  return "";
    home := to_string(home_c);
    if which == {
      case .DOWNLOADS; return tprint("%/Downloads", home);
      case .DESKTOP;   return tprint("%/Desktop", home);
      case .DOCUMENTS; return tprint("%/Documents", home);
      case .APPDATA;   return tprint("%/Library/Application Support", home);
    }
    return "";
}

#scope_file

Picker :: struct {
    title, start_folder: string;
    pick_folder, cards, translations: bool;
    result: string;
}
picker: Picker;

workspace :: () -> *void { return objc_msg(objc_class("NSWorkspace"), "sharedWorkspace", *void); }

run_picker :: () {
    pool := objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    p := *picker;
    panel := objc_msg(objc_class("NSOpenPanel"), "openPanel", *void);
    objc_send(panel, "setMessage:", ns_string(p.title));
    objc_send(panel, "setCanChooseFiles:", ifx p.pick_folder then NO_ else YES_);
    objc_send(panel, "setCanChooseDirectories:", ifx p.pick_folder then YES_ else NO_);
    objc_send(panel, "setAllowsMultipleSelection:", NO_);
    if !p.pick_folder {
        CARD_TYPES :: string.["mcd", "mcr", "gme"];
        DISC_TYPES :: string.["cue", "bin"];
        names: [] string = DISC_TYPES;
        TKP_TYPES :: string.["tkp"];
        if p.cards  names = CARD_TYPES;
        if p.translations  names = TKP_TYPES;
        list := objc_msg(objc_class("NSMutableArray"), "array", *void);
        for names  objc_send(list, "addObject:", ns_string(it));
        objc_send(panel, "setAllowedFileTypes:", list);
    }
    if p.start_folder.count && os_path_kind(p.start_folder) == .DIRECTORY {
        url := objc_msg(objc_class("NSURL"), "fileURLWithPath:isDirectory:", *void, ns_string(p.start_folder), YES_);
        objc_send(panel, "setDirectoryURL:", url);
    }
    bring_to_front();
    if objc_msg(panel, "runModal", s64) != 1 /* NSModalResponseOK */  return;
    url := objc_msg(panel, "URL", *void);
    if !url  return;
    p.result = copy_string(from_ns_string(objc_msg(url, "path", *void)));
}

push_key :: (k: Key) {
    if input.key_count < input.keys.count { input.keys[input.key_count] = k; input.key_count += 1; }
}

push_vk :: (vk: u32) {
    if vk == {
      case 0x70; push_key(.F1);
      case 0x71; push_key(.F2);
      case 0x72; push_key(.F3);
      case 0x73; push_key(.F4);
      case 0x74; push_key(.F5);
      case 0x79; push_key(.F10);
      case 0x21; push_key(.PAGE_UP);
      case 0x22; push_key(.PAGE_DOWN);
      case 0x46; push_key(.F);
      case 0x48; push_key(.H);
      case 0x57; push_key(.W);
      case 0x09; push_key(.TAB);
      case 0x0D; push_key(.ENTER);
      case 0x20; push_key(.SPACE);
      case 0x1B; push_key(.ESCAPE);
      case 0x25; push_key(.LEFT);
      case 0x27; push_key(.RIGHT);
      case 0x26; push_key(.UP);
      case 0x28; push_key(.DOWN);
      case 0x4F; push_key(.O);
      case 0x08; push_key(.BACKSPACE);
      case 0x2E; push_key(.DELETE);
      case 0x24; push_key(.HOME);
      case 0x23; push_key(.END);
      case 0x56; push_key(.V);
      case 0x41; push_key(.A);
      case 0x43; push_key(.C);
      case 0x58; push_key(.X);
      case 0x5A; push_key(.Z);
      case 0x53; push_key(.S);
      case 0x4E; push_key(.N);
    }
}

update_size :: () {
    if !window_handle || !content_view  return;
    bounds := objc_rect(content_view, "bounds");
    scale := objc_msg(window_handle, "backingScaleFactor", float64);
    if scale <= 0  scale = 1;
    window_dpi = cast(u32) (96 * scale + 0.5);
    window_w = cast(s64) (bounds.size.width * scale + 0.5);
    window_h = cast(s64) (bounds.size.height * scale + 0.5);
    window_maximized = objc_msg(window_handle, "isZoomed", s8) != 0;
    window_minimized = objc_msg(window_handle, "isMiniaturized", s8) != 0;
}

// A point in the window's coordinates (points, from the bottom left) as
// physical pixels in the view, from the top left.
view_point :: (p: NSPoint) -> float, float {
    local := objc_msg(content_view, "convertPoint:fromView:", NSPoint, p, cast(*void) null);
    bounds := objc_rect(content_view, "bounds");
    scale := objc_msg(window_handle, "backingScaleFactor", float64);
    return cast(float) (local.x * scale), cast(float) ((bounds.size.height - local.y) * scale);
}

set_mouse :: (event: *void) {
    input.mouse_x, input.mouse_y = view_point(objc_msg(event, "locationInWindow", NSPoint));
}

set_modifiers :: (flags: u64) {
    input.shift = (flags & MASK_SHIFT) != 0;
    input.ctrl  = (flags & (MASK_COMMAND | MASK_CONTROL)) != 0;
    input.alt   = (flags & MASK_OPTION) != 0;
}

update_cursor :: () {
    if !input.mouse_inside { cursor_shown = 255; return; }
    if chrome_cursor == cursor_shown  return;
    cursor_shown = chrome_cursor;
    c := objc_class("NSCursor");
    cursor: *void;
    diagonal :: (position: u64) -> *void #expand {
        if objc_msg(c, "respondsToSelector:", s8, objc_sel("frameResizeCursorFromPosition:inDirections:"))
            return objc_msg(c, "frameResizeCursorFromPosition:inDirections:", *void, position, cast(u64) 3);
        return objc_msg(c, "crosshairCursor", *void);
    }
    if chrome_cursor == {
      case .HAND;      cursor = objc_msg(c, "pointingHandCursor", *void);
      case .IBEAM;     cursor = objc_msg(c, "IBeamCursor", *void);
      case .SIZE_WE;   cursor = objc_msg(c, "resizeLeftRightCursor", *void);
      case .SIZE_NS;   cursor = objc_msg(c, "resizeUpDownCursor", *void);
      case .SIZE_NWSE; cursor = diagonal(3 /* TopLeft */);
      case .SIZE_NESW; cursor = diagonal(9 /* TopRight */);
      case;            cursor = objc_msg(c, "arrowCursor", *void);
    }
    if cursor  objc_send(cursor, "set");
}

in_caption :: (x: float, y: float) -> bool {
    if y >= chrome_caption_height  return false;
    for i: 0..chrome_button_count - 1  if contains(chrome_buttons[i], x, y)  return false;
    return true;
}

frame_now :: () {
    if window_frame_callback && !window_minimized  window_frame_callback();
}

// The first file in a drag's pasteboard, "" if none (temporary storage).
dragged_path :: (info: *void) -> string {
    board := objc_msg(info, "draggingPasteboard", *void);
    classes := objc_msg(objc_class("NSArray"), "arrayWithObject:", *void, objc_class("NSURL"));
    urls := objc_msg(board, "readObjectsForClasses:options:", *void, classes, cast(*void) null);
    if !urls || objc_msg(urls, "count", u64) == 0  return "";
    url := objc_msg(urls, "objectAtIndex:", *void, cast(u64) 0);
    if !objc_msg(url, "isFileURL", s8)  return "";
    return from_ns_string(objc_msg(url, "path", *void));
}

set_drag_point :: (info: *void) {
    input.drag_x, input.drag_y = view_point(objc_msg(info, "draggingLocation", NSPoint));
}

// --- The view's and the delegate's methods (AppKit calls these) ---

M :: #type (self: *void, cmd: *void, event: *void) #c_call;

view_mouse_down :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_mouse_down(event); } }
on_mouse_down :: (event: *void) {
    set_modifiers(objc_msg(event, "modifierFlags", u64));
    x, y := view_point(objc_msg(event, "locationInWindow", NSPoint));
    // Ctrl+click is a right click on a Mac.
    if objc_msg(event, "modifierFlags", u64) & MASK_CONTROL {
        input.mouse_x, input.mouse_y = x, y;
        input.mouse_inside = true;
        input.right_pressed = true;
        input.right_released = true;
        return;
    }
    if in_caption(x, y) {
        if objc_msg(event, "clickCount", s64) == 2  window_toggle_maximize();
        else  objc_send(window_handle, "performWindowDragWithEvent:", event);
        return;
    }
    input.mouse_inside = true;
    input.mouse_down = true;
    input.mouse_pressed = true;
    input.mouse_x, input.mouse_y = x, y;
}

view_mouse_up :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_mouse_up(event); } }
on_mouse_up :: (event: *void) {
    if !input.mouse_down  return;   // a drag of the title bar ended
    set_mouse(event);
    input.mouse_down = false;
    input.mouse_released = true;
}

view_mouse_moved :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_mouse_moved(event); } }
on_mouse_moved :: (event: *void) {
    set_mouse(event);
    input.mouse_inside = true;
    update_cursor();
}

view_mouse_exited :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_mouse_exited(event); } }
on_mouse_exited :: (event: *void) {
    if input.mouse_down  return;   // still dragging: the moves keep coming
    input.mouse_inside = false;
    input.mouse_x = -10000;
    input.mouse_y = -10000;
}

view_right_down :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_right_down(event); } }
on_right_down :: (event: *void) {
    set_mouse(event);
    input.mouse_inside = true;
    input.right_pressed = true;
}

view_right_up :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_right_up(event); } }
on_right_up :: (event: *void) {
    set_mouse(event);
    input.right_released = true;
}

view_scroll :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_scroll(event); } }
on_scroll :: (event: *void) {
    if objc_msg(event, "hasPreciseScrollingDeltas", s8) {
        // A trackpad or Magic Mouse: points, about 10 to a wheel notch.
        input.wheel += cast(float) (objc_msg(event, "scrollingDeltaY", float64) / 10);
    } else {
        input.wheel += cast(float) objc_msg(event, "scrollingDeltaY", float64);
    }
}

view_key_down :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_key_down(event); } }
on_key_down :: (event: *void) {
    flags := objc_msg(event, "modifierFlags", u64);
    set_modifiers(flags);
    input.alt_alone = false;
    code := objc_msg(event, "keyCode", u16);
    vk := mac_keycode_to_vk(code);
    repeat := objc_msg(event, "isARepeat", s8) != 0;
    if !repeat  input.vk_pressed = vk;
    command := (flags & MASK_COMMAND) != 0;
    option := (flags & MASK_OPTION) != 0;

    // Cmd+W: what Alt+F4 does on Windows (closes the active window).
    if command && vk == 0x57 { input.ctrl = false; input.alt = true; push_key(.F4); return; }
    // Shift+F10: the context menu, as on Windows.
    if vk == 0x79 && (flags & MASK_SHIFT) { push_key(.MENU); return; }
    // Option+letter: a menu's mnemonic (no text).
    if option && !command {
        if vk >= 0x41 && vk <= 0x5A { input.alt_char = cast(u8) (vk + 32); return; }
        if vk == 0x73 { push_key(.F4); return; }
    }
    push_vk(vk);
    if command || (flags & MASK_CONTROL) || option  return;

    // Typed text (the UI reads it only while a text field has the keyboard).
    chars := from_ns_string(objc_msg(event, "characters", *void));
    i := 0;
    while i < chars.count {
        c, n := utf8_char_at(chars, i);
        i += max(n, 1);
        if c < 32 || c == 127 || (c >= 0xF700 && c <= 0xF8FF)  continue;   // control characters and function keys
        for k: 0..n - 1  if input.text_count < input.text.count { input.text[input.text_count] = chars[i - n + k]; input.text_count += 1; }
    }
}

view_flags_changed :: (self: *void, cmd: *void, event: *void) #c_call { push_context saved_context { on_flags_changed(event); } }
on_flags_changed :: (event: *void) {
    flags := objc_msg(event, "modifierFlags", u64);
    was_alt := input.alt;
    set_modifiers(flags);
    code := objc_msg(event, "keyCode", u16);
    if code == 0x3A || code == 0x3D {   // Option
        if input.alt && !was_alt  input.alt_alone = true;
        else if !input.alt {
            if input.alt_alone  push_key(.ALT);   // pressed and released alone: the menu bar
            input.alt_alone = false;
        }
    } else {
        input.alt_alone = false;
    }
}

// The first UTF-8 character of s[i..] and its byte length.
utf8_char_at :: (s: string, i: s64) -> u32, s64 {
    b := cast(u32) s[i];
    if b < 0x80  return b, 1;
    n: s64 = ifx b >= 0xF0 then 4 else ifx b >= 0xE0 then 3 else 2;
    if i + n > s.count  return 0, s.count - i;
    c := b & (cast(u32) 0x3F >> cast(u32) (n - 1));
    for k: 1..n - 1  c = (c << 6) | (cast(u32) s[i + k] & 0x3F);
    return c, n;
}

view_cursor_update :: (self: *void, cmd: *void, event: *void) #c_call {
    push_context saved_context { cursor_shown = 255; update_cursor(); }
}

view_yes :: (self: *void, cmd: *void) -> s8 #c_call { return YES_; }
view_no  :: (self: *void, cmd: *void) -> s8 #c_call { return NO_; }
view_yes_for :: (self: *void, cmd: *void, event: *void) -> s8 #c_call { return YES_; }

view_drag_entered :: (self: *void, cmd: *void, info: *void) -> u64 #c_call {
    push_context saved_context {
        path := dragged_path(info);
        input.drag_hover = path.count > 0;
        free(input.drag_name);
        input.drag_name = copy_string(path_name(path));
        set_drag_point(info);
        return ifx path.count then cast(u64) 1 /* Copy */ else 0;
    }
}

view_drag_updated :: (self: *void, cmd: *void, info: *void) -> u64 #c_call {
    push_context saved_context {
        set_drag_point(info);
        return ifx input.drag_hover then cast(u64) 1 else 0;
    }
}

view_drag_exited :: (self: *void, cmd: *void, info: *void) #c_call {
    push_context saved_context { input.drag_hover = false; }
}

view_perform_drag :: (self: *void, cmd: *void, info: *void) -> s8 #c_call {
    push_context saved_context {
        path := dragged_path(info);
        input.drag_hover = false;
        if !path.count  return NO_;
        input.dropped = copy_string(path);
        bring_to_front();
        return YES_;
    }
}

delegate_should_close :: (self: *void, cmd: *void, sender: *void) -> s8 #c_call {
    push_context saved_context { input.close_requested = true; }
    return NO_;   // the app decides (app_request_close)
}

delegate_should_terminate :: (self: *void, cmd: *void, sender: *void) -> u64 #c_call {
    push_context saved_context { input.close_requested = true; }
    return 0;   // NSTerminateCancel: the app quits by itself once it's ready
}

delegate_became_key :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context { input.focused = true; frame_now(); }
}

delegate_resigned_key :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context { input.focused = false; window_release_input(); frame_now(); }
}

delegate_resized :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context {
        last_size_time = seconds_since_init();
        update_size();
        if window_minimized { window_release_input(); input.mouse_inside = false; }
        if window_w > 0 && window_h > 0  renderer_resize(window_w, window_h);
        was := window_live_resize;
        window_live_resize = true;
        frame_now();
        window_live_resize = was;
    }
}

delegate_mini :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context {
        update_size();
        if window_minimized { window_release_input(); input.mouse_inside = false; }
    }
}

delegate_backing :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context {
        update_size();
        if window_w > 0 && window_h > 0  renderer_resize(window_w, window_h);
        if window_handle && content_view {
            layer := objc_msg(content_view, "layer", *void);
            if layer  objc_send(layer, "setContentsScale:", objc_msg(window_handle, "backingScaleFactor", float64));
        }
        frame_now();
    }
}

delegate_live_start :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context {
        window_live_resize = true;
        // AppKit runs its own loop while resizing: keep animating.
        if !resize_timer {
            resize_timer = objc_msg(objc_class("NSTimer"), "timerWithTimeInterval:target:selector:userInfo:repeats:", *void,
                                    cast(float64) 0.008, delegate, objc_sel("tick:"), cast(*void) null, YES_);
            loop := objc_msg(objc_class("NSRunLoop"), "currentRunLoop", *void);
            objc_send(loop, "addTimer:forMode:", resize_timer, ns_string("kCFRunLoopCommonModes"));
        }
    }
}

delegate_live_end :: (self: *void, cmd: *void, note: *void) #c_call {
    push_context saved_context {
        window_live_resize = false;
        if resize_timer { objc_send(resize_timer, "invalidate"); resize_timer = null; }
    }
}

delegate_tick :: (self: *void, cmd: *void, timer: *void) #c_call {
    push_context saved_context { frame_now(); }
}

delegate_pick_file :: (self: *void, cmd: *void, unused: *void) #c_call {
    push_context saved_context { run_picker(); }
}

define_classes :: () {
    if objc_class("TokiView")  return;
    objc_define_class("TokiView".data, "NSView", (c: *void) {
        objc_add_method(c, "acceptsFirstResponder", xx view_yes, "c@:");
        objc_add_method(c, "acceptsFirstMouse:", xx view_yes_for, "c@:@");
        objc_add_method(c, "mouseDownCanMoveWindow", xx view_no, "c@:");
        objc_add_method(c, "isOpaque", xx view_yes, "c@:");
        objc_add_method(c, "wantsUpdateLayer", xx view_yes, "c@:");
        objc_add_method(c, "mouseDown:", xx view_mouse_down, "v@:@");
        objc_add_method(c, "mouseUp:", xx view_mouse_up, "v@:@");
        objc_add_method(c, "mouseDragged:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "mouseMoved:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "mouseEntered:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "mouseExited:", xx view_mouse_exited, "v@:@");
        objc_add_method(c, "rightMouseDown:", xx view_right_down, "v@:@");
        objc_add_method(c, "rightMouseUp:", xx view_right_up, "v@:@");
        objc_add_method(c, "rightMouseDragged:", xx view_mouse_moved, "v@:@");
        objc_add_method(c, "scrollWheel:", xx view_scroll, "v@:@");
        objc_add_method(c, "keyDown:", xx view_key_down, "v@:@");
        objc_add_method(c, "flagsChanged:", xx view_flags_changed, "v@:@");
        objc_add_method(c, "cursorUpdate:", xx view_cursor_update, "v@:@");
        objc_add_method(c, "draggingEntered:", xx view_drag_entered, "Q@:@");
        objc_add_method(c, "draggingUpdated:", xx view_drag_updated, "Q@:@");
        objc_add_method(c, "draggingExited:", xx view_drag_exited, "v@:@");
        objc_add_method(c, "performDragOperation:", xx view_perform_drag, "c@:@");
    });
    objc_define_class("TokiDelegate".data, "NSObject", (c: *void) {
        objc_add_method(c, "windowShouldClose:", xx delegate_should_close, "c@:@");
        objc_add_method(c, "applicationShouldTerminate:", xx delegate_should_terminate, "Q@:@");
        objc_add_method(c, "windowDidBecomeKey:", xx delegate_became_key, "v@:@");
        objc_add_method(c, "windowDidResignKey:", xx delegate_resigned_key, "v@:@");
        objc_add_method(c, "windowDidResize:", xx delegate_resized, "v@:@");
        objc_add_method(c, "windowDidMiniaturize:", xx delegate_mini, "v@:@");
        objc_add_method(c, "windowDidDeminiaturize:", xx delegate_mini, "v@:@");
        objc_add_method(c, "windowDidChangeBackingProperties:", xx delegate_backing, "v@:@");
        objc_add_method(c, "windowWillStartLiveResize:", xx delegate_live_start, "v@:@");
        objc_add_method(c, "windowDidEndLiveResize:", xx delegate_live_end, "v@:@");
        objc_add_method(c, "tick:", xx delegate_tick, "v@:@");
        objc_add_method(c, "pickFile:", xx delegate_pick_file, "v@:@");
    });
}

// The menu bar: the app's menu with Hide and Quit (Cmd+Q asks the app to
// close, as the window's close button does).
make_menu :: (app: *void, title: string) {
    bar := objc_make("NSMenu");
    item := objc_make("NSMenuItem");
    objc_send(bar, "addItem:", item);
    menu := objc_make("NSMenu");
    add :: (text: string, action: *void, key: string) #expand {
        it := objc_msg(objc_msg(objc_class("NSMenuItem"), "alloc", *void), "initWithTitle:action:keyEquivalent:", *void, ns_string(text), action, ns_string(key));
        objc_send(menu, "addItem:", it);
        objc_send(it, "release");
    }
    add(tprint("Hide %", title), objc_sel("hide:"), "h");
    add(tprint("Quit %", title), objc_sel("terminate:"), "q");
    objc_send(item, "setSubmenu:", menu);
    objc_send(app, "setMainMenu:", bar);
    objc_send(menu, "release");
    objc_send(item, "release");
    objc_send(bar, "release");
}
