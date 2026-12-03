// Linux: what isn't ported yet of the game's side: the display's vertical
// blank for frame pacing (display_output_linux.jai comes with the CRT
// display, docs/native-port.md "Playing on Linux"). Until then the game
// keeps the console's own clock and the FIFO swapchain paces the window.

Display_Output :: struct { refs: s32; }
display_output_keep :: (o: *Display_Output) {}
display_output_release :: (o: *Display_Output) {}
display_output_wait_blank :: (o: *Display_Output) -> bool { return false; }
display_output_for_window :: () -> *Display_Output { return null; }
display_output_check :: () {}
