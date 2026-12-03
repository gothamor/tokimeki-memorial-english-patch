// --- Message boxes ---

message_height :: (w: *Desk_Win) -> float {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 13 * S};
    n := 0;
    for split(w.msg_text, "\n",, allocator = temp)  n += max(1, wrap_text(it, (w.frame.w - 90) * S, style).count);
    return DESK_FRAME * 2 + DESK_TITLE + 2 + 28 + n * 19 + 70;
}

draw_message :: (w: *Desk_Win, body: Rect) {
    S := ui_scale();
    draw_rect(body, Desk.face);
    // The icon: information, a question, or an error.
    ic := Rect.{body.x + 20 * S, body.y + 18 * S, 34 * S, 34 * S};
    cx, cy := rect_center(ic);
    info := w.msg == .INFO || w.msg == .UNINSTALLED;
    question := w.msg != .ERROR && !info;
    draw_circle(cx + 1.5 * S, cy + 2 * S, 17 * S, rgb(0x05303D, 0.25));
    if info {
        draw_circle(cx, cy, 17 * S, rgb(0xFFFFFF), border = 1.5 * S, border_color = rgb(0x1A66A8));
        draw_text_centered("i", cx, cy - 14 * S, Text_Style.{font = .HEAVY, size = 22 * S, color = rgb(0x1A66A8)});
    } else if question {
        draw_circle(cx, cy, 17 * S, rgb(0xFFFFFF), border = 1.5 * S, border_color = rgb(0x1A66A8));
        draw_text_centered("?", cx, cy - 14 * S, Text_Style.{font = .HEAVY, size = 22 * S, color = rgb(0x1A66A8)});
    } else {
        draw_circle(cx, cy, 17 * S, rgb(0xE8445E), border = 1.5 * S, border_color = rgb(0x9E1E34));
        draw_shape(.CROSS, inset(ic, 10 * S), .{fill = rgb(0xFFFFFF), p1 = 2 * S});
    }
    style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink};
    y := body.y + 20 * S;
    tw := body.w - 90 * S;
    for para: split(w.msg_text, "\n",, allocator = temp) {
        for wrap_text(para, tw, style) { draw_text(it, body.x + 72 * S, y, style); y += 19 * S; }
    }

    // The buttons each question has; Enter picks the first, Esc cancels.
    Choice :: struct { label: string; answer: Answer; };
    choices: [] Choice;
    if w.msg == {
      case .ERROR; #through;
      case .INFO;            choices = Choice.[.{"OK", .CANCEL}];
      case .SHUT_DOWN;       choices = Choice.[.{"Shut Down", .YES}, .{"Cancel", .CANCEL}];
      case .SAVE_CHANGES;    choices = Choice.[.{"Yes", .YES}, .{"No", .NO}, .{"Cancel", .CANCEL}];
      case .SAVE_ON_EXIT;    choices = Choice.[.{"Save All", .YES}, .{"Don't Save", .NO}, .{"Cancel", .CANCEL}];
      case .UNINSTALLED;     choices = Choice.[.{"OK", .YES}];
      case .INSTALLED;       choices = Choice.[.{"Start It Now", .YES}, .{"Not Now", .CANCEL}];
      case;                  choices = Choice.[.{"Yes", .YES}, .{"No", .CANCEL}];
    }
    salt := tprint("msg%", w.id);
    bw := 88 * S;
    for choices  bw = max(bw, text_width(it.label, Text_Style.{font = .BOLD, size = 13 * S}) + 28 * S);
    gap := 10 * S;
    by := body.y + body.h - 42 * S;
    bx := body.x + (body.w - choices.count * bw - (choices.count - 1) * gap) / 2;
    for choices {
        if button(it.label, .{bx, by, bw, 28 * S}, .GEL_SMALL, salt)  answer_message(w, it.answer);
        bx += bw + gap;
    }
    if desk.modal == w.id && ui.time > w.opened_at  for k: 0..input.key_count - 1 {
        if input.keys[k] == .ENTER   answer_message(w, choices[0].answer);
        if input.keys[k] == .ESCAPE  answer_message(w, .CANCEL);
    }
}

answer_message :: (w: *Desk_Win, answer: Answer) {
    if w.closed  return;
    w.closed = true;
    if desk.modal == w.id  desk.modal = 0;
    if w.msg == {
      case .EMPTY_TRASH;     if answer == .YES  empty_trash();
      case .DELETE_FOR_GOOD; if answer == .YES { it := find_item(w.msg_target); if it  delete_for_good(it); }
      case .SHUT_DOWN;       if answer == .YES  desk_do(.CONFIRM_SHUT_DOWN);
      case .SAVE_CHANGES;
        note := desk_find(w.msg_target);
        if !note || answer == .CANCEL  return;
        if answer == .YES  notepad_save(note, wait = true);
        note.modified = false;
        note.edit.changed = false;
        desk_close(note);
      case .UNINSTALL; #through;
      case .UNINSTALLED; #through;
      case .INSTALLED;
        install_answer(w.msg, answer);
      case .REPLACE_FILE;
        dialog := desk_find(w.msg_target);
        if dialog && answer == .YES  file_dialog_replace(dialog);
      case .SAVE_ON_EXIT;
        if answer == .CANCEL  return;
        for desk.wins  if it.kind == .NOTEPAD && !it.closed {
            if answer == .YES && (it.modified || it.edit.changed)  notepad_save(it, wait = true);
            it.modified = false;
            it.edit.changed = false;
        }
        input.closing = true;
    }
}
