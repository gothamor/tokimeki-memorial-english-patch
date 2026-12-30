// Tests for the game's settings (native/src/settings.jai), which the
// launcher's Control Panel ▸ Game and the game share in settings.ini: the
// lines and their round trip, refused keys, the game writing back its own
// lines while keeping everyone else's, and the keys' and pads' remapping.
//
//   jai app/tests/settings_test.jai && app/tests/settings_test.exe

#import "Basic";
#import "String";
#import "Math";
#import "File";

#load "../../native/src/render/crt_looks.jai";
#load "../../native/src/settings.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

has_line :: (lines: [] string, line: string) -> bool {
    for lines  if it == line  return true;
    return false;
}

count_lines :: (text: string, line: string) -> s64 {
    n := 0;
    for split(text, "\n",, temp)  if trim(it) == line  n += 1;
    return n;
}

same :: (a: *Game_Settings, b: *Game_Settings) -> bool {
    if a.fullscreen != b.fullscreen || a.window_scale != b.window_scale || a.mouse != b.mouse  return false;
    if a.window_w != b.window_w || a.window_h != b.window_h  return false;
    for 0..PAD_BUTTON_COUNT - 1  if a.keys[it][0] != b.keys[it][0] || a.keys[it][1] != b.keys[it][1] || a.pad[it] != b.pad[it]  return false;
    return !game_settings_options_differ(a, b);
}

