// Companion windows: a window that belongs to another, its owner, and
// lives beside it (docs/native-app.md "Companion windows"). The launcher's
// chat is ときめき.exe's companion; the CRT settings' Live Preview is Game
// Properties'.
//
// A companion
//   - is docked to one side of its owner and moves with it; dragged away
//     it stays linked (its offset is from the docked place) and snaps back
//     (to any side) when dropped near one;
//   - hides while its owner is minimized and closes when its owner closes;
//     closed on its own, the owner's window menu shows it again;
//   - has no taskbar button (its owner's stands for both) and is raised
//     together with its owner, which shows active while it is;
//   - shows its owner in its title bar: a link badge, "Owner ▸ Title", and
//     while docked, clasps across the gap between the two.
// Which windows have which companions: COMPANIONS.

Dock_Side :: enum u8 { BELOW; RIGHT; LEFT; ABOVE; }

Companion_Def :: struct {
    owner:      Win_Kind;
    owner_item: s64 = -1;   // only the owner showing this item (a Control Panel sheet); -1: any
    kind:       Win_Kind;
    title:      string;     // its title bar's own part, and its entry in the owner's window menu
    dock:       Dock_Side;
}

COMPANIONS :: Companion_Def.[
    .{owner = .LAUNCHER, kind = .CHAT, title = "Chat", dock = .BELOW},
    .{owner = .PANEL, owner_item = 2 /* Panel.GAME + 1 */, kind = .CRT_PREVIEW, title = "Live Preview", dock = .RIGHT},
];

COMPANION_GAP  :: 10.0;   // logical pixels between a docked companion and its owner
COMPANION_SNAP :: 18.0;   // dropped this close to a docked place, it docks there

is_companion :: (w: *Desk_Win) -> bool { return w != null && w.companion_of != 0; }

// Its owner, even a closed one (the launcher is kept when closed).
desk_owner :: (w: *Desk_Win) -> *Desk_Win {
    if !is_companion(w)  return null;
    for desk.wins  if it.id == w.companion_of  return it;
    return null;
}

// The window a group is known by: a companion's owner, else the window.
group_root :: (w: *Desk_Win) -> *Desk_Win {
    if is_companion(w) { o := desk_owner(w); if o  return o; }
    return w;
}

same_group :: (a: *Desk_Win, b: *Desk_Win) -> bool { return a != null && b != null && group_root(a) == group_root(b); }

companion_def_index :: (w: *Desk_Win) -> s64 {
    o := desk_owner(w);
    if !o  return -1;
    for COMPANIONS  if it.kind == w.kind && it.owner == o.kind && (it.owner_item < 0 || it.owner_item == o.item)  return it_index;
    return -1;
}

companion_title :: (w: *Desk_Win) -> string {
    i := companion_def_index(w);
    return ifx i >= 0 then COMPANIONS[i].title else window_title(w);
}

// The companions a window can have (indices into COMPANIONS).
companion_defs_of :: (owner: *Desk_Win) -> [..] s64 /* temp */ {
    list: [..] s64;
    list.allocator = temp;
    if !owner || is_companion(owner)  return list;
    for COMPANIONS  if it.owner == owner.kind && (it.owner_item < 0 || it.owner_item == owner.item)  array_add(*list, it_index);
    return list;
}

// Its companion of that kind, open or closed (closed ones last until the
// next frame, the chat for good).
find_companion :: (owner: *Desk_Win, kind: Win_Kind) -> *Desk_Win {
    if !owner  return null;
    for desk.wins  if it.companion_of == owner.id && it.kind == kind  return it;
    return null;
}

companion_shown :: (owner: *Desk_Win, kind: Win_Kind) -> bool {
    c := find_companion(owner, kind);
    return c != null && !c.closed;
}

// Opens (or shows again) an owner's companion beside it. The owner keeps
// the keyboard.
desk_open_companion :: (owner: *Desk_Win, def_index: s64) -> *Desk_Win {
    if !owner || def_index < 0 || def_index >= COMPANIONS.count  return null;
    def := COMPANIONS[def_index];
    focus := desk.focus;
    c := find_companion(owner, def.kind);
    if c {
        c.closed = false;
    } else {
        c = desk_new_window(def.kind);
        c.companion_of = owner.id;
        c.dock = def.dock;
        m := window_memory(win_class(def.kind).key);
        if m  c.offset = .{m.frame.x, m.frame.y};
        companion_make_room(owner, c);
    }
    desk.focus = focus;
    desk_raise(owner);
    return c;
}

desk_toggle_companion :: (owner: *Desk_Win, def_index: s64) {
    if !owner || def_index < 0 || def_index >= COMPANIONS.count  return;
    if companion_shown(owner, COMPANIONS[def_index].kind)  desk_close(find_companion(owner, COMPANIONS[def_index].kind));
    else desk_open_companion(owner, def_index);
}

