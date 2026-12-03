// Stands in for the game's window, presenter, CRT display and Esc window on
// macOS until they're ported (NEXT_STEPS.md, macOS M4 and M5): the same
// names as game_window.jai, present_d3d11.jai, crt_d3d11.jai and
// overlay.jai, doing nothing, so the launcher builds. Playing says it isn't
// ready (game_window_create fails).

// --- game_window.jai ---

MOUSE_LEFT  :: 0x08;
MOUSE_RIGHT :: 0x04;

Game_Window :: struct {
    hwnd:        *void;      // the NSWindow (M4)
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

mouse_mode_off :: () {
    game_window.mouse_travel = 0;
    game_window.mouse_mode = false;
}

mouse_mode_on :: () {}

game_window_create :: (title: string) -> bool {
    print("The game is built, but it can't play on a Mac yet: its window comes in the port's next step (NEXT_STEPS.md, macOS M4).\n");
    return false;
}

game_window_pump :: () -> bool { return false; }
toggle_fullscreen :: (save := true) {}
game_window_set_scale :: (scale: s32) {}

// --- present_d3d11.jai ---

present_init :: (window: *void) -> bool { return false; }
present_frame :: (fph: float = 0, raster: float = 0) {}
present_next_crt :: () {}
present_toggle_curvature :: () {}
present_next_white :: () {}
save_beam_pictures :: (dir: string, fph: float) -> s64 { return 0; }
save_window_picture :: (path: string) -> bool { return false; }

// --- overlay.jai ---

game_notify :: (title: string, value: string) {}
overlay_menu_open :: () -> bool { return false; }
overlay_open_menu :: () {}
overlay_close_menu :: () {}
overlay_quit_game :: () { runtime.screen.quit = true; }
overlay_pad :: (buttons: u16) {}
