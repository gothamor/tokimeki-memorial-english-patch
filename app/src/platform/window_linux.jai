// The app window on Linux: the same procedures, `Input` fields and globals
// as window_windows.jai and window_macos.jai, on Wayland or on X11, chosen
// when the window is made (docs/native-app.md "On Linux"):
//
//   - Wayland when WAYLAND_DISPLAY is set and libwayland-client loads
//     (linux/wayland_window.jai), else X11 (linux/x11_window.jai, also
//     XWayland). TOKI_VIDEO=x11 or wayland picks one.
//   - --screenshot draws offscreen with no display server at all (HEADLESS).
//
// The app draws its own chrome, as on the other systems: the window has no
// system frame; a press on the caption or an edge is handed to the window
// manager (X11's _NET_WM_MOVERESIZE, Wayland's xdg_toplevel.move/resize).
// Sizes are physical pixels; `window_dpi` is 96 times the desktop's scale
// (X11's Xft.dpi, Wayland's fractional or integer scale), as on Windows.
// `vk_pressed` is the Windows virtual-key code (linux_keys.jai), so key
// bindings saved in settings.ini mean the same key on every system.
//
// Every system library is opened with dlopen (native/src/platform/linux/):
// the program links only libc.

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
    close_requested:    bool;      // the window's close button, Alt+F4 from the system: the app may ask first (app_request_close)
    focused:            bool = true;
}

input: Input;
window_handle: *void;              // *Linux_Window (the renderer's surface comes from it)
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

// Called whenever the window needs a frame right away (a resize).
window_frame_callback: () -> ();
window_live_resize: bool;
last_size_time: float64 = -10;

window_resizing :: () -> bool {
    return window_live_resize || seconds_since_init() - last_size_time < 0.25;
}
resize_buffers_ms, resize_frame_ms: float64;

ui_scale :: () -> float { return window_dpi / 96.0; }

// No display server: --screenshot (gui.jai sets it before window_create).
window_headless: bool;

Linux_Backend :: enum u8 { NONE; X11; WAYLAND; HEADLESS; }

// What the renderer needs to make its surface (render/vulkan.jai).
Linux_Window :: struct {
    backend:    Linux_Backend;
    x_display:  *void;     // Display*
    x_window:   u64;
    x_visual:   u64;       // the window's visual id
    wl_display: *void;     // wl_display*
    wl_surface: *void;     // wl_surface*
    occluded:   bool;      // nothing of it is visible (X11's VisibilityNotify, Wayland: no frame callbacks)
}
linux_window: Linux_Window;

window_create :: (title: string, logical_w: s32, logical_h: s32) -> bool {
    window_handle = *linux_window;
    if window_headless {
        linux_window.backend = .HEADLESS;
        window_w, window_h = logical_w, logical_h;
        return true;
    }
    choice := getenv("TOKI_VIDEO");
    wanted := ifx choice then to_lower_copy(to_string(choice),, temp) else "";
    wayland_display := getenv("WAYLAND_DISPLAY");
    x_display := getenv("DISPLAY");
    problem: string;
    if wanted != "x11" && (wanted == "wayland" || (wayland_display && wayland_display[0])) {
        ok: bool;
        ok, problem = wl_window_create(title, logical_w, logical_h);
        if ok { linux_window.backend = .WAYLAND; return true; }
        print("Wayland: % (trying X11)\n", problem);
    }
    if wanted != "wayland" || problem.count {
        ok: bool;
        ok, problem = x11_window_create(title, logical_w, logical_h);
        if ok { linux_window.backend = .X11; return true; }
    }
    if !(wayland_display && wayland_display[0]) && !(x_display && x_display[0])
        problem = "No display: neither WAYLAND_DISPLAY nor DISPLAY is set. Start the app from your desktop.";
    log_error("Couldn't open the window: %", problem);
    return false;
}

window_hide :: () {
    if linux_window.backend == {
      case .X11;     x11_window_hide();
      case .WAYLAND; wl_window_hide();
    }
}

window_show :: () {
    if linux_window.backend == {
      case .X11;     x11_window_show();
      case .WAYLAND; wl_window_show();
    }
}

// Started from a terminal or another program, ask to be the active window.
bring_to_front :: () {
    if linux_window.backend == {
      case .X11;     x11_bring_to_front();
      case .WAYLAND; wl_bring_to_front();
    }
}

