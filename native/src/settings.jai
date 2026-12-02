// The player's settings for the game (docs/native-port.md "Saved
// settings"), shared by the launcher's Control Panel ▸ Game and the game
// itself. They live in the launcher's settings.ini
// (%APPDATA%\TokimekiPatcher\settings.ini), one `key=value` a line, beside
// the launcher's own lines:
//
//   crt=NAME                the TV (CRT_PRESET_NAMES)
//   crt.TV.KEY=VALUE        a TV's adjustments (crt_looks.jai)
//   crt_white=tv|9300|7500|6500, crt_curvature=0|1   (F5, Shift+F4)
//   game.fullscreen=0|1     the game starts in fullscreen (F11 / Alt+Enter keep it)
//   game.window=0..5        the window: 0 the size it had last, N: N times 240 lines
//   game.window_size=WxH    that last size (the client area, physical pixels)
//   game.key.BUTTON=VK,VK   the keys for a PlayStation button (Windows virtual-key codes, 0 = none)
//   game.pad.BUTTON=BUTTON  what a gamepad's button (by its place on a PlayStation pad) sends
//   game.mouse=0|1          the mouse as a PlayStation Mouse
//
// The launcher passes the file to the game (--settings PATH). The game
// reads it before its window opens and writes back what the player changes
// while playing (any of the above: Esc opens the same settings over the
// game, app/src/ui/desk/game_menu.jai; the function keys; the window's
// size), keeping every other line as it is; the launcher reads them all
// back when the game ends. tkn play reads no settings unless given --settings,
// so the test harness's keys and windows are always the defaults.

// Digital pad buttons, as the pad reports them (active low in the buffer,
// display.jai's update_pads).
PAD_SELECT :: 0x0001; PAD_L3 :: 0x0002; PAD_R3 :: 0x0004; PAD_START :: 0x0008;
PAD_UP :: 0x0010; PAD_RIGHT :: 0x0020; PAD_DOWN :: 0x0040; PAD_LEFT :: 0x0080;
PAD_L2 :: 0x0100; PAD_R2 :: 0x0200; PAD_L1 :: 0x0400; PAD_R1 :: 0x0800;
PAD_TRIANGLE :: 0x1000; PAD_CIRCLE :: 0x2000; PAD_CROSS :: 0x4000; PAD_SQUARE :: 0x8000;

PAD_BUTTON_COUNT :: 14;
// The buttons that can be remapped, in the Control Panel's order.
PAD_BUTTONS :: u16.[PAD_UP, PAD_DOWN, PAD_LEFT, PAD_RIGHT, PAD_CIRCLE, PAD_CROSS, PAD_SQUARE, PAD_TRIANGLE,
                    PAD_START, PAD_SELECT, PAD_L1, PAD_R1, PAD_L2, PAD_R2];
PAD_BUTTON_KEYS :: string.["up", "down", "left", "right", "circle", "cross", "square", "triangle",
                           "start", "select", "l1", "r1", "l2", "r2"];
PAD_BUTTON_TITLES :: string.["Up", "Down", "Left", "Right", "Circle (confirm)", "Cross (back)", "Square", "Triangle",
                             "Start", "Select", "L1", "R1", "L2", "R2"];

// Keys the game keeps for itself: Esc (the settings page), F4/F5 (the TV),
// F10 (a screenshot), F11 (fullscreen), Alt, Shift (Shift+F4).
RESERVED_KEYS :: u32.[0x1B, 0x73, 0x74, 0x79, 0x7A, 0x12, 0x10, 0xA0, 0xA1, 0xA4, 0xA5, 0x5B, 0x5C];

WINDOW_SCALE_MAX :: 5;

Game_Settings :: struct {
    fullscreen:   bool;
    window_scale: s32;                            // 0: as last time (window_w/h); else that many times 240 lines
    window_w, window_h: s32;                      // the client area last time, 0 = never set
    keys:  [PAD_BUTTON_COUNT][2] u32 = DEFAULT_KEYS;   // virtual-key codes per button, 0 = none
    pad:   [PAD_BUTTON_COUNT] u8 = DEFAULT_PAD;   // per gamepad button (by position): the button it sends
    mouse: bool = true;
}

// The keys (Japanese convention, as the test harness: C = Circle confirms,
// X = Cross goes back): arrows, C X S D, Enter Start, Backspace Select,
// Q W E R the shoulders.
DEFAULT_KEYS :: #run default_keys();
DEFAULT_PAD :: #run default_pad();