// Its size (physical): its class's, or the owner's along the docked side.
companion_size :: (w: *Desk_Win, owner_rect: Rect) -> float, float {
    S := ui_scale();
    c := win_class(w.kind);
    cw := ifx c.w > 0 then c.w * S else owner_rect.w;
    ch := ifx c.h > 0 then c.h * S else owner_rect.h;
    if w.dock == .BELOW || w.dock == .ABOVE  cw = ifx c.w > 0 then c.w * S else owner_rect.w;
    return cw, ch;
}

// The docked place on a side of the owner's rect.
companion_docked_rect :: (side: Dock_Side, owner_rect: Rect, cw: float, ch: float) -> Rect {
    gap := COMPANION_GAP * ui_scale();
    if side == {
      case .BELOW; return .{owner_rect.x, owner_rect.y + owner_rect.h + gap, cw, ch};
      case .ABOVE; return .{owner_rect.x, owner_rect.y - gap - ch, cw, ch};
      case .RIGHT; return .{owner_rect.x + owner_rect.w + gap, owner_rect.y, cw, ch};
      case .LEFT;  return .{owner_rect.x - gap - cw, owner_rect.y, cw, ch};
    }
    return .{};
}

// Where a companion is: its docked place moved by its offset, kept where
// its title bar can be grabbed (without changing the offset: it stays
// docked when its owner goes near an edge).
companion_rect :: (w: *Desk_Win, owner_rect: Rect, cw: float, ch: float) -> Rect {
    S := ui_scale();
    a := desk_area();
    r := companion_docked_rect(w.dock, owner_rect, cw, ch);
    r.x = clamp(r.x + w.offset.x * S, a.x - r.w + 120 * S, a.x + a.w - 120 * S);
    r.y = clamp(r.y + w.offset.y * S, a.y, a.y + a.h - (DESK_TITLE + DESK_FRAME + 6) * S);
    return r;
}

companion_docked :: (w: *Desk_Win) -> bool { return w.offset.x == 0 && w.offset.y == 0; }

// A companion's place (its home) from its owner's.
companion_home :: (w: *Desk_Win) -> Rect {
    o := desk_owner(w);
    if !o  return .{};
    cw, ch := companion_size(w, o.home);
    return companion_rect(w, o.home, cw, ch);
}

// Opening beside an owner near the desktop's edge: the owner moves over to
// make room, if it can.
companion_make_room :: (owner: *Desk_Win, w: *Desk_Win) {
    S := ui_scale();
    a := desk_area();
    o := ifx owner.kind == .LAUNCHER then owner.home else desk_app_rect(owner);
    if o.w <= 0  return;
    cw, ch := companion_size(w, o);
    r := companion_docked_rect(w.dock, o, cw, ch);
    dx, dy: float;
    if r.x + r.w > a.x + a.w  dx = max(a.x - o.x, a.x + a.w - (r.x + r.w));
    if r.x < a.x              dx = min(a.x + a.w - (o.x + o.w), a.x - r.x);
    if r.y + r.h > a.y + a.h  dy = max(a.y - o.y, a.y + a.h - (r.y + r.h));
    owner.offset.x += dx / S;
    owner.offset.y += dy / S;
}

// After a drag: dropped near a docked place (on any side), it docks there.
companion_settle :: (w: *Desk_Win, dragging: bool) {
    if dragging || companion_docked(w)  return;
    o := desk_owner(w);
    if !o || w.last.w <= 0  return;
    S := ui_scale();
    cw, ch := companion_size(w, o.home);
    for side: Dock_Side.[.BELOW, .RIGHT, .LEFT, .ABOVE] {
        d := companion_docked_rect(side, o.home, cw, ch);
        if abs(d.x - w.last.x) < COMPANION_SNAP * S && abs(d.y - w.last.y) < COMPANION_SNAP * S {
            w.dock = side;
            w.offset = .{};
            return;
        }
    }
}

// Back in its docked place (the window menu's Dock).
companion_dock :: (w: *Desk_Win) {
    i := companion_def_index(w);
    if i >= 0  w.dock = COMPANIONS[i].dock;
    w.offset = .{};
}

// --- Its frame ---

