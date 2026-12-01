// The launcher's own windows on the desktop: ときめき.exe (the PC version's
// screens, native_side.jai) and its chat, laid out and slid in with the side.

// --- The launcher, its chat, and the other windows ---

// The PC side's windows, back to front, and the note with the version stuck
// on the desktop beside where the launcher opens. The launcher, the chat
// and the note slide in from the right in turn (`since`, `dir`; slide_in).
draw_native_windows :: (area: Rect, alpha: float, since: float, dir: float) {
    S := ui_scale();
    dt := ui.dt;
    caption := CAPTION_HEIGHT * S;
    footer_h := (TASKBAR_H + 6) * S;
    gap := 18 * S;
    card_w := min(area.w - 2 * 40 * S, CARD_MAX_WIDTH * S);
    show_note := area.w - card_w >= 2 * 100 * S;
    if show_note  card_w = min(card_w, area.w - 2 * 104 * S);

    distance := area.w * 0.6;
    card_dx, card_sa := slide_in(since, 0.04, dir, distance);
    inner_dx, inner_sa := slide_in(since, 0.16, dir, 110 * S);
    dlg_dx, dlg_sa := slide_in(since, 0.11, dir, distance);
    tag_dx, tag_sa := slide_in(since, 0.22, dir, distance * 0.6);

    dialogue_h := dialogue_height(card_w, nat.dialogue);
    spring_update(*nat.panel_height, dt, 220, 26);
    card_h := nat.panel_height.value + (DESK_TOP + DESK_BOTTOM) * S;
    stack_h := 10 * S + card_h + gap + dialogue_h;
    room := area.h - caption - footer_h;
    top := caption + max(8 * S, (room - stack_h) / 2) + 10 * S;
    if stack_h > room { top = caption + 4 * S; gap = 6 * S; }
    base := Rect.{area.x + (area.w - card_w) / 2, top, card_w, card_h};
    chat_base := Rect.{base.x, min(base.y + card_h + gap, area.h - footer_h - dialogue_h), card_w, dialogue_h};
    if desk.cascade_launcher {
        // Cascade Windows: the launcher first, the chat after it.
        a := desk_area();
        desk.launcher.offset = .{(a.x + 12 * S - base.x) / S, (a.y + 8 * S - base.y) / S};
        desk.chat.offset = .{(a.x + 40 * S - chat_base.x) / S, (a.y + 36 * S - chat_base.y) / S};
        desk.cascade_launcher = false;
    }
    card := desk_place(base, *desk.launcher.offset);
    card.x += card_dx;
    card.y += intro.card_dy;
    chat := desk_place(chat_base, *desk.chat.offset);
    chat.x += dlg_dx;
    chat.y += intro.dlg_dy;
    desk.launcher.home = card;
    desk.chat.home = chat;
    for desk.wins  if it.kind != .LAUNCHER && it.kind != .CHAT && !it.closed  it.home = desk_app_rect(it);

    // The note is on the desktop: it stays when the windows move or minimize.
    if show_note {
        global_alpha = intro.tag_a * alpha * tag_sa;
        note_card := Rect.{base.x + tag_dx + intro.tag_dx, base.y, base.w, base.h};
        desk.note_rect = draw_desk_version_tag(note_card);
    }

    // The windows, back to front. The mouse belongs to the topmost one under
    // it (desk.owner): the others' widgets don't see it.
    front := desk_top();
    was_blocked := ui.blocked;
    order: [..] *Desk_Win;
    order.allocator = temp;
    array_add(*order, ..desk.wins);   // (a window opened while drawing joins next frame)
    for w: order {
        if !desk_visible(w)  continue;
        ui.blocked = was_blocked || menu_is_open() || desk.owner != w.id && (desk.owner != 0 || desk.modal != 0);
        active := front == w;
        if w.kind == {
          case .LAUNCHER; draw_launcher_window(w, card, alpha * card_sa, inner_dx, inner_sa, active);
          case .CHAT;
            global_alpha = intro.dlg_a * alpha * dlg_sa;
            handle_title(w, draw_desk_chat(w, chat, "Launcher", nat.dialogue, nat.dialogue_start, active));
            w.rect = chat;
          case;
            r := w.home;
            r.x += card_dx;
            global_alpha = intro.card_a * alpha * card_sa;
            draw_app_window(w, r, active);
        }
    }
    ui.blocked = was_blocked;
    global_alpha = 1;
}

draw_launcher_window :: (w: *Desk_Win, card: Rect, alpha: float, inner_dx: float, inner_sa: float, active: bool) {
    S := ui_scale();
    card_a := intro.card_a * alpha;
    global_alpha = card_a;
    was_blocked := ui.blocked;
    right := tprint("% cores", processor_count());
    inner, pressed := draw_desk_window(card, tprint("ときめき.exe  -  %", native_tab_label()), native_status_text(), right, active, "main", *w.offset);
    w.rect = card;
    handle_title(w, pressed);

    // Content, sliding with the screen transition (and in after the window).
    transition := nat.transition;
    phase := ifx transition < 0.5 then transition * 2 else (transition - 0.5) * 2;
    content_alpha: float;
    offset: float;
    if transition >= 1 { content_alpha = 1; offset = 0; }
    else if transition < 0.5 { content_alpha = 1 - ease_in_out(phase); offset = -26 * S * ease_in_out(phase); }
    else { content_alpha = ease_out_cubic(phase); offset = 26 * S * (1 - ease_out_cubic(phase)); }
    if reduced_motion  offset = 0;
    content := Rect.{inner.x + offset + inner_dx, inner.y, inner.w, 0};

    ui.blocked = ui.blocked || transition < 0.5 || card_a * inner_sa < 0.9;
    global_alpha = content_alpha * card_a * inner_sa;
    used: float;
    {
        push_clip(inset(desk_body(card), 2 * S));
        used = native_screen(content);
    }
    if !active  ui.hand_target_set = false;   // the hand points only into the active window
    global_alpha = card_a;
    ui.blocked = was_blocked;
    nat.panel_height.target = used;
}

native_status_text :: () -> string {
    if nat.shown_screen == {
      case .SELECT;   return ifx nat.check_task then "Checking the disc..." else "Waiting for your game";
      case .BUILD;    return ifx nat.state == .OUT_OF_DATE then "game.dll: out of date" else "game.dll: not built yet";
      case .BUILDING; return ifx nat.build then tprint("Building... %1%2", cast(s64) (build_fraction(nat.build) * 100), "%") else "Building...";
      case .PLAY;     return "Ready";
      case .PLAYING;  return "Running";
      case .FAILED;   return "Error";
    }
    return "";
}
