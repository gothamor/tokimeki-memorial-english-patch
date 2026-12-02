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
//   game.hotkey.NAME=VK     the PC's own keys (fast-forward, save states), 0 = none
//   game.pad_ff=none|l3|r3  the gamepad's stick click that fast-forwards
//   game.ff_speed=0|2..8    fast-forward's speed (0: as fast as it goes)
//   game.ff_toggle=0|1      the key starts and stops it (else: while held)
//   game.ff_sound=0|1       the sound while fast-forwarding (sped up), or none
//   game.state_slot=1..10   the save state slot the keys use
//   game.pacing=auto|display|vrr|timer   frame pacing (display.jai)
//   game.beam=0|1           the CRT beam simulator (120 Hz and faster displays)
//   game.hdr=0|1, game.hdr_white=NITS    HDR output, and how bright white is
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

// The PC's own actions, on keys the player can change (Controls ▸ Hotkeys).
// A key is either a button's or a hotkey's, never both.
Hotkey :: enum u8 { FAST_FORWARD; SAVE_STATE; LOAD_STATE; PREV_SLOT; NEXT_SLOT; }
HOTKEY_COUNT :: 5;
HOTKEY_KEYS   :: string.["fast_forward", "save_state", "load_state", "prev_slot", "next_slot"];
HOTKEY_TITLES :: string.["Fast-forward", "Save state", "Load state", "Previous slot", "Next slot"];
DEFAULT_HOTKEYS :: u32.[0x09 /* Tab */, 0x71 /* F2 */, 0x72 /* F3 */, 0x75 /* F6 */, 0x76 /* F7 */];

// A gamepad's stick clicks (L3, R3) aren't on the PlayStation's digital
// pad, so the game never reads them: one may fast-forward.
PAD_FF_NAMES  :: string.["none", "l3", "r3"];
PAD_FF_BITS   :: u16.[0, PAD_L3, PAD_R3];

FF_SPEEDS :: s32.[2, 3, 4, 6, 8, 0];   // 0: as fast as it goes
STATE_SLOTS :: 10;

// Frame pacing (render/display.jai "Frame pacing").
Pacing :: enum u8 { AUTO; DISPLAY; VRR; TIMER; }
PACING_NAMES :: string.["auto", "display", "vrr", "timer"];

HDR_WHITE_MIN :: 80;
HDR_WHITE_MAX :: 480;

WINDOW_SCALE_MAX :: 5;