// The clasps holding a docked companion to its owner: two little gel
// links across the gap, in the title bar's colour.
draw_companion_clasps :: (owner_rect: Rect, r: Rect, side: Dock_Side, active: bool) {
    S := ui_scale();
    gap := COMPANION_GAP * S;
    long := 26 * S;
    thick := gap + 12 * S;
    top := ifx active then rgb(0x3E97DE) else rgb(0xA9B7C4);
    bottom := ifx active then rgb(0xA6DCF8) else rgb(0xE1E8EE);
    edge := ifx active then rgb(0x1E6AA8, 0.9) else rgb(0x8193A4, 0.9);
    vertical := side == .BELOW || side == .ABOVE;   // the gap runs across: clasps stand upright
    if vertical {
        x0 := max(owner_rect.x, r.x); x1 := min(owner_rect.x + owner_rect.w, r.x + r.w);
        if x1 - x0 < 3 * long  return;
        gy := ifx side == .BELOW then owner_rect.y + owner_rect.h else r.y + r.h;
        for t: float.[0.18, 0.82] {
            cx := x0 + (x1 - x0) * t;
            c := Rect.{cx - long / 2, gy + gap / 2 - thick / 2, long, thick};
            draw_shadow(c, 4 * S, 4 * S, rgb(0x05303D, 0.3), 1 * S);
            draw_gel(c, 4 * S, top, bottom, edge);
            draw_circle(cx, gy + gap / 2, 2.2 * S, rgb(0xFFFFFF, 0.9), border = 1 * S, border_color = edge);
        }
    } else {
        y0 := max(owner_rect.y, r.y); y1 := min(owner_rect.y + owner_rect.h, r.y + r.h);
        if y1 - y0 < 3 * long  return;
        gx := ifx side == .RIGHT then owner_rect.x + owner_rect.w else r.x + r.w;
        for t: float.[0.2, 0.8] {
            cy := y0 + (y1 - y0) * t;
            c := Rect.{gx + gap / 2 - thick / 2, cy - long / 2, thick, long};
            draw_shadow(c, 4 * S, 4 * S, rgb(0x05303D, 0.3), 1 * S);
            draw_gel(c, 4 * S, top, bottom, edge);
            draw_circle(gx + gap / 2, cy, 2.2 * S, rgb(0xFFFFFF, 0.9), border = 1 * S, border_color = edge);
        }
    }
}

COMPANION_TITLE :: 22.0;   // a companion's title bar is a little lower than a window's

// A companion's frame: a slimmer title bar (link badge, "Owner ▸ Title",
// close), the paper, no status bar. Returns the body and the title button
// pressed; a double click on the title docks it again.
draw_companion_frame :: (w: *Desk_Win, r: Rect, active: bool) -> body: Rect, pressed: Title_Button {
    S := ui_scale();
    line := max(1.0, floor(S));
    o := desk_owner(w);
    if o && companion_docked(w) && o.home.w > 0  draw_companion_clasps(o.home, r, w.dock, active);
    draw_shadow(r, 8 * S, 18 * S, rgb(0x05303D, 0.4), 8 * S);
    draw_rect(r, Desk.face, 6 * S, border = line, border_color = rgb(0x2B5568, 0.8));
    draw_rect(inset(r, line), TRANSPARENT, 5 * S, border = line, border_color = rgb(0xFFFFFF, 0.95));
    f := DESK_FRAME * S;
    bar := Rect.{r.x + f, r.y + f, r.w - 2 * f, COMPANION_TITLE * S};
    double: bool;
    owner_name := ifx o then companion_owner_name(o) else "";
    pressed := draw_title_gel(bar, companion_title(w), active, tprint("comp%", w.id), *w.offset, buttons = true, close_only = true,
                              owner_title = owner_name, double_clicked = *double);
    if double  companion_dock(w);
    companion_settle(w, ui.active_id == hash_id(tprint("comp%", w.id), hash_id("desk-title")) && input.mouse_down);
    body := Rect.{r.x + f, bar.y + bar.h + 2 * S, r.w - 2 * f, r.h - (bar.y + bar.h + 2 * S - r.y) - f};
    return body, pressed;
}

// How a companion's title bar names its owner: its title, without what it
// shows (ときめき.exe's tab).
companion_owner_name :: (o: *Desk_Win) -> string {
    if o.kind == .LAUNCHER  return "ときめき.exe";
    return window_title(o);
}

// A companion other than the chat (drawn with the launcher): its frame and
// its contents.
draw_companion_window :: (w: *Desk_Win, active: bool) {
    r := w.home;
    if r.w <= 0  return;
    body, pressed := draw_companion_frame(w, r, active);
    w.rect = r;
    draw_field(body);
    if w.kind == {
      case .CRT_PREVIEW; draw_crt_preview(w, body, active);
    }
    handle_title(w, pressed);
}

// The link badge drawn in a companion's title bar in place of the heart:
// two chain links.
draw_link_badge :: (cx: float, cy: float, r: float, active: bool) {
    S := ui_scale();
    draw_circle(cx, cy, r, rgb(0xFFFFFF, 0.95), border = 1 * S, border_color = rgb(0x1E6AA8, 0.5));
    ink := ifx active then rgb(0x1E6AA8) else rgb(0x6F8294);
    lw := r * 0.62; lh := r * 0.38;
    t := max(1.2 * S, r * 0.16);
    ANGLE :: -0.6;   // the chain runs up to the right
    for k: 0..1 {
        d := ifx k == 0 then -r * 0.24 else r * 0.24;
        px, py := cx + d * cos(ANGLE), cy + d * sin(ANGLE);
        draw_shape(.ROUND_RECT, .{px - lw / 2, py - lh / 2, lw, lh}, .{fill = TRANSPARENT, radius = lh / 2, border = t, border_color = ink, rotation = ANGLE});
    }
}
