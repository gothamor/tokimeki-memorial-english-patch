// Stands in for the Esc window and the notifications on macOS until
// they're ported (NEXT_STEPS.md, macOS M5): the same names as overlay.jai.
// Esc does nothing yet; a notification is printed.

// --- overlay.jai ---

game_notify :: (title: string, value: string) { print("%: %\n", title, value); }
overlay_menu_open :: () -> bool { return false; }
overlay_open_menu :: () {}
overlay_close_menu :: () {}
overlay_quit_game :: () { runtime.screen.quit = true; }
overlay_pad :: (buttons: u16) {}