Game_Settings :: struct {
    fullscreen:   bool;
    window_scale: s32;                            // 0: as last time (window_w/h); else that many times 240 lines
    window_w, window_h: s32;                      // the client area last time, 0 = never set
    keys:  [PAD_BUTTON_COUNT][2] u32 = DEFAULT_KEYS;   // virtual-key codes per button, 0 = none
    pad:   [PAD_BUTTON_COUNT] u8 = DEFAULT_PAD;   // per gamepad button (by position): the button it sends
    mouse: bool = true;
    hotkeys: [HOTKEY_COUNT] u32 = DEFAULT_HOTKEYS;
    pad_ff: u8 = 2;          // PAD_FF_NAMES: R3
    ff_speed: s32 = 3;       // FF_SPEEDS
    ff_toggle: bool;
    ff_sound: bool = true;
    state_slot: s32 = 1;
    pacing: Pacing;
    beam: bool;
    hdr: bool;
    hdr_white: s32 = 200;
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

hotkey_index :: (name: string) -> s64 {
    for HOTKEY_KEYS  if it == name  return it_index;
    return -1;
}

// The hotkey on `vk`, or -1.
hotkey_of :: (vk: u32) -> s64 {
    if !vk  return -1;
    for game_settings.hotkeys  if it == vk  return it_index;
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
    if key == "ff_toggle"  { s.ff_toggle = value == "1"; return true; }
    if key == "ff_sound"   { s.ff_sound = value != "0"; return true; }
    if key == "beam"       { s.beam = value == "1"; return true; }
    if key == "hdr"        { s.hdr = value == "1"; return true; }
    if key == "hdr_white"  { s.hdr_white = cast(s32) clamp(string_to_int(value), HDR_WHITE_MIN, HDR_WHITE_MAX); return true; }
    if key == "state_slot" { s.state_slot = cast(s32) clamp(string_to_int(value), 1, STATE_SLOTS); return true; }
    if key == "ff_speed" {
        v := cast(s32) string_to_int(value);
        if array_find(FF_SPEEDS, v)  s.ff_speed = v;
        return true;
    }
    if key == "pad_ff" {
        for PAD_FF_NAMES  if it == value  s.pad_ff = cast(u8) it_index;
        return true;
    }
    if key == "pacing" {
        for PACING_NAMES  if it == value  s.pacing = cast(Pacing) it_index;
        return true;
    }
    if begins_with(key, "hotkey.") {
        h := hotkey_index(slice(key, 7, key.count - 7));
        if h < 0  return true;
        vk := cast(u32) clamp(string_to_int(value), 0, 255);
        if array_find(RESERVED_KEYS, vk)  vk = 0;
        s.hotkeys[h] = vk;
        // A key is a hotkey's or a button's: the hotkey keeps it.
        if vk  for *k: s.keys  for *slot: k.*  if slot.* == vk  slot.* = 0;
        return true;
    }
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
    for h: 0..HOTKEY_COUNT - 1  if s.hotkeys[h] != DEFAULT_HOTKEYS[h]
        array_add(*lines, tprint("game.hotkey.%=%", HOTKEY_KEYS[h], s.hotkeys[h]));
    array_add(*lines, tprint("game.pad_ff=%", PAD_FF_NAMES[s.pad_ff]));
    array_add(*lines, tprint("game.ff_speed=%", s.ff_speed));
    array_add(*lines, tprint("game.ff_toggle=%", cast(s32) s.ff_toggle));
    array_add(*lines, tprint("game.ff_sound=%", cast(s32) s.ff_sound));
    array_add(*lines, tprint("game.state_slot=%", s.state_slot));
    array_add(*lines, tprint("game.pacing=%", PACING_NAMES[s.pacing]));
    array_add(*lines, tprint("game.beam=%", cast(s32) s.beam));
    array_add(*lines, tprint("game.hdr=%", cast(s32) s.hdr));
    array_add(*lines, tprint("game.hdr_white=%", s.hdr_white));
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
    game_settings_resolve(s);
    return true;
}

// The Play and Display tabs' settings (the hotkeys too): whether they
// differ, and copying them (the window's and the controls' are separate).
game_settings_options_differ :: (a: *Game_Settings, b: *Game_Settings) -> bool {
    if memcmp(a.hotkeys.data, b.hotkeys.data, size_of(type_of(a.hotkeys))) != 0  return true;
    return a.pad_ff != b.pad_ff || a.ff_speed != b.ff_speed || a.ff_toggle != b.ff_toggle || a.ff_sound != b.ff_sound ||
           a.state_slot != b.state_slot || a.pacing != b.pacing || a.beam != b.beam || a.hdr != b.hdr || a.hdr_white != b.hdr_white;
}

game_settings_copy_options :: (to: *Game_Settings, from: *Game_Settings) {
    to.hotkeys = from.hotkeys;
    to.pad_ff = from.pad_ff;
    to.ff_speed = from.ff_speed;
    to.ff_toggle = from.ff_toggle;
    to.ff_sound = from.ff_sound;
    to.state_slot = from.state_slot;
    to.pacing = from.pacing;
    to.beam = from.beam;
    to.hdr = from.hdr;
    to.hdr_white = from.hdr_white;
}

// After reading every line: a key a button has (from before hotkeys
// existed, or set after the hotkey) isn't also a hotkey's.
game_settings_resolve :: (s: *Game_Settings) {
    for *h: s.hotkeys  if h.*  for k: s.keys  if k[0] == h.* || k[1] == h.*  h.* = 0;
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