main :: () {
    // The defaults: the harness's keys, the pads by position, the mouse on;
    // only the settings that aren't defaults get key and pad lines.
    {
        d: Game_Settings;
        expect(d.keys[4][0] == 0x43 && d.keys[5][0] == 0x58 && d.keys[8][0] == 0x0D, "C circle, X cross, Enter start");
        expect(d.mouse && !d.fullscreen && d.window_scale == 0, "defaults");
        lines := game_settings_lines(*d);
        expect(has_line(lines, "crt=off") && has_line(lines, "game.mouse=1") && has_line(lines, "game.window=0"), "default lines");
        for lines  expect(!begins_with(it, "game.key.") && !begins_with(it, "game.pad.") && !begins_with(it, "game.window_size"), tprint("no default key/pad/size line: %", it));
    }

    // A round trip through the lines.
    {
        a: Game_Settings;
        a.fullscreen = true;
        a.window_scale = 4;
        a.window_w, a.window_h = 1340, 1005;
        a.mouse = false;
        a.keys[4] = .[0x5A, 0x20];   // Z and Space for circle
        a.keys[9] = .[0, 0];         // no Select
        a.pad[4], a.pad[5] = 5, 4;   // confirm with the bottom button
        a.hotkeys[Hotkey.FAST_FORWARD] = 0x20 + 1;   // Page Up
        a.hotkeys[Hotkey.LOAD_STATE] = 0;
        a.pad_ff = 1;
        a.ff_speed = 0; a.ff_toggle = true; a.ff_sound = false;
        a.state_slot = 7;
        a.pacing = .VRR; a.beam = true; a.beam_gain = 55;
        lines := game_settings_lines(*a);
        expect(has_line(lines, "game.hotkey.fast_forward=33") && has_line(lines, "game.hotkey.load_state=0"), "changed hotkeys");
        expect(!has_line(lines, "game.hotkey.save_state=113"), "a default hotkey has no line");
        expect(has_line(lines, "game.pacing=vrr") && has_line(lines, "game.pad_ff=l3") && has_line(lines, "game.ff_speed=0"), "the options");
        expect(has_line(lines, "game.key.circle=90,32"), "circle's keys");
        expect(has_line(lines, "game.key.select=0,0"), "a cleared button");
        expect(has_line(lines, "game.pad.circle=cross") && has_line(lines, "game.pad.cross=circle"), "the swap");
        expect(has_line(lines, "game.window_size=1340x1005"), "the last size");
        b: Game_Settings;
        for lines  expect(game_settings_parse_line(*b, it), tprint("ours: %", it));
        expect(same(*a, *b), "round trip");
    }

    // What isn't taken: the game's own keys, nonsense, others' lines.
    {
        s: Game_Settings;
        game_settings_parse_line(*s, "game.key.cross=27,121");      // Esc, F10
        expect(s.keys[5][0] == 0 && s.keys[5][1] == 0, "reserved keys refused");
        game_settings_parse_line(*s, "game.key.nothing=65,0");
        game_settings_parse_line(*s, "game.pad.circle=banana");
        expect(s.pad[4] == 4, "an unknown button changes nothing");
        game_settings_parse_line(*s, "game.window=99");
        expect(s.window_scale == WINDOW_SCALE_MAX, "window clamped");
        game_settings_parse_line(*s, "game.window_size=5x5");
        expect(s.window_w == 0, "a silly size ignored");
        expect(!game_settings_parse_line(*s, "last_folder=C:\\x"), "the launcher's line isn't ours");
        expect(game_settings_parse_line(*s, "crt.pvm.spot=0.5") && crt_looks[cast(s64) Crt_Preset.PVM].spot == 0.5, "a TV's adjustment");
        crt_looks = CRT_LOOKS;
        for string.["crt=tv", "crt.pvm.spot=0.5", "crt_white=tv", "crt_curvature=1", "game.mouse=1"]  expect(game_settings_owns_line(it), tprint("owned: %", it));
        for string.["last_folder=C:\\x", "native_disc=x", "crtx=1", "something_else=1", "nonsense"]  expect(!game_settings_owns_line(it), tprint("not owned: %", it));
        expect(game_settings_parse_line(*s, "crt_white=6500") && crt_white == .K6500, "white");
        expect(game_settings_parse_line(*s, "crt_curvature=0") && !crt_curvature, "curvature");
        crt_white = .TV; crt_curvature = true;
    }

    // The game writes its lines back and keeps the others, once each.
    {
        path := "settings_test.ini";
        write_entire_file(path, "last_folder=D:\\games\nnative_disc=D:\\games\\toki.cue\ntranslation=My Edit.tkp\ntranslation_sha256=abcd\ntranslation_migrated=1\ncrt=tv\ncrt.pvm.spot=0.5\ngame.window=2\ngame.key.circle=90,0\nsomething_else=1\n");
        game_settings = .{};
        crt_looks = CRT_LOOKS;
        ok := game_settings_load(path, *game_settings);
        expect(ok && crt_preset == .TV && game_settings.window_scale == 2 && game_settings.keys[4][0] == 0x5A, "loaded");
        expect(crt_looks[cast(s64) Crt_Preset.PVM].spot == 0.5, "the TV's adjustment loaded");
        game_settings_path = path;
        game_settings.fullscreen = true;
        crt_preset = .PVM;
        game_settings_save();
        text := read_entire_file(path);
        for string.["last_folder=D:\\games", "native_disc=D:\\games\\toki.cue", "translation=My Edit.tkp", "translation_sha256=abcd", "translation_migrated=1",
                    "crt.pvm.spot=0.5", "something_else=1",
                    "crt=pvm", "game.fullscreen=1", "game.window=2", "game.key.circle=90,0"]
            expect(count_lines(text, it) == 1, tprint("once: %", it));
        expect(count_lines(text, "crt=tv") == 0, "the old TV replaced");
        game_settings_save();
        expect(read_entire_file(path) == text, "saving again changes nothing");

        // A TV adjusted in the game is written; put back as it was, its line goes.
        crt_looks[cast(s64) Crt_Preset.TRINITRON].spot = 0.25;
        game_settings_save();
        text = read_entire_file(path);
        expect(count_lines(text, "crt.trinitron.spot=0.25") == 1 && count_lines(text, "crt.pvm.spot=0.5") == 1, "adjustments written");
        crt_looks[cast(s64) Crt_Preset.PVM] = CRT_LOOKS[cast(s64) Crt_Preset.PVM];
        game_settings_save();
        text = read_entire_file(path);
        expect(count_lines(text, "crt.pvm.spot=0.5") == 0 && count_lines(text, "something_else=1") == 1, "a TV put back loses its lines");

        // Loading starts from the defaults: what the file doesn't say is the default.
        crt_looks[cast(s64) Crt_Preset.PVM].spot = 0.9;
        game_settings.keys[0] = .[0x41, 0];
        write_entire_file(path, "crt=pvm\nsomething_else=1\n");
        game_settings_load(path, *game_settings);
        expect(crt_looks[cast(s64) Crt_Preset.PVM].spot == CRT_LOOKS[cast(s64) Crt_Preset.PVM].spot, "an adjustment not in the file is the default");
        expect(game_settings.keys[0][0] == DEFAULT_KEYS[0][0] && !game_settings.fullscreen, "settings not in the file are the defaults");
        file_delete(path);
        game_settings_path = "";
        crt_preset = .OFF;
        crt_looks = CRT_LOOKS;
    }

    // Hotkeys and buttons never share a key: a button's key line (written
    // before hotkeys existed) keeps it from the default hotkey; a hotkey's
    // own line takes it from the button. Nonsense options are refused.
    {
        s: Game_Settings;
        game_settings_parse_line(*s, "game.key.cross=88,9");   // Tab for Cross too
        game_settings_resolve(*s);
        expect(s.hotkeys[Hotkey.FAST_FORWARD] == 0 && s.keys[5][1] == 9, "the button keeps an old key");
        t: Game_Settings;
        game_settings_parse_line(*t, "game.key.circle=67,113");     // F2 for Circle...
        game_settings_parse_line(*t, "game.hotkey.save_state=113"); // ...then the hotkey's own line
        game_settings_resolve(*t);
        expect(t.keys[4][1] == 0 && t.hotkeys[Hotkey.SAVE_STATE] == 113, "the hotkey's line takes it");
        u: Game_Settings;
        game_settings_parse_line(*u, "game.ff_speed=5");
        game_settings_parse_line(*u, "game.pacing=warp");
        game_settings_parse_line(*u, "game.hotkey.load_state=27");   // Esc is the game's
        game_settings_parse_line(*u, "game.state_slot=99");
        game_settings_parse_line(*u, "game.beam_gain=5");
        expect(u.ff_speed == 3 && u.pacing == .AUTO && u.hotkeys[Hotkey.LOAD_STATE] == 0 && u.state_slot == STATE_SLOTS && u.beam_gain == 40, "refused or clamped");
    }

    // Keys and pads through the remapping.
    {
        game_settings = .{};
        game_settings.keys[4] = .[0x5A, 0x43];   // Z and C: circle
        game_settings.keys[5] = .[0x58, 0];
        expect(key_buttons(0x5A) == PAD_CIRCLE && key_buttons(0x43) == PAD_CIRCLE, "two keys, one button");
        expect(key_buttons(0x58) == PAD_CROSS && key_buttons(0x41) == 0 && key_buttons(0) == 0, "others");
        game_settings.pad[4], game_settings.pad[5] = 5, 4;
        expect(pad_remap(PAD_CIRCLE) == PAD_CROSS && pad_remap(PAD_CROSS) == PAD_CIRCLE, "swap");
        expect(pad_remap(PAD_CIRCLE | PAD_UP | PAD_L3) == PAD_CROSS | PAD_UP | PAD_L3, "the rest as it was");
        game_settings.pad[6] = 4;   // square sends circle as well
        expect(pad_remap(PAD_SQUARE) == PAD_CIRCLE, "two buttons, one target");
        game_settings = .{};
    }

    // Key names.
    expect(key_name(0x43) == "C" && key_name(0x0D) == "Enter" && key_name(0x26) == "↑" && key_name(0x62) == "Num 2" && key_name(0x7B) == "F12", "names");

    if failures { print("% failure(s)\n", failures); exit(1); }
    print("settings_test: all passed\n");
}
