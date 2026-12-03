// The launcher's own windows on the desktop: ときめき.exe (the PC version's
// screens, native_side.jai) and its chat, laid out and faded in with the
// side. Between the split screen and the PC side, the split screen's
// ときめき.exe card and the launcher morph into each other
// (draw_launcher_morph).

// --- The launcher, its chat, and the other windows ---

// The PC side's windows, back to front, and the note with the version stuck
// on the desktop beside where the launcher opens. They fade in, in place,
// one after another (`since`; fade_in); when the launcher grew out of the
// split screen's card, the others wait for it.
draw_native_windows :: (area: Rect, alpha: float, since: float) {
    S := ui_scale();
    dt := ui.dt;
    caption := CAPTION_HEIGHT * S;
    footer_h := (TASKBAR_H + 6) * S;
    gap := 18 * S;
    card_w := min(area.w - 2 * 40 * S, CARD_MAX_WIDTH * S);
    show_note := area.w - card_w >= 2 * 100 * S;
    if show_note  card_w = min(card_w, area.w - 2 * 104 * S);

    morph_e, morphing := morph_progress(.NATIVE);
    grew := app.morph_side == .NATIVE && app.morph_open && app.morph_start == app.open_time[Mode.NATIVE];   // this opening was a morph
    after := ifx grew then MORPH_TIME * 0.6 else 0.0;
    card_sa := fade_in(since, 0.02);
    inner_sa := fade_in(since, 0.12);
    dlg_sa := fade_in(since, 0.09 + after);
    tag_sa := fade_in(since, 0.18 + after);
    others_sa := fade_in(since, 0.04 + after);

    dialogue_h := dialogue_height(card_w, nat.dialogue);
    spring_update(*nat.panel_height, dt, 220, 26);
    card_h := nat.panel_height.value + (DESK_TOP + DESK_BOTTOM) * S;
    stack_h := 10 * S + card_h + gap + dialogue_h;
    room := area.h - caption - footer_h;
    top := caption + max(8 * S, (room - stack_h) / 2) + 10 * S;
    if stack_h > room { top = caption + 4 * S; gap = 6 * S; }
    base := Rect.{area.x + (area.w - card_w) / 2, top, card_w, card_h};
    if desk.cascade_launcher {
        // Cascade Windows: the launcher first (its chat docked under it).
        a := desk_area();
        desk.launcher.offset = .{(a.x + 12 * S - base.x) / S, (a.y + 8 * S - base.y) / S};
        companion_dock(desk.chat);
        desk.cascade_launcher = false;
    }
    card := desk_place(base, *desk.launcher.offset);
    desk.launcher.home = card;
    // The chat is ときめき.exe's companion (companion.jai): docked under it,
    // its width, as tall as its line.
    companion_follow(desk.chat, card);
    chat := companion_rect(desk.chat, card, card_w, dialogue_h);
    desk.chat.home = chat;
    for desk.wins  if it.kind != .LAUNCHER && !is_companion(it) && !it.closed  it.home = desk_app_rect(it);
    for desk.wins  if is_companion(it) && it.kind != .CHAT && !it.closed  it.home = companion_home(it);   // after their owners

    // The note is on the desktop: it stays when the windows move or minimize.
    if show_note {
        global_alpha = intro.tag_a * alpha * tag_sa;
        note_card := base;
        desk.note_rect = draw_desk_version_tag(note_card);
    }

    // The windows, back to front. The mouse belongs to the topmost one under
    // it (desk.owner): the others' widgets don't see it.
    front := desk_top();
    was_blocked := ui.blocked;
    order: [..] *Desk_Win;
    order.allocator = temp;
    array_add(*order, ..desk.wins);   // (a window opened while drawing joins next frame)
    for desk.wins  if is_companion(it) && !desk_visible(it)  spring_snap(*it.link, 0);   // shown again, it grows out
    for w: order {
        if !desk_visible(w)  continue;
        ui.blocked = was_blocked || menu_is_open() || desk.owner != w.id && (desk.owner != 0 || desk.modal != 0);
        active := front == w || same_group(front, w);   // an owner and its companions are active together
        // Its companions' links, behind it and them (companion.jai).
        if !is_companion(w) && !(w.kind == .LAUNCHER && morphing)  for c: order  if c.companion_of == w.id && desk_visible(c) {
            global_alpha = ifx c.kind == .CHAT then intro.dlg_a * alpha * dlg_sa else intro.card_a * alpha * others_sa;
            draw_companion_link(c, w.home, active);
        }
        if w.kind == {
          case .LAUNCHER;
            if morphing {
                // Growing out of the card here; shrinking back, it's drawn
                // with the split screen (draw_side), towards its card.
                if app.morph_open {
                    global_alpha = intro.card_a * alpha;
                    draw_launcher_morph(card, app.morph_from, morph_e);
                }
                w.rect = card;
            } else draw_launcher_window(w, card, alpha * card_sa, inner_sa, active);
          case .CHAT;
            global_alpha = intro.dlg_a * alpha * dlg_sa;
            handle_title(w, draw_desk_chat(w, chat, "Launcher", nat.dialogue, nat.dialogue_start, active));
            w.rect = chat;
          case;
            global_alpha = intro.card_a * alpha * others_sa;
            if is_companion(w)  draw_companion_window(w, active);
            else                draw_app_window(w, w.home, active);
        }
    }
    ui.blocked = was_blocked;
    global_alpha = 1;
}

