// Companion windows: a window that belongs to another, its owner, and
// lives beside it (docs/native-app.md "Companion windows"). The launcher's
// chat is ときめき.exe's companion; the CRT settings' Live Preview is Game
// Properties'.
//
// A companion
//   - is docked to one side of its owner; while linked (near it) it moves
//     with it, else each moves on its own; dragged away it parts, brought
//     back near it links again, and dropped near a docked place (on any
//     side) it snaps there;
//   - hides while its owner is minimized and closes when its owner closes;
//     closed on its own, the owner's window menu shows it again;
//   - has no taskbar button (its owner's stands for both) and is raised
//     together with its owner, which shows active while it is;
//   - shows its owner in its title bar (a link badge, "Owner ▸ Title"), and
//     while linked, one gel link joins them, behind both: it thins as they
//     part, breaks past a reach (round tips drawing back) and grows back
//     when they meet.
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

COMPANION_GAP  :: 16.0;   // logical pixels between a docked companion and its owner (its link shows there)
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
        companion_dock(c);   // shown again beside its owner, linked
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

// Not linked, a companion stays where it is when its owner moves: its
// offset (from the docked place) takes the move back. Before its rect is
// worked out from the owner's, once a frame.
companion_follow :: (w: *Desk_Win, owner_rect: Rect) {
    if owner_rect.w <= 0  return;
    S := ui_scale();
    at := Desk_Offset.{owner_rect.x / S, owner_rect.y / S};   // logical: a DPI change isn't a move
    if w.owner_seen && !w.linked {
        w.offset.x -= at.x - w.owner_at.x;
        w.offset.y -= at.y - w.owner_at.y;
    }
    w.owner_at = at;
    w.owner_seen = true;
}

// A companion's place (its home) from its owner's.
companion_home :: (w: *Desk_Win) -> Rect {
    o := desk_owner(w);
    if !o  return .{};
    companion_follow(w, o.home);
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
            w.linked = true;
            return;
        }
    }
}

// Back in its docked place (the window menu's Dock).
companion_dock :: (w: *Desk_Win) {
    i := companion_def_index(w);
    if i >= 0  w.dock = COMPANIONS[i].dock;
    w.offset = .{};
    w.linked = true;
}

// --- The link ---

// One gel link joins a linked companion to its owner, drawn behind both
// across the gap between their facing edges, like water between them. It
// thins as they're pulled apart, breaks past COMPANION_REACH (each half
// drawing back into its window with a round tip; the two then
// move on their own) and grows out of both again within COMPANION_JOIN
// (they're linked again). It joins them however they stand: level with
// the middle of what the two have side by side, slanted when they have
// nothing.
COMPANION_REACH :: 60.0;    // logical pixels between the link's ends: farther, it parts
COMPANION_JOIN  :: 40.0;    // nearer, it joins again
LINK_RADIUS     :: 13.0;    // its half thickness where it meets the windows (docked)

// The link's ends, on the owner's and the companion's facing edges, kept
// `margin` from their corners.
companion_link_ends :: (o: Rect, c: Rect, margin: float) -> ax: float, ay: float, bx: float, by: float {
    keep :: (v: float, lo: float, hi: float, m: float) -> float {
        if hi - lo < 2 * m  return (lo + hi) / 2;
        return clamp(v, lo + m, hi - m);
    }
    gx := max(c.x - (o.x + o.w), o.x - (c.x + c.w));   // the gaps across and down (< 0: side by side)
    gy := max(c.y - (o.y + o.h), o.y - (c.y + c.h));
    if gx >= gy {
        right := c.x + c.w / 2 > o.x + o.w / 2;
        ax := ifx right then o.x + o.w else o.x;
        bx := ifx right then c.x else c.x + c.w;
        mid := (max(o.y, c.y) + min(o.y + o.h, c.y + c.h)) / 2;
        return ax, keep(mid, o.y, o.y + o.h, margin), bx, keep(mid, c.y, c.y + c.h, margin);
    }
    below := c.y + c.h / 2 > o.y + o.h / 2;
    ay := ifx below then o.y + o.h else o.y;
    by := ifx below then c.y else c.y + c.h;
    mid := (max(o.x, c.x) + min(o.x + o.w, c.x + c.w)) / 2;
    return keep(mid, o.x, o.x + o.w, margin), ay, keep(mid, c.x, c.x + c.w, margin), by;
}

// The link from a companion (its `home`) to its owner's rect. Drawn before
// the owner, which is under its companions (desk_raise), so it's behind
// both. Once a frame per shown companion: it moves the link's spring.
draw_companion_link :: (w: *Desk_Win, owner_rect: Rect, active: bool) {
    S := ui_scale();
    if owner_rect.w <= 0 || w.home.w <= 0 { spring_snap(*w.link, 0); return; }
    ax, ay, bx, by := companion_link_ends(owner_rect, w.home, (LINK_RADIUS + 12) * S);
    dist := sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay)) / S;
    if w.linked { if dist > COMPANION_REACH  w.linked = false; }
    else if dist < COMPANION_JOIN  w.linked = true;
    w.link.target = ifx w.linked then 1.0 else 0.0;
    // A little under-damped: it wobbles like water. It draws back a little
    // slower than it joins, so the round tips are seen.
    if w.linked  spring_update(*w.link, ui.dt, 170, 15);
    else         spring_update(*w.link, ui.dt, 100, 12);
    k := w.link.value;
    if k < 0.01 && !w.linked  return;

    // An hourglass: wide where it meets the windows, pinched between them,
    // both thinner the farther it's pulled.
    stretch := clamp((dist - COMPANION_GAP) / (COMPANION_REACH - COMPANION_GAP), 0, 1);
    R := LINK_RADIUS * S * (1 - 0.3 * stretch);
    waist := R * (0.75 - 0.5 * stretch);   // docked about three quarters as thick as its ends
    // Parting, it breaks in the middle and each half draws back (round-tipped)
    // while it thins into its window; joining, the reverse.
    reach := 0.5 * clamp(k, 0, 1) * clamp(k, 0, 1);
    r_end := R * clamp(k * 1.5, 0, 1.2);
    if r_end < 0.3  return;

    middle := ifx active then rgb(0x9AD6F7) else rgb(0xE3E9EE);
    sides  := ifx active then rgb(0x2E86D0) else rgb(0x9AAABA);
    edge   := ifx active then rgb(0x1E6AA8, 0.9) else rgb(0x8193A4, 0.9);
    off := 2 * S;
    draw_link(ax, ay + off, bx, by + off, r_end, waist, reach, rgb(0x05303D, 0.3), TRANSPARENT, TRANSPARENT, softness = 3 * S);
    draw_link(ax, ay, bx, by, r_end, waist, reach, middle, sides, edge, border = max(1.0, floor(S)));
}

// --- Its frame ---

COMPANION_TITLE :: 22.0;   // a companion's title bar is a little lower than a window's

// A companion's frame: a slimmer title bar (link badge, "Owner ▸ Title",
// close), the paper, no status bar. Returns the body and the title button
// pressed; a double click on the title docks it again.
draw_companion_frame :: (w: *Desk_Win, r: Rect, active: bool) -> body: Rect, pressed: Title_Button {
    S := ui_scale();
    line := max(1.0, floor(S));
    o := desk_owner(w);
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
