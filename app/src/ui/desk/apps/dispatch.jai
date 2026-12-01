// The desktop's windows other than the launcher's (desk_shell.jai runs
// them): the love letter, a picture viewer with a photo of the Legendary
// Tree (drawn, not an image file), Notepad (one window per note, saved to
// its file in the Desktop folder), Properties sheets, the Trash, Display
// Properties, and Windows 95's message boxes.

draw_app_window :: (w: *Desk_Win, r: Rect, active: bool) {
    S := ui_scale();
    status, right: string;
    has_status := true;
    if w.kind == {
      case .LETTER;
        status = "Found in your shoe locker";
        right = "1 page";
      case .PHOTO;
        img := photo_rect(desk_body(r));
        status = "640 × 480 pixels  ·  JPEG";
        right = tprint("Zoom %1%2", cast(s64) (img.w / S / 640 * 100 + 0.5), "%");
      case .NOTEPAD;
        status = tprint("Ln %, Col %", w.scroll_line + 1, w.scroll_column + 1);
        right = ifx w.save then "Saving..." else ifx w.modified || w.edit.changed then "Modified" else ifx files.folder.count then "Saved" else "Not saved";
      case .TRASH;
        n := trash_count();
        status = tprint("% object%", n, ifx n == 1 then "" else "s");
        right = "Trash";
      case .MUSIC;
        status, right = music_window_status();
      case;
        has_status = false;
    }
    // A message box flashes when clicked around.
    lit := active;
    if w.kind == .MESSAGE && ui.time < desk.flash_until  lit = cast(s64) (ui.time * 12) % 2 == 0;
    message := w.kind == .MESSAGE;
    can_size := !message && w.kind != .PROPERTIES && w.kind != .DISPLAY;
    _, pressed := draw_desk_window(r, window_title(w), status, right, lit, tprint("win%", w.id),
                                   ifx w.maximized then null else *w.offset, ifx can_size then *w.maximized else null,
                                   has_status = has_status, close_only = !can_size);
    w.rect = r;
    body := desk_body(r, has_status);
    if w.kind == {
      case .LETTER;     draw_letter(body);
      case .PHOTO;      draw_photo(body);
      case .NOTEPAD;    draw_notepad(w, body, active);
      case .PROPERTIES; draw_properties(w, body);
      case .TRASH;      draw_trash(w, body, active);
      case .DISPLAY;    draw_display(w, body);
      case .MESSAGE;    draw_message(w, body);
      case .MUSIC;      draw_music(w, body, active);
    }
    if pressed == .CLOSE && message  answer_message(w, .CANCEL);
    else handle_title(w, pressed);
}