draw_launcher_window :: (w: *Desk_Win, card: Rect, alpha: float, inner_sa: float, active: bool) {
    S := ui_scale();
    card_a := intro.card_a * alpha;
    global_alpha = card_a;
    was_blocked := ui.blocked;
    right := tprint("% cores", processor_count());
    inner, pressed := draw_desk_window(card, tprint("ときめき.exe  -  %", native_tab_label()), native_status_text(), right, active, "main", *w.offset);
    w.rect = card;
    handle_title(w, pressed);

    // Content: on a screen change the old one fades out as the new one
    // fades in over it (and in after the window).
    transition := nat.transition;
    old_a, new_a := screen_fades(transition);
    content := Rect.{inner.x, inner.y, inner.w, 0};

    ui.blocked = ui.blocked || transition < 0.6 || card_a * inner_sa < 0.9;
    used: float;
    {
        push_clip(inset(desk_body(card), 2 * S));
        if old_a > 0.01 && nat.prev_screen != nat.screen {
            hand := ui.hand_target_set;   // (the hand points into the new screen)
            global_alpha = old_a * card_a * inner_sa;
            native_screen(content, nat.prev_screen);
            ui.hand_target_set = hand;
        }
        global_alpha = new_a * card_a * inner_sa;
        used = native_screen(content, nat.screen);
    }
    if !active  ui.hand_target_set = false;   // the hand points only into the active window
    global_alpha = card_a;
    ui.blocked = was_blocked;
    nat.panel_height.target = used;
}

// The split screen's ときめき.exe card and the launcher are one window:
// opening the PC side grows the card into the launcher, going back to the
// split screen shrinks the launcher into the card. The frame moves and
// resizes with an ease-out (no overshoot) and a soft light behind it; the
// card's contents fade out early and the launcher's screen fades in late,
// each at its own size and centred, so the two never overlap. `l` is how
// far it is the launcher, 0 (the card) to 1. It takes no input.
draw_launcher_morph :: (launcher: Rect, card: Rect, l: float) {
    S := ui_scale();
    r := lerp_rect(card, launcher, l);
    was_blocked := ui.blocked;
    ui.blocked = true;
    defer ui.blocked = was_blocked;
    base_alpha := global_alpha;
    defer global_alpha = base_alpha;

    glow := sin(PI * clamp(l, 0, 1));
    if glow > 0.01  draw_shape(.ROUND_RECT, inset(r, -14 * S), .{fill = rgb(0xFFFFFF, 0.32 * glow), radius = 18 * S, softness = 24 * S});

    is_launcher := l >= 0.5;
    title := ifx is_launcher then tprint("ときめき.exe  -  %", native_tab_label()) else "ときめき.exe";
    status := ifx is_launcher then native_status_text() else "The PC version";
    right := ifx is_launcher then tprint("% cores", processor_count()) else "";
    inner := draw_desk_window(r, title, status, right, true, ifx is_launcher then "main" else "teaser", null);
    body := inset(desk_body(r), 2 * S);

    // The card's contents, as on the card, centred in the window.
    card_a := 1 - smoothstep(0.0, 0.45, l);
    if card_a > 0.01 {
        push_clip(body);
        global_alpha = base_alpha * card_a;
        draw_teaser_body(.NATIVE, .{r.x + (r.w - card.w) / 2, r.y, card.w, card.h}, 0);
    }
    // The launcher's screen at its own width, centred (and still measured,
    // so the launcher's height keeps up while it's hidden).
    {
        push_clip(body);
        global_alpha = base_alpha * smoothstep(0.38, 0.95, l);
        content_w := launcher.w - 2 * DESK_SIDE * S;
        used := native_screen(.{inner.x + (inner.w - content_w) / 2, inner.y, content_w, 0}, nat.screen);
        nat.panel_height.target = used;
    }
    ui.hand_target_set = false;   // the pointing hand waits for the window to settle
}

native_status_text :: () -> string {
    if nat.shown_screen == {
      case .SELECT;   return ifx nat.check_task then "Checking the disc..." else "Waiting for your game";
      case .BUILD;    return ifx nat.state == .OUT_OF_DATE then tprint("%: out of date", GAME_LIBRARY) else tprint("%: not built yet", GAME_LIBRARY);
      case .BUILDING; return ifx nat.build then tprint("Building... %1%2", cast(s64) (build_fraction(nat.build) * 100), "%") else "Building...";
      case .PLAY;     return "Ready";
      case .PLAYING;  return "Running";
      case .FAILED;   return "Error";
    }
    return "";
}