// The environment variable that lets a program this one starts bring its
// window to the front (name, value), or "" if there's none to give.
child_activation :: () -> string, string {
    if linux_window.backend == {
      case .X11;     return "DESKTOP_STARTUP_ID", x11_startup_id();
      case .WAYLAND;
        token := wl_activation_token_for_child();
        if token.count  return "XDG_ACTIVATION_TOKEN", token;
    }
    return "", "";
}

window_destroy :: () {
    if linux_window.backend == {
      case .X11;     x11_window_destroy();
      case .WAYLAND; wl_window_destroy();
    }
}

// Handles pending events. When `wait` is set, sleeps until there is input
// (or `timeout_ms`).
window_pump :: (wait: bool, timeout_ms: u32 = 0xFFFFFFFF) {
    if linux_window.backend == {
      case .X11;     x11_pump(wait, timeout_ms);
      case .WAYLAND; wl_pump(wait, timeout_ms);
      case;          if wait && timeout_ms != 0xFFFFFFFF  sleep_milliseconds(cast(s32) timeout_ms);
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
    if !minimize_requested  return;
    minimize_requested = false;
    if linux_window.backend == {
      case .X11;     x11_minimize();
      case .WAYLAND; wl_minimize();
    }
}

window_release_input :: () {
    input.mouse_down = false;
    input.shift = false;
    input.ctrl = false;
    input.alt = false;
    input.alt_alone = false;
}

// The cursor the UI asked for this frame (chrome_cursor), shown.
input_show_cursor :: () { update_cursor(); }

window_toggle_maximize :: () {
    if linux_window.backend == {
      case .X11;     x11_toggle_maximize();
      case .WAYLAND; wl_toggle_maximize();
    }
}

window_close :: () { input.close_requested = true; }

window_focus_popup :: () {}   // the pickers are their own windows (the portal's or zenity's)

window_restore :: () {
    if linux_window.backend == {
      case .X11;     x11_restore();
      case .WAYLAND; wl_restore();
    }
}

shell_requests_pending :: () -> bool { return shell_threads_running > 0; }
com_thread_begin :: () {}
com_thread_end   :: () {}

// The monitor the window is on, in physical pixels, and the height of its
// usable area (without panels). 0s if unknown.
monitor_size :: () -> w: s64, h: s64, work_h: s64 {
    if linux_window.backend == {
      case .X11;     w, h, work := x11_monitor_size(); return w, h, work;
      case .WAYLAND; w, h, work := wl_monitor_size();  return w, h, work;
    }
    return 0, 0, 0;
}

// --- Clipboard (Jai's Clipboard module isn't used on Linux: its X11 code
// links libX11 and libGL when the program starts) ---

// The clipboard's text (heap; the caller frees it), "" if none.
os_clipboard_get_text :: () -> string {
    if linux_window.backend == {
      case .X11;     return x11_clipboard_get();
      case .WAYLAND; return wl_clipboard_get();
    }
    return copy_string(headless_clipboard);
}

os_clipboard_set_text :: (text: string) {
    if linux_window.backend == {
      case .X11;     x11_clipboard_set(text);
      case .WAYLAND; wl_clipboard_set(text);
      case;          free(headless_clipboard); headless_clipboard = copy_string(text);
    }
}

// --- Message boxes, pickers and the shell (zenity or kdialog, xdg-open) ---

Message_Kind :: enum u8 { ERROR; INFO; QUESTION; }

// A message box of the system's (before or without the window): zenity or
// kdialog when one is installed, else the text on stderr (a question then
// answers no).
os_message_box :: (title: string, text: string, kind: Message_Kind) -> yes: bool {
    if program_available("zenity") {
        flag := ifx kind == .ERROR then "--error" else ifx kind == .QUESTION then "--question" else "--info";
        ok := run_tool(.["zenity", flag, "--no-markup", tprint("--title=%", title), tprint("--text=%", text), "--width=420"]);
        return ok;
    }
    if program_available("kdialog") {
        flag := ifx kind == .ERROR then "--error" else ifx kind == .QUESTION then "--yesno" else "--msgbox";
        ok := run_tool(.["kdialog", "--title", title, flag, text]);
        return ok;
    }
    print("%: %\n", title, text);
    return false;
}

// Returns the chosen path, "" if cancelled. Called on a worker thread
// (ui/tasks.jai): the dialog is another program's, so this just waits.
// The desktop's own dialog through the portal (linux/portal.jai) first,
// then zenity, then kdialog. TOKI_FILE_DIALOG=portal|zenity|kdialog: only that one.
pick_file :: (title: string, start_folder: string, pick_folder := false, cards := false, translations := false) -> string {
    start := start_folder;
    if !start.count || os_path_kind(start) != .DIRECTORY  start = known_folder(.DOWNLOADS);
    only := to_string(getenv("TOKI_FILE_DIALOG"));
    if !only.count || only == "portal" {
        parent := "";
        if linux_window.backend == .X11  parent = tprint("x11:%", formatInt(linux_window.x_window, base = 16));
        result, path := portal_pick_file(title, start, pick_folder, cards, translations, parent);
        if result == .CHOSEN     return path;
        if result == .CANCELLED  return "";
    }
    if (!only.count || only == "zenity") && program_available("zenity") {
        args: [..] string;
        args.allocator = temp;
        array_add(*args, "zenity", "--file-selection", tprint("--title=%", title), tprint("--filename=%/", start));
        if pick_folder  array_add(*args, "--directory");
        else if translations  array_add(*args, "--file-filter=Translation | *.tkp *.TKP");
        else if cards {
            array_add(*args, "--file-filter=Memory cards | *.mcd *.mcr *.gme *.MCD *.MCR *.GME");
            array_add(*args, "--file-filter=All files | *");
        } else {
            array_add(*args, "--file-filter=Disc images (.cue, .bin) | *.cue *.bin *.CUE *.BIN");
            array_add(*args, "--file-filter=All files | *");
        }
        ok, output := run_tool(args);
        if !ok  return "";
        return copy_string(trim_right(output, "\r\n"));
    }
    if (!only.count || only == "kdialog") && program_available("kdialog") {
        args: [..] string;
        args.allocator = temp;
        if pick_folder  array_add(*args, "kdialog", "--title", title, "--getexistingdirectory", start);
        else array_add(*args, "kdialog", "--title", title, "--getopenfilename", start,
                       ifx translations then "*.tkp *.TKP|Translations" else ifx cards then "*.mcd *.mcr *.gme|Memory cards" else "*.cue *.bin|Disc images");
        ok, output := run_tool(args);
        if !ok  return "";
        return copy_string(trim_right(output, "\r\n"));
    }
    log_error("No file dialog is available: install zenity (or kdialog), or drop the file onto the window.");
    return "";
}

// Shows the file in the file manager, selected when it can
// (org.freedesktop.FileManager1), else opens its folder. --print-reply
// makes dbus-send wait for the answer: without it, it exits 0 even when
// no file manager takes the call, and the xdg-open fallback never runs.
show_in_explorer :: (path: string) {
    if program_available("dbus-send") {
        uri := file_uri(path);
        shell_start(.["dbus-send", "--session", "--print-reply", "--reply-timeout=10000",
                      "--dest=org.freedesktop.FileManager1", "--type=method_call",
                      "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1.ShowItems",
                      tprint("array:string:%", uri), "string:"],
                    fallback = .["xdg-open", path_strip_filename(path)]);
        return;
    }
    open_folder(path_strip_filename(path));
}

open_url :: (url: string) { shell_start(.["xdg-open", url]); }

// Opens a folder in the file manager, creating it first if needed.
open_folder :: (path: string) {
    make_directory_if_it_does_not_exist(path, recursive = true);
    shell_start(.["xdg-open", path]);
}

Known_Folder :: enum { DOWNLOADS; DESKTOP; DOCUMENTS; APPDATA; }

// The XDG user folders (user-dirs.dirs), as the desktop names them.
known_folder :: (which: Known_Folder) -> string {
    home_c := getenv("HOME");
    if !home_c  return "";
    home := to_string(home_c);
    if which == .APPDATA {
        data := getenv("XDG_DATA_HOME");
        if data && data[0] == #char "/"  return tprint("%", to_string(data));
        return tprint("%/.local/share", home);
    }
    key := ifx which == .DOWNLOADS then "XDG_DOWNLOAD_DIR" else ifx which == .DESKTOP then "XDG_DESKTOP_DIR" else "XDG_DOCUMENTS_DIR";
    fallback := ifx which == .DOWNLOADS then "Downloads" else ifx which == .DESKTOP then "Desktop" else "Documents";
    config := getenv("XDG_CONFIG_HOME");
    dirs_file := ifx config && config[0] == #char "/" then tprint("%/user-dirs.dirs", to_string(config)) else tprint("%/.config/user-dirs.dirs", home);
    text, ok := read_entire_file(dirs_file, log_errors = false,, temp);
    if ok {
        for line: split(text, "\n",, temp) {
            l := trim(line);
            if !begins_with(l, key) || l.count <= key.count || l[key.count] != #char "="  continue;
            value := trim(slice(l, key.count + 1, l.count - key.count - 1), "\"");
            value = replace(value, "$HOME", home,, temp);
            if value.count && value[0] == #char "/"  return value;
        }
    }
    return tprint("%/%", home, fallback);
}

// --- Shared by both display servers' code ---

// What a press at (x, y) is on: the frame's edges (to resize; none while
// maximized), the caption (to move), or the app's own content.
Linux_Hit :: enum u8 { CLIENT; CAPTION; N; S; E; W; NE; NW; SE; SW; }

linux_hit :: (x: float, y: float) -> Linux_Hit {
    if !window_maximized {
        edge := 6 * ui_scale();
        left := x < edge; right := x >= window_w - edge;
        top := y < edge;  bottom := y >= window_h - edge;
        if top && left      return .NW;
        if top && right     return .NE;
        if bottom && left   return .SW;
        if bottom && right  return .SE;
        if left             return .W;
        if right            return .E;
        if top              return .N;
        if bottom           return .S;
    }
    if y < chrome_caption_height {
        for i: 0..chrome_button_count - 1  if contains(chrome_buttons[i], x, y)  return .CLIENT;
        return .CAPTION;
    }
    return .CLIENT;
}

// A button press over the window (button 1 left, 2 middle, 3 right).
// Returns the hit when the press belongs to the frame (the backend then
// starts the move or resize), CLIENT when the app gets it.
linux_button_down :: (button: u32, x: float, y: float, now: float64) -> Linux_Hit {
    input.mouse_x, input.mouse_y = x, y;
    input.mouse_inside = true;
    if button == 1 {
        hit := linux_hit(x, y);
        if hit == .CAPTION {
            // A double click on the caption maximizes, as on the other systems.
            double := now - last_caption_click < 0.4 && abs(x - last_caption_x) < 6 && abs(y - last_caption_y) < 6;
            last_caption_click = ifx double then -10.0 else now;
            last_caption_x, last_caption_y = x, y;
            if double { window_toggle_maximize(); return .CLIENT; }   // (handled: nothing more to do)
            return .CAPTION;
        }
        if hit != .CLIENT  return hit;
        input.mouse_down = true;
        input.mouse_pressed = true;
    } else if button == 3 {
        input.right_pressed = true;
    }
    return .CLIENT;
}

#scope_file
last_caption_click: float64 = -10;
last_caption_x, last_caption_y: float;
#scope_export

linux_button_up :: (button: u32, x: float, y: float) {
    input.mouse_x, input.mouse_y = x, y;
    if button == 1 {
        if !input.mouse_down  return;   // a move or resize of the frame ended
        input.mouse_down = false;
        input.mouse_released = true;
    } else if button == 3 {
        input.right_released = true;
    }
}

linux_mouse_move :: (x: float, y: float) {
    input.mouse_x, input.mouse_y = x, y;
    input.mouse_inside = true;
    hover_hit = linux_hit(x, y);
}

linux_mouse_leave :: () {
    if input.mouse_down  return;   // still dragging: the moves keep coming
    input.mouse_inside = false;
    input.mouse_x = -10000;
    input.mouse_y = -10000;
}

linux_focus :: (focused: bool) {
    input.focused = focused;
    if !focused  window_release_input();
}

// A key went down: `vk` its Windows virtual-key code, `text` what it types
// (UTF-8, with the keyboard layout and the input method applied).
// Modifier state is set first (input.shift, ctrl, alt).
linux_key_down :: (vk: u32, repeat: bool, text: string) {
    if vk == 0x12 /* Alt */ {
        if !repeat  input.alt_alone = true;
        return;
    }
    input.alt_alone = false;
    if vk == 0x10 || vk == 0x11 || vk == 0x5B || vk == 0x5C  return;   // Shift, Ctrl, Super alone
    if !repeat  input.vk_pressed = vk;
    // Shift+F10 and the Menu key: the context menu, as on Windows.
    if (vk == 0x79 && input.shift) || vk == 0x5D { push_key(.MENU); return; }
    // Alt+letter: a menu's mnemonic (no text).
    if input.alt && !input.ctrl {
        if vk >= 0x41 && vk <= 0x5A { input.alt_char = cast(u8) (vk + 32); return; }
        if vk == 0x73 { push_key(.F4); return; }
    }
    push_vk(vk);
    if input.ctrl || input.alt  return;
    linux_add_text(text);
}

linux_key_up :: (vk: u32) {
    if vk == 0x12 {
        if input.alt_alone  push_key(.ALT);   // pressed and released alone: the menu bar
        input.alt_alone = false;
    }
}

// Typed text (the UI reads it only while a text field has the keyboard),
// without control characters.
linux_add_text :: (text: string) {
    i := 0;
    while i < text.count {
        c := text[i];
        n := 1;
        if c >= 0xF0 n = 4; else if c >= 0xE0 n = 3; else if c >= 0xC0 n = 2;
        if c < 32 || c == 127 { i += 1; continue; }
        if input.text_count + n > input.text.count  break;
        for k: 0..n - 1  if i + k < text.count { input.text[input.text_count] = text[i + k]; input.text_count += 1; }
        i += n;
    }
}

// The window's size or scale changed.
linux_resized :: (w: s64, h: s64, dpi: u32) {
    if w != window_w || h != window_h || dpi != window_dpi  last_size_time = seconds_since_init();
    window_w, window_h = w, h;
    window_dpi = dpi;
    if w > 0 && h > 0  renderer_resize(w, h);   // the swapchain follows at the next frame
}

// A file dragged over the window (`path` "" when it isn't one), or dropped.
linux_drag :: (path: string, x: float, y: float) {
    input.drag_hover = path.count > 0;
    free(input.drag_name);
    input.drag_name = copy_string(path_name(path));
    input.drag_x, input.drag_y = x, y;
}

linux_drop :: (path: string) {
    input.drag_hover = false;
    if !path.count  return;
    input.dropped = copy_string(path);
    bring_to_front();
}

// The first local file of a text/uri-list (temporary storage), "" if none.
first_file_of_uri_list :: (list: string) -> string {
    for line: split(list, "\n",, temp) {
        l := trim(line);
        if !l.count || l[0] == #char "#"  continue;
        if !begins_with(l, "file://")  continue;
        rest := slice(l, 7, l.count - 7);
        slash := find_index_from_left(rest, #char "/");   // file://host/path: the host is ours
        if slash < 0  continue;
        return percent_decode(slice(rest, slash, rest.count - slash));
    }
    return "";
}

// The cursor the hover asks for: the frame's edges first, then the UI's.
linux_cursor :: () -> Cursor_Kind {
    if hover_hit == {
      case .N; #through; case .S;   return .SIZE_NS;
      case .E; #through; case .W;   return .SIZE_WE;
      case .NW; #through; case .SE; return .SIZE_NWSE;
      case .NE; #through; case .SW; return .SIZE_NESW;
    }
    return chrome_cursor;
}

// The CSS cursor names (the freedesktop cursor spec), with the old X11
// names as fallback.
cursor_names :: (kind: Cursor_Kind) -> string, string {
    if kind == {
      case .HAND;      return "pointer", "hand2";
      case .IBEAM;     return "text", "xterm";
      case .SIZE_WE;   return "ew-resize", "sb_h_double_arrow";
      case .SIZE_NS;   return "ns-resize", "sb_v_double_arrow";
      case .SIZE_NWSE; return "nwse-resize", "bottom_right_corner";
      case .SIZE_NESW; return "nesw-resize", "bottom_left_corner";
    }
    return "default", "left_ptr";
}

file_uri :: (path: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    append(*b, "file://");
    for i: 0..path.count - 1 {
        c := path[i];
        if (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "/" || c == #char "-" || c == #char "_" || c == #char "." || c == #char "~"
            append(*b, c);
        else {
            // (Jai's print has no "%%" escape: "%%%" was three insertions,
            // and a space came out as "2020".)
            HEX :: "0123456789ABCDEF";
            append(*b, #char "%");
            append(*b, HEX[c >> 4]);
            append(*b, HEX[c & 0xF]);
        }
    }
    return builder_to_string(*b,, temp);
}

percent_decode :: (s: string) -> string {
    out := NewArray(s.count, u8,, temp);
    n := 0;
    i := 0;
    while i < s.count {
        c := s[i];
        if c == #char "%" && i + 2 < s.count {
            hi, lo := hex_digit(s[i + 1]), hex_digit(s[i + 2]);
            if hi >= 0 && lo >= 0 { out[n] = cast(u8) (hi * 16 + lo); n += 1; i += 3; continue; }
        }
        out[n] = c;
        n += 1;
        i += 1;
    }
    return string.{n, out.data};
}

// Whether a program is on the PATH.
program_available :: (name: string) -> bool {
    path_c := getenv("PATH");
    if !path_c  return false;
    for dir: split(to_string(path_c), ":",, temp) {
        if !dir.count  continue;
        if access(temp_c_string(tprint("%/%", dir, name)), X_OK) == 0  return true;
    }
    return false;
}

// Runs a desktop helper (xdg-open, dbus-send) on a thread of its own, so
// the window never waits for it; `fallback` runs if it fails.
shell_start :: (args: [] string, fallback: [] string = .[]) {
    Job :: struct { args: [] string; fallback: [] string; thread: Thread; }
    job := New(Job);
    job.args = copy_args(args);
    job.fallback = copy_args(fallback);
    atomic_add(*shell_threads_running, 1);
    run :: (t: *Thread) -> s64 {
        job := cast(*Job) t.data;
        ok, output := run_tool(job.args);
        if !ok && job.fallback.count  ok, output = run_tool(job.fallback);
        if !ok  print("% failed: %\n", job.args[0], trim(output));
        atomic_add(*shell_threads_running, -1);
        return 0;
    }
    thread_init(*job.thread, run);
    job.thread.data = job;
    thread_start(*job.thread);
}

#scope_file

minimize_requested: bool;
hover_hit: Linux_Hit;
headless_clipboard: string;
shell_threads_running: s32;
cursor_shown: Cursor_Kind = 255;

X_OK :: 1;

copy_args :: (args: [] string) -> [] string {
    out := NewArray(args.count, string);
    for args  out[it_index] = copy_string(it);
    return out;
}

hex_digit :: (c: u8) -> s32 {
    if c >= #char "0" && c <= #char "9"  return c - #char "0";
    if c >= #char "a" && c <= #char "f"  return c - #char "a" + 10;
    if c >= #char "A" && c <= #char "F"  return c - #char "A" + 10;
    return -1;
}

update_cursor :: () {
    if !input.mouse_inside { cursor_shown = 255; return; }
    kind := linux_cursor();
    if kind == cursor_shown  return;
    cursor_shown = kind;
    if linux_window.backend == {
      case .X11;     x11_set_cursor(kind);
      case .WAYLAND; wl_set_cursor(kind);
    }
}

#scope_export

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

// The key's virtual-key code: letters by what the layout types (so Ctrl+Z
// is Z on an AZERTY keyboard too), everything else by position.
linux_vk :: (evdev: u32, keysym: u32) -> u32 {
    if keysym >= #char "a" && keysym <= #char "z"  return keysym - 32;
    if keysym >= #char "A" && keysym <= #char "Z"  return keysym;
    return evdev_to_vk(evdev);
}

// An event of the game's window (its Esc window: game_menu.jai), already
// in the system-neutral form game_window_linux.jai makes, for the UI's
// `input` as if it were this window's. The game's window has the system's
// frame: no caption or edges of the app's here.
input_handle_os_event :: (e: *Os_Event) -> bool {
    if e.kind != .FOCUS_OUT && e.kind != .LEAVE  input.shift, input.ctrl, input.alt = e.shift, e.ctrl, e.alt;
    if e.kind == {
      case .KEY_DOWN;   linux_key_down(e.vk, e.repeat, string.{e.text_count, e.text.data});
      case .KEY_UP;     linux_key_up(e.vk);
      case .TEXT;       linux_add_text(string.{e.text_count, e.text.data});
      case .MOUSE_MOVE;
        input.mouse_x, input.mouse_y = cast(float) e.x, cast(float) e.y;
        input.mouse_inside = true;
      case .MOUSE_DOWN;
        input.mouse_x, input.mouse_y = cast(float) e.x, cast(float) e.y;
        input.mouse_inside = true;
        if e.button == 1 { input.mouse_down = true; input.mouse_pressed = true; }
        else if e.button == 3  input.right_pressed = true;
      case .MOUSE_UP;   linux_button_up(e.button, cast(float) e.x, cast(float) e.y);
      case .WHEEL;      input.wheel += e.wheel;
      case .FOCUS_OUT;  window_release_input();
      case .LEAVE;      linux_mouse_leave();
      case;             return false;
    }
    return true;
}
