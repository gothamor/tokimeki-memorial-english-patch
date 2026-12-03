// Linux: what isn't ported yet of the game's window, presenter, CRT display,
// overlay, sound and controllers, so tkn (building and headless runs) and
// the tests compile meanwhile. `tkn play` says so. Each later step of the
// port (docs/native-port.md "Playing on Linux") replaces a part of this
// file with the real one, and the file goes when nothing is left.

MOUSE_LEFT  :: 0x08;
MOUSE_RIGHT :: 0x04;

Game_Window :: struct {
    hwnd:        *void;
    width, height: s32;
    resized:     bool;
    fullscreen:  bool;
    mouse_x, mouse_y: s32;
    mouse_buttons: u8;
    mouse_mode:  bool;
    mouse_travel: s32;
}

game_window: Game_Window;

game_allow_foreground :: () {}
mouse_mode_off :: () { game_window.mouse_mode = false; game_window.mouse_travel = 0; }
mouse_mode_on :: () {}

game_window_create :: (title: string) -> bool {
    print("Playing isn't ported to Linux yet: tkn builds the game and runs it headless (tkn run).\n");
    return false;
}
game_window_pump :: () -> bool { return false; }
toggle_fullscreen :: (save := true) {}
game_window_set_scale :: (scale: s32) {}

present_init :: (window: *void) -> bool { return false; }
present_frame :: (fph: float = 0, raster: float = 0) {}
save_beam_pictures :: (dir: string, fph: float) -> s64 { return 0; }
save_window_picture :: (path: string) -> bool { return false; }
present_next_crt :: () {}
present_toggle_curvature :: () {}
present_next_white :: () {}

Display_Output :: struct { refs: s32; }
display_output_keep :: (o: *Display_Output) {}
display_output_release :: (o: *Display_Output) {}
display_output_wait_blank :: (o: *Display_Output) -> bool { return false; }
display_output_for_window :: () -> *Display_Output { return null; }
display_output_check :: () {}

input_init :: (window: *void) { init(*controllers.lock); }
input_poll :: () {}

audio_out_start_from :: (base: #Context) {
    a := *audio_out;
    if a.running  return;
    a.write_pos = 0;
    a.read_pos = 0;
    audio_out_set_context(base);
    a.running = true;   // the ring is still consumed, silently
    a.open = false;
}
audio_out_stop :: () {
    a := *audio_out;
    a.running = false;
    a.open = false;
    a.read_pos = a.write_pos;
}

ov_raster_glyph :: (font: Ov_Font, size: s32, cp: u32) -> Ov_Raster {
    return .{advance = size / 2};
}

game_window_dpi :: () -> u32 { return 96; }
game_window_mouse :: () -> x: float, y: float, inside: bool { return -10000, -10000, false; }

// The launcher's system sounds (ui/desk/sounds.jai): silent until alsa.jai.
alsa_play_wav :: (wav: [] u8) {}