default_keys :: () -> [PAD_BUTTON_COUNT][2] u32 {
    k: [PAD_BUTTON_COUNT][2] u32;
    VKS :: u32.[0x26, 0x28, 0x25, 0x27, 0x43, 0x58, 0x53, 0x44, 0x0D, 0x08, 0x51, 0x57, 0x45, 0x52];
    for VKS  k[it_index][0] = it;
    return k;
}

default_pad :: () -> [PAD_BUTTON_COUNT] u8 {
    p: [PAD_BUTTON_COUNT] u8;
    for 0..PAD_BUTTON_COUNT - 1  p[it] = cast(u8) it;
    return p;
}

game_settings: Game_Settings;
game_settings_path: string;   // the game: where to write changes back ("" = nowhere)

pad_button_index :: (name: string) -> s64 {
    for PAD_BUTTON_KEYS  if it == name  return it_index;
    return -1;
}

// Whether a line of settings.ini is one of these settings (the TV, its
// adjustments, its white and curve, the game.* lines), without applying it.
game_settings_owns_line :: (line: string) -> bool {
    l := trim(line);
    eq := find_index_from_left(l, #char "=");
    if eq <= 0  return false;
    key := slice(l, 0, eq);
    return key == "crt" || key == "crt_white" || key == "crt_curvature" || begins_with(key, "crt.") || begins_with(key, "game.");
}

// One line of settings.ini, applied to `s` and the TV globals (crt_preset,
// crt_looks, crt_white, crt_curvature). True when it was one of these.
game_settings_parse_line :: (s: *Game_Settings, line: string) -> bool {
    l := trim(line);
    eq := find_index_from_left(l, #char "=");
    if eq <= 0  return false;
    key := slice(l, 0, eq);
    value := trim(slice(l, eq + 1, l.count - eq - 1));
    if begins_with(key, "crt.") { crt_apply_tweak(crt_looks, slice(l, 4, l.count - 4)); return true; }
    if key == "crt" {
        p, found := crt_preset_from_name(value);
        if found  crt_preset = p;
        return true;
    }
    if key == "crt_white" {
        w, found := crt_white_from_name(value);
        if found  crt_white = w;
        return true;
    }
    if key == "crt_curvature" { crt_curvature = value != "0"; return true; }
    if !begins_with(key, "game.")  return false;
    key = slice(key, 5, key.count - 5);
    if key == "fullscreen" { s.fullscreen = value == "1"; return true; }
    if key == "mouse"      { s.mouse = value != "0"; return true; }
    if key == "window"     { s.window_scale = cast(s32) clamp(string_to_int(value), 0, WINDOW_SCALE_MAX); return true; }
    if key == "window_size" {
        parts := split(value, "x",, temp);
        if parts.count == 2 {
            w := string_to_int(parts[0]); h := string_to_int(parts[1]);
            if w >= 160 && h >= 120 && w <= 16384 && h <= 16384 { s.window_w = cast(s32) w; s.window_h = cast(s32) h; }
        }
        return true;
    }
    if begins_with(key, "key.") {
        b := pad_button_index(slice(key, 4, key.count - 4));
        if b < 0  return true;
        parts := split(value, ",",, temp);
        for k: 0..1 {
            vk: u32 = 0;
            if k < parts.count  vk = cast(u32) clamp(string_to_int(trim(parts[k])), 0, 255);
            if array_find(RESERVED_KEYS, vk)  vk = 0;
            s.keys[b][k] = vk;
        }
        return true;
    }
    if begins_with(key, "pad.") {
        b := pad_button_index(slice(key, 4, key.count - 4));
        to := pad_button_index(value);
        if b >= 0 && to >= 0  s.pad[b] = cast(u8) to;
        return true;
    }
    return true;
}

// Every setting this file covers, as lines (temporary storage). The game's
// own lines (crt, crt_white, crt_curvature) first.
game_settings_lines :: (s: *Game_Settings) -> [] string {
    lines: [..] string;
    lines.allocator = temp;
    array_add(*lines, tprint("crt=%", CRT_PRESET_NAMES[cast(s64) crt_preset]));
    tweaks := crt_tweaks_text(crt_looks, "crt.", "\n");   // each TV's adjustments: crt.TV.KEY=VALUE
    if tweaks.count  for split(tweaks, "\n",, temp)  array_add(*lines, it);
    array_add(*lines, tprint("crt_white=%", CRT_WHITE_NAMES[cast(s64) crt_white]));
    array_add(*lines, tprint("crt_curvature=%", cast(s32) crt_curvature));
    array_add(*lines, tprint("game.fullscreen=%", cast(s32) s.fullscreen));
    array_add(*lines, tprint("game.window=%", s.window_scale));
    if s.window_w && s.window_h  array_add(*lines, tprint("game.window_size=%x%", s.window_w, s.window_h));
    array_add(*lines, tprint("game.mouse=%", cast(s32) s.mouse));
    for b: 0..PAD_BUTTON_COUNT - 1 {
        k := s.keys[b];
        if k[0] != DEFAULT_KEYS[b][0] || k[1] != DEFAULT_KEYS[b][1]
            array_add(*lines, tprint("game.key.%=%,%", PAD_BUTTON_KEYS[b], k[0], k[1]));
    }
    for b: 0..PAD_BUTTON_COUNT - 1  if s.pad[b] != DEFAULT_PAD[b]
        array_add(*lines, tprint("game.pad.%=%", PAD_BUTTON_KEYS[b], PAD_BUTTON_KEYS[s.pad[b]]));
    return lines;
}

// Reads a settings file's lines into `s` and the TV globals (crt_preset,
// crt_looks' adjustments, crt_white, crt_curvature). False if there's no file.
// Everything starts from its default, so a line the other side removed (a
// key or a TV put back as it was) is back to its default here too.
game_settings_load :: (path: string, s: *Game_Settings) -> bool {
    text, ok := read_entire_file(path, log_errors = false);
    if !ok  return false;
    defer free(text);
    s.* = .{};
    crt_looks = CRT_LOOKS;
    crt_settings_serial += 1;
    for line: split(text, "\n",, temp)  game_settings_parse_line(s, line);
    return true;
}

// The game: writes `game_settings` and the TV back into the file, replacing
// these settings' lines and keeping the others (the launcher's own).
// Main (window) thread; the file is small.
game_settings_save :: () {
    if !game_settings_path.count  return;
    text, ok := read_entire_file(game_settings_path, log_errors = false);
    defer free(text);
    out: String_Builder;
    out.allocator = temp;
    if ok  for line: split(text, "\n",, temp) {
        l := trim(line);
        if !l.count  continue;
        if !game_settings_owns_line(l)  print_to_builder(*out, "%\n", l);
    }
    for game_settings_lines(*game_settings)  print_to_builder(*out, "%\n", it);
    if !write_entire_file(game_settings_path, builder_to_string(*out,, temp))  print("Couldn't save the settings to %\n", game_settings_path);
}

// What the keys press now (the window procedure): the buttons bound to `vk`.
key_buttons :: (vk: u32) -> u16 {
    if !vk  return 0;
    b: u16;
    for k, i: game_settings.keys  if k[0] == vk || k[1] == vk  b |= PAD_BUTTONS[i];
    return b;
}

// A gamepad's buttons (by position) through the player's remapping.
pad_remap :: (buttons: u16) -> u16 {
    if !buttons  return 0;
    out := buttons & (PAD_L3 | PAD_R3);
    for i: 0..PAD_BUTTON_COUNT - 1  if buttons & PAD_BUTTONS[i]  out |= PAD_BUTTONS[game_settings.pad[i]];
    return out;
}

// A key's name for the Control Panel ("C", "Enter", "Num 5").
key_name :: (vk: u32) -> string {
    if !vk  return "";
    if (vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A) {
        s := alloc_string(1,, temp);
        s[0] = cast(u8) vk;
        return s;
    }
    if vk >= 0x60 && vk <= 0x69  return tprint("Num %", vk - 0x60);
    if vk >= 0x70 && vk <= 0x87  return tprint("F%", vk - 0x6F);
    if vk == {
      case 0x08; return "Backspace";
      case 0x09; return "Tab";
      case 0x0D; return "Enter";
      case 0x11; return "Ctrl";
      case 0xA2; return "Left Ctrl";
      case 0xA3; return "Right Ctrl";
      case 0x13; return "Pause";
      case 0x14; return "Caps Lock";
      case 0x20; return "Space";
      case 0x21; return "Page Up";
      case 0x22; return "Page Down";
      case 0x23; return "End";
      case 0x24; return "Home";
      case 0x25; return "←";
      case 0x26; return "↑";
      case 0x27; return "→";
      case 0x28; return "↓";
      case 0x2D; return "Insert";
      case 0x2E; return "Delete";
      case 0x6A; return "Num *";
      case 0x6B; return "Num +";
      case 0x6D; return "Num -";
      case 0x6E; return "Num .";
      case 0x6F; return "Num /";
      case 0xBA; return ";";
      case 0xBB; return "=";
      case 0xBC; return ",";
      case 0xBD; return "-";
      case 0xBE; return ".";
      case 0xBF; return "/";
      case 0xC0; return "`";
      case 0xDB; return "[";
      case 0xDC; return "\\";
      case 0xDD; return "]";
      case 0xDE; return "'";
    }
    return tprint("Key %", vk);
}

iabs :: (v: s32) -> s32 { return ifx v < 0 then -v else v; }
