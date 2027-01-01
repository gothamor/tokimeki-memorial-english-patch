// The PC side's look: a make-believe late-90s computer, its desktop seen
// close up on the monitor (after the PC scenes of visual novels such as
// Chaos;Head). Where the patcher has the game's pink title screen, wooden
// frames and green panels, the PC side has a pale cyan wallpaper with
// scanlines and line art, desktop icons, a taskbar with a start menu and a
// clock, and windows built from Windows 95 (bevelled frames, status bars,
// sunken fields, square title buttons, the minimize "zoom") and the first
// Aqua (glossy gel title bars and buttons, white pinstripes, the throbbing
// default button, the striped progress bar, the spinner).
//
// It works like a desktop too: wm.jai (windows), icons.jai, taskbar.jai,
// menu.jai, fs.jai (what's on it), apps/ (each window's contents). This
// file is how things look, and the small controls the windows share.

Desk :: struct {
    wall_top    :: #run rgb(0xA4E6EE);
    wall_bottom :: #run rgb(0x3EA6BD);
    ink         :: #run rgb(0x1C2A3A);
    ink_soft    :: #run rgb(0x4A5C6E);
    ink_dim     :: #run rgb(0x8193A4);
    aqua        :: #run rgb(0x2C8FD6);
    aqua_dark   :: #run rgb(0x1A66A8);
    pink        :: #run rgb(0xE8558F);
    heart       :: #run rgb(0xFF7EB6);
    face        :: #run rgb(0xE2E8EE);   // the frames' grey, a little bluer than Windows 95's
    shade       :: #run rgb(0x8E9DAC);
    dark        :: #run rgb(0x3A4856);
    paper       :: #run rgb(0xF9FBFD);
    stripe      :: #run rgb(0xEAF1F6);   // the pinstripes on the paper
    green       :: #run rgb(0x2E9A5E);
    tooltip     :: #run rgb(0xFFFFE1);
}

// A window's insets around its content (logical pixels): the frame, the
// title bar and the status bar, and the padding inside.
DESK_FRAME  :: 4.0;
DESK_TITLE  :: 30.0;
DESK_STATUS :: 24.0;
DESK_MENUBAR :: 23.0;   // a menu bar under the title bar
DESK_PAD    :: 18.0;
DESK_TOP    :: DESK_FRAME + DESK_TITLE + 2 + DESK_PAD;
DESK_SIDE   :: 24.0;
DESK_BOTTOM :: DESK_PAD + 2 + DESK_STATUS + DESK_FRAME;
TASKBAR_H   :: 34.0;

hash01 :: (n: s64) -> float {
    // A PCG-style integer hash (wrapping arithmetic on purpose).
    x := cast,trunc(u32) (n * 747796405 + 2891336453);
    x = cast,trunc(u32) ((cast(u64) ((x >> ((x >> 28) + 4)) ^ x)) * 277803737);
    x = (x >> 22) ^ x;
    return cast(float) (cast(float64) x / 4294967295.0);
}

fraction :: (x: float) -> float { return x - floor(x); }

lerp_rect :: (a: Rect, b: Rect, t: float) -> Rect {
    return .{a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.w + (b.w - a.w) * t, a.h + (b.h - a.h) * t};
}

Icon_Kind :: enum u8 { CDROM; APP; FOLDER; FOLDER_TEAL; IMAGE; TEXT; MUSIC; MAIL; TRASH; TRASH_FULL; CARD; DISC; WEB; POWER; MONITOR; FLOPPY; COMPUTER; FILE; CONTROL; HELP; RUN; FIND; CALC; GAME; CLOCK; SOUND; MOUSE; KEYS; GAMEPAD;
                       BACK; UP; CUT; COPY; PASTE; DELETE; IMAGE_VIEWER; INSTALL; ALBUM; }

// --- The desktop ---

// Drawn over the whole window and cut to the PC side by the caller's clip,
// so nothing moves with the divider.
draw_desk_backdrop :: (area: Rect) {
    S := ui_scale();
    t := ui.time;
    W := cast(float) window_w;
    H := cast(float) window_h;
    old_alpha := global_alpha;
    defer global_alpha = old_alpha;
    paper := WALLPAPERS[files.display.wallpaper];
    draw_rect(area, rgb(paper.top), fill_bottom = rgb(paper.bottom));
    global_alpha = app.intro_backdrop;
    if !paper.art { global_alpha = old_alpha; draw_desktop_icons(); return; }

    // The wallpaper: line art in pale cyan. A glare, rings like a logo's
    // with the game's name across them, a big heart, long sweeping curves.
    draw_shape(.ELLIPSE, .{W * 0.45, -H * 0.35, W * 0.8, H * 0.9}, .{fill = rgb(0xFFFFFF, 0.22), softness = 120 * S});
    rx := W * 0.62;
    ry := H * 0.47;
    R := min(W, H) * 0.31;
    draw_shape(.ELLIPSE, .{-W * 0.25, H * 0.28, W * 1.5, H * 0.95}, .{fill = TRANSPARENT, border = 1.5 * S, border_color = rgb(0xEFFFFF, 0.35), rotation = -0.13});
    draw_shape(.ELLIPSE, .{-W * 0.1, H * 0.40, W * 1.3, H * 0.8}, .{fill = TRANSPARENT, border = 1 * S, border_color = rgb(0xEFFFFF, 0.25), rotation = -0.18});
    hr := R * 0.95;
    draw_shape(.HEART, .{W * 0.30 - hr, H * 0.66 - hr * 0.9, 2 * hr, 2 * hr * 0.92},
               .{fill = rgb(0xFFFFFF, 0.07), border = 2 * S, border_color = rgb(0xFFFFFF, 0.32), rotation = -0.2});
    draw_circle(rx, ry, R, TRANSPARENT, border = 2.5 * S, border_color = rgb(0xF4FFFF, 0.45));
    draw_circle(rx, ry, R * 0.93, TRANSPARENT, border = 1 * S, border_color = rgb(0xF4FFFF, 0.35));
    draw_circle(rx + R * 0.55, ry - R * 0.1, R * 0.42, TRANSPARENT, border = 1.2 * S, border_color = rgb(0xF4FFFF, 0.3));
    mark := Text_Style.{font = .REGULAR, size = 40 * S, color = rgb(0xFFFFFF, 0.32), tracking = 12 * S};
    draw_text_centered("TOKIMEKI MEMORIAL", rx, ry - text_line_height(mark) / 2, mark);
    small := Text_Style.{font = .REGULAR, size = 15 * S, color = rgb(0xFFFFFF, 0.38), tracking = 6 * S};
    draw_text_centered("forever with you", rx, ry + 30 * S, small);

    // The monitor: scanlines, a slow bright band rolling down, dark corners.
    if files.display.scanlines  draw_shape(.SCANLINES, area, .{fill = TRANSPARENT, border_color = rgb(0x0B4E5E, 0.14), p1 = 3 * S});
    if !reduced_motion && files.display.band {
        band_h := 110 * S;
        by := fraction(t * 0.06) * (H + band_h * 2) - band_h;
        draw_rect(.{area.x, by, area.w, band_h / 2}, rgb(0xFFFFFF, 0), fill_bottom = rgb(0xFFFFFF, 0.07));
        draw_rect(.{area.x, by + band_h / 2, area.w, band_h / 2}, rgb(0xFFFFFF, 0.07), fill_bottom = rgb(0xFFFFFF, 0));
    }
    draw_shape(.ROUND_RECT, .{-40 * S, -40 * S, W + 80 * S, H + 80 * S},
               .{fill = TRANSPARENT, border = 150 * S, border_color = rgb(0x05303D, 0.30), radius = 120 * S, softness = 110 * S});

    draw_desktop_icons();
}

// An icon's picture in a `size` square whose top is at `gy`.
draw_icon_glyph :: (kind: Icon_Kind, cx: float, gy: float, size: float) {
    u := size / 34;   // the drawings are made for 34 units
    gx := cx - size / 2;
    if kind == {
      case .CDROM;
        if nat.has_check  draw_disc(cx, gy + 12 * u, 10 * u, spin = ui.time * 0.3);
        drive := Rect.{gx + 2 * u, gy + 18 * u, size - 4 * u, 13 * u};
        draw_shadow(drive, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(drive, rgb(0xEEF2F5), 2 * u, fill_bottom = rgb(0xBAC6D1), border = 1 * u, border_color = rgb(0x5A6B7C));
        draw_rect(.{drive.x + 4 * u, drive.y + 4 * u, drive.w - 8 * u, 2 * u}, rgb(0x5A6B7C));
        led := ifx nat.has_check then rgb(0x4CD964) else rgb(0x8FA0AE);
        draw_circle(drive.x + drive.w - 5 * u, drive.y + drive.h - 4 * u, 1.6 * u, led);
      case .APP;
        win := Rect.{gx + 1 * u, gy + 3 * u, size - 2 * u, size - 6 * u};
        draw_shadow(win, 3 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(win, rgb(0xFFFFFF), 3 * u, border = 1 * u, border_color = rgb(0x2B5568));
        draw_rect(.{win.x + 1 * u, win.y + 1 * u, win.w - 2 * u, 7 * u}, rgb(0x3E9BE0), 2 * u, fill_bottom = rgb(0x9AD6F7));
        draw_heart_small(cx, win.y + win.h * 0.62, 6.5 * u, Desk.heart);
      case .FOLDER; #through;
      case .FOLDER_TEAL;
        teal := kind == .FOLDER_TEAL;
        back := ifx teal then rgb(0x1E5B6E) else rgb(0xD9A936);
        top := ifx teal then rgb(0x3A8FA6) else rgb(0xFFE38A);
        bottom := ifx teal then rgb(0x1F6378) else rgb(0xEDBB45);
        draw_rect(.{gx + 2 * u, gy + 5 * u, size * 0.42, 8 * u}, back, 2 * u);
        draw_rect(.{gx + 2 * u, gy + 9 * u, size - 4 * u, size - 13 * u}, back, 2 * u);
        draw_rect(.{gx + 2 * u, gy + 12 * u, size - 4 * u, size - 16 * u}, top, 2 * u, fill_bottom = bottom,
                  border = 1 * u, border_color = with_alpha(back, 0.9));
        draw_rect(.{gx + 4 * u, gy + 13.5 * u, size - 8 * u, 1 * u}, rgb(0xFFFFFF, 0.45));
      case .IMAGE_VIEWER; #through;
      case .IMAGE; #through;
      case .TEXT;
        page := Rect.{gx + 6 * u, gy + 1 * u, size - 12 * u, size - 2 * u};
        draw_shadow(page, 1 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(page, rgb(0xFFFFFF), 1 * u, border = 1 * u, border_color = rgb(0x5A6B7C));
        {
            // The dog-ear: a square turned 45° on the corner, cut to the page.
            push_clip(page);
            f := 6 * u;
            draw_shape(.ROUND_RECT, .{page.x + page.w - f, page.y - f, 2 * f, 2 * f}, .{fill = rgb(0xC8D3DD), border = 1 * u, border_color = rgb(0x5A6B7C), rotation = PI / 4});
        }
        if kind == .TEXT {
            for k: 0..4  draw_rect(.{page.x + 4 * u, page.y + 9 * u + k * 4.5 * u, page.w - (ifx k == 4 then 12 else 8) * u, 1.5 * u}, rgb(0x8C9BAA));
        } else {
            pic := Rect.{page.x + 3 * u, page.y + 9 * u, page.w - 6 * u, page.h - 13 * u};
            draw_rect(pic, rgb(0x9ED8F5), 0, fill_bottom = rgb(0xE6F6FF));
            draw_circle(pic.x + pic.w * 0.72, pic.y + pic.h * 0.3, 2.6 * u, rgb(0xFF9EC4));
            draw_shape(.TRIANGLE, .{pic.x + 1 * u, pic.y + pic.h * 0.35, pic.w * 0.75, pic.h * 0.65}, .{fill = rgb(0x6CC08A), rotation = PI});
        }
        if kind == .IMAGE_VIEWER {
            // The Image Viewer: the picture with a magnifying glass over its
            // corner, so it isn't taken for a picture file.
            lx, ly, r := gx + 22 * u, gy + 22 * u, 7.5 * u;
            handle := Rect.{lx + 3.5 * u, ly + 4 * u, 4 * u, 11 * u};
            draw_shadow(handle, 2 * u, 2 * u, rgb(0x05303D, 0.3), 1 * u);
            draw_shape(.ROUND_RECT, handle, .{fill = rgb(0x7A4E2E), fill_bottom = rgb(0x4A2E1A), radius = 2 * u, rotation = 0.75});
            draw_shadow(.{lx - r, ly - r, 2 * r, 2 * r}, r, 3 * u, rgb(0x05303D, 0.35), 1 * u);
            draw_circle(lx, ly, r, rgb(0xDDF2FF, 0.55), border = 2.5 * u, border_color = rgb(0x34495C));
            draw_shape(.ELLIPSE, .{lx - r * 0.55, ly - r * 0.65, r * 0.7, r * 0.45}, .{fill = rgb(0xFFFFFF, 0.8), rotation = -0.6});
        }
      case .ALBUM;
        // Pink ring binder with a heart on the cover.
        cover := Rect.{gx + 4 * u, gy + 1 * u, 25 * u, 29 * u};
        draw_shadow(cover, 3 * u, 3 * u, rgb(0x622544, 0.35), u);
        draw_rect(cover, rgb(0xA53665), 3 * u);
        draw_rect(inset(cover, u), rgb(0xFFF8E8), 2 * u);
        cover.h -= 3 * u;
        draw_rect(cover, rgb(0xFFA7C5), 2 * u, fill_bottom = rgb(0xE6558E), border = u, border_color = rgb(0xA53665));
        draw_rect(.{gx + 10 * u, gy + 2 * u, u, 24 * u}, rgb(0xB94474));
        for i: 0..2 {
            ring := Rect.{gx + u, gy + (5 + 8 * i) * u, 7 * u, 3 * u};
            draw_rect(ring, rgb(0xE5FBFF), 1.5 * u, border = 0.7 * u, border_color = rgb(0x52617D));
        }
        draw_heart_small(gx + 19.5 * u, gy + 14 * u, 6 * u, rgb(0xFFF7FB));
      case .MUSIC;
        // The Music Player: a CD behind a blue glass ball like its Play
        // button, with a white pair of beamed notes on the ball.
        draw_disc(gx + 22 * u, gy + 11 * u, 10.5 * u);
        ox := gx + 14 * u;
        oy := gy + 20 * u;
        r := 12 * u;
        ball := Rect.{ox - r, oy - r, 2 * r, 2 * r};
        draw_shadow(ball, r, 3 * u, rgb(0x05303D, 0.35), 1.2 * u);
        draw_rect(ball, rgb(0x1C52B8), r, fill_bottom = rgb(0x6AAEF2), border = 1 * u, border_color = rgb(0x0C2F70));
        draw_shape(.ELLIPSE, .{ox - r * 0.62, oy + r * 0.02, r * 1.24, r * 0.84}, .{fill = rgb(0xBDEBFF, 0.5), softness = r * 0.3});
        draw_shape(.ELLIPSE, .{ox - r * 0.68, oy - r * 0.93, r * 1.36, r * 0.9}, .{fill = rgb(0xFFFFFF, 0.6), fill_bottom = rgb(0xFFFFFF, 0.05)});
        // ♫: two heads, two stems, one sloping beam.
        ink := rgb(0xFFFFFF);
        stem := 1.4 * u;
        h1x := ox - 4.2 * u;  h1y := oy + 4.6 * u;
        h2x := ox + 3.8 * u;  h2y := oy + 3.0 * u;
        hw := 5.0 * u;  hh := 3.6 * u;
        draw_shape(.ELLIPSE, .{h1x - hw / 2, h1y - hh / 2, hw, hh}, .{fill = ink, rotation = -0.45});
        draw_shape(.ELLIPSE, .{h2x - hw / 2, h2y - hh / 2, hw, hh}, .{fill = ink, rotation = -0.45});
        s1 := h1x + hw / 2 - stem;
        s2 := h2x + hw / 2 - stem;
        t1 := oy - 5.6 * u;
        t2 := oy - 7.2 * u;
        draw_rect(.{s1, t1, stem, h1y - t1}, ink);
        draw_rect(.{s2, t2, stem, h2y - t2}, ink);
        bx0 := s1;  by0 := t1;
        bx1 := s2 + stem;  by1 := t2;
        len := sqrt((bx1 - bx0) * (bx1 - bx0) + (by1 - by0) * (by1 - by0));
        beam := 2.6 * u;
        draw_shape(.ROUND_RECT, .{(bx0 + bx1) / 2 - len / 2, (by0 + by1) / 2 - 0.2 * u, len, beam},
                   .{fill = ink, radius = 0.3 * u, rotation = atan2(by1 - by0, bx1 - bx0)});
      case .MAIL;
        env := Rect.{gx + 2 * u, gy + 7 * u, size - 4 * u, size - 14 * u};
        draw_shadow(env, 1 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(env, rgb(0xFFFDF6), 1.5 * u, border = 1 * u, border_color = rgb(0x8C7B6A));
        flap := env.w * 0.55;
        for side: 0..1 {
            sx := ifx side then env.x + env.w * 0.75 else env.x + env.w * 0.25;
            draw_shape(.ROUND_RECT, .{sx - flap / 2, env.y + env.h * 0.27, flap, 1.2 * u}, .{fill = rgb(0x8C7B6A), rotation = ifx side then -0.62 else 0.62});
        }
        draw_shape(.HEART, .{cx - 5 * u, env.y + env.h * 0.42, 10 * u, 9.2 * u}, .{fill = rgb(0xFF6A8B), fill_bottom = rgb(0xE8445E)});
      case .MONITOR;
        draw_monitor(cx, gy + size * 0.5, 14 * u, 0);
      case .COMPUTER;
        // A beige 90s computer: the case under the monitor.
        box := Rect.{gx + 3 * u, gy + 22 * u, size - 6 * u, 9 * u};
        draw_shadow(box, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(box, rgb(0xF2E9D6), 2 * u, fill_bottom = rgb(0xD5C7AB), border = 1 * u, border_color = rgb(0x8C7B6A));
        draw_rect(.{box.x + 4 * u, box.y + 3.5 * u, box.w * 0.4, 1.5 * u}, rgb(0x5A4C3A));
        draw_circle(box.x + box.w - 5 * u, box.y + box.h / 2, 1.3 * u, rgb(0x4CD964));
        draw_monitor(cx, gy + 10 * u, 11 * u, 0);
      // The toolbars' small glyphs.
      case .BACK; #through;
      case .UP;
        green := rgb(0x2E9E5B);
        cy := gy + 17 * u;
        if kind == .BACK {
            draw_shape(.TRIANGLE, .{gx + 3 * u, cy - 9 * u, 14 * u, 18 * u}, .{fill = green, rotation = PI / 2});
            draw_rect(.{gx + 14 * u, cy - 4 * u, 16 * u, 8 * u}, green, 1 * u);
        } else {
            draw_icon_glyph(.FOLDER, cx, gy + 4 * u, size * 0.85);
            draw_shape(.TRIANGLE, .{cx - 7 * u, gy, 14 * u, 11 * u}, .{fill = green, rotation = PI});
            draw_rect(.{cx - 3 * u, gy + 9 * u, 6 * u, 10 * u}, green);
        }
      case .CUT;
        // Scissors: two blades crossing, two red rings.
        blade := rgb(0x8193A4);
        draw_shape(.ROUND_RECT, .{cx - 2 * u, gy + 1 * u, 4 * u, 22 * u}, .{fill = blade, radius = 2 * u, rotation = 0.4});
        draw_shape(.ROUND_RECT, .{cx - 2 * u, gy + 1 * u, 4 * u, 22 * u}, .{fill = blade, radius = 2 * u, rotation = -0.4});
        draw_circle(cx - 6 * u, gy + 26 * u, 4.5 * u, TRANSPARENT, border = 2.5 * u, border_color = rgb(0xC9343E));
        draw_circle(cx + 6 * u, gy + 26 * u, 4.5 * u, TRANSPARENT, border = 2.5 * u, border_color = rgb(0xC9343E));
      case .COPY;
        for k: 0..1 {
            page := Rect.{gx + 5 * u + k * 9 * u, gy + 3 * u + k * 8 * u, 16 * u, 20 * u};
            draw_rect(page, rgb(0xFFFFFF), 1 * u, border = 1.5 * u, border_color = rgb(0x5A6B7C));
            for l: 0..2  draw_rect(.{page.x + 3 * u, page.y + 5 * u + l * 4 * u, page.w - 6 * u, 1.5 * u}, rgb(0xB4C1CD));
        }
      case .PASTE;
        board := Rect.{gx + 6 * u, gy + 4 * u, size - 12 * u, size - 6 * u};
        draw_rect(board, rgb(0xC08A4A), 2 * u, border = 1.5 * u, border_color = rgb(0x7A5228));
        draw_rect(.{cx - 5 * u, gy + 1 * u, 10 * u, 6 * u}, rgb(0x8193A4), 1.5 * u);
        page := Rect.{board.x + 4 * u, board.y + 6 * u, board.w - 8 * u, board.h - 9 * u};
        draw_rect(page, rgb(0xFFFFFF), 0, border = 1 * u, border_color = rgb(0x8193A4));
        for l: 0..2  draw_rect(.{page.x + 3 * u, page.y + 4 * u + l * 4 * u, page.w - 6 * u, 1.5 * u}, rgb(0xB4C1CD));
      case .DELETE;
        draw_shape(.CROSS, .{cx - 11 * u, gy + 6 * u, 22 * u, 22 * u}, .{fill = rgb(0xC9343E), p1 = 3.5 * u});
      case .HELP;
        // A blue book with a question mark.
        book := Rect.{gx + 7 * u, gy + 3 * u, size - 14 * u, size - 5 * u};
        draw_shadow(book, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(book, rgb(0x3A7BD5), 2 * u, fill_bottom = rgb(0x1E4F9A), border = 1 * u, border_color = rgb(0x12305E));
        draw_rect(.{book.x + book.w - 5 * u, book.y + 2 * u, 3 * u, book.h - 4 * u}, rgb(0xF2F2E8));
        draw_text_centered("?", book.x + book.w / 2 - 2 * u, book.y + 3 * u, Text_Style.{font = .HEAVY, size = 20 * u, color = rgb(0xFFE07A)});
      case .RUN;
        win := Rect.{gx + 3 * u, gy + 6 * u, size - 10 * u, size - 14 * u};
        draw_rect(win, rgb(0xFFFFFF), 1 * u, border = 1.5 * u, border_color = rgb(0x5A6B7C));
        draw_rect(.{win.x, win.y, win.w, 5 * u}, Desk.aqua_dark, 1 * u);
        green := rgb(0x2E9E5B);
        draw_rect(.{gx + 12 * u, gy + 21 * u, 12 * u, 5 * u}, green);
        draw_shape(.TRIANGLE, .{gx + 22 * u, gy + 16 * u, 10 * u, 15 * u}, .{fill = green, rotation = -PI / 2});
      case .FIND;
        // A magnifying glass over a page.
        page := Rect.{gx + 4 * u, gy + 2 * u, size - 14 * u, size - 8 * u};
        draw_rect(page, rgb(0xFFFFFF), 1 * u, border = 1 * u, border_color = rgb(0x8193A4));
        for l: 0..3  draw_rect(.{page.x + 3 * u, page.y + 5 * u + l * 4 * u, page.w - 6 * u, 1.5 * u}, rgb(0xC9D3DD));
        draw_shape(.ROUND_RECT, .{gx + 24 * u, gy + 20 * u, 4 * u, 13 * u}, .{fill = rgb(0x5A4C3A), radius = 2 * u, rotation = 0.75});
        draw_circle(gx + 19 * u, gy + 17 * u, 8 * u, rgb(0xDDEFFF, 0.6), border = 2.5 * u, border_color = rgb(0x3A4856));
      case .CALC;
        body := Rect.{gx + 7 * u, gy + 1 * u, size - 14 * u, size - 2 * u};
        draw_shadow(body, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(body, rgb(0xF2E9D6), 2 * u, fill_bottom = rgb(0xD5C7AB), border = 1 * u, border_color = rgb(0x8C7B6A));
        draw_rect(.{body.x + 3 * u, body.y + 3 * u, body.w - 6 * u, 7 * u}, rgb(0xB8D8B0), 1 * u);
        for k: 0..8  draw_rect(.{body.x + 3.5 * u + (k % 3) * 6.5 * u, body.y + 13 * u + (k / 3) * 6 * u, 4.5 * u, 4 * u}, ifx k == 8 then rgb(0xE8445E) else rgb(0x5A4C3A), 1 * u);
      case .GAME;
        board := Rect.{gx + 4 * u, gy + 4 * u, size - 8 * u, size - 8 * u};
        draw_rect(board, rgb(0xF6D9E6), 2 * u, border = 1 * u, border_color = rgb(0xC9343E));
        for k: 0..8  if k != 4  draw_rect(.{board.x + 2 * u + (k % 3) * 8.6 * u, board.y + 2 * u + (k / 3) * 8.6 * u, 7.6 * u, 7.6 * u}, ifx k % 2 then rgb(0xFBEFF4) else rgb(0xEDBCD0), 1 * u);
        draw_shape(.HEART, .{cx - 6 * u, gy + 12 * u, 12 * u, 11 * u}, .{fill = rgb(0xE8445E)});
      case .CLOCK;
        draw_circle(cx + 1 * u, gy + 18 * u, 14 * u, rgb(0x05303D, 0.25));
        draw_circle(cx, gy + 17 * u, 14 * u, rgb(0xFFFFFF), border = 2 * u, border_color = Desk.aqua_dark);
        draw_rect(.{cx - 1 * u, gy + 8 * u, 2 * u, 10 * u}, Desk.ink);
        draw_rect(.{cx - 1 * u, gy + 16 * u, 8 * u, 2 * u}, Desk.ink);
        draw_circle(cx, gy + 17 * u, 1.6 * u, Desk.pink);
      case .SOUND;
        draw_rect(.{gx + 5 * u, gy + 12 * u, 7 * u, 10 * u}, rgb(0x3A4856), 1 * u);
        draw_shape(.TRIANGLE, .{gx + 6 * u, gy + 6 * u, 13 * u, 22 * u}, .{fill = rgb(0x3A4856), rotation = PI / 2});
        draw_circle(gx + 18 * u, gy + 17 * u, 6 * u, TRANSPARENT, border = 1.8 * u, border_color = Desk.aqua);
        draw_circle(gx + 18 * u, gy + 17 * u, 11 * u, TRANSPARENT, border = 1.8 * u, border_color = rgb(0x2C8FD6, 0.6));
        draw_rect(.{gx + 4 * u, gy + 4 * u, 14 * u, 26 * u}, Desk.face, 0);   // (the rings' left halves, hidden)
        draw_rect(.{gx + 5 * u, gy + 12 * u, 7 * u, 10 * u}, rgb(0x3A4856), 1 * u);
        draw_shape(.TRIANGLE, .{gx + 6 * u, gy + 6 * u, 13 * u, 22 * u}, .{fill = rgb(0x3A4856), rotation = PI / 2});
      case .MOUSE;
        m := Rect.{cx - 9 * u, gy + 6 * u, 18 * u, 26 * u};
        draw_shadow(m, 9 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(m, rgb(0xF2E9D6), 9 * u, fill_bottom = rgb(0xD5C7AB), border = 1 * u, border_color = rgb(0x8C7B6A));
        draw_rect(.{cx - 0.5 * u, m.y + 1 * u, 1 * u, 10 * u}, rgb(0x8C7B6A));
        draw_rect(.{m.x + 2 * u, m.y + 11 * u, m.w - 4 * u, 1 * u}, rgb(0x8C7B6A));
        draw_rect(.{cx - 1 * u, gy + 1 * u, 2 * u, 6 * u}, rgb(0x5A6B7C));
      case .KEYS;
        // A screen with its taskbar.
        scr := Rect.{gx + 2 * u, gy + 5 * u, size - 4 * u, size - 12 * u};
        draw_rect(scr, rgb(0x3EA6BD), 2 * u, border = 1.5 * u, border_color = rgb(0x3A4856));
        draw_rect(.{scr.x + 1.5 * u, scr.y + scr.h - 7 * u, scr.w - 3 * u, 5.5 * u}, rgb(0xE4EAF0));
        draw_rect(.{scr.x + 3 * u, scr.y + scr.h - 6 * u, 7 * u, 3.5 * u}, rgb(0xFFFFFF), 1 * u);
        draw_heart_small(scr.x + 5 * u, scr.y + scr.h - 4.2 * u, 1.4 * u, rgb(0xE8445E));
      case .GAMEPAD;
        pad := Rect.{gx + 1 * u, gy + 9 * u, size - 2 * u, 17 * u};
        draw_shadow(pad, 8 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(pad, rgb(0xC9CED6), 8 * u, fill_bottom = rgb(0x9AA3AF), border = 1 * u, border_color = rgb(0x4A5563));
        draw_rect(.{pad.x + 5 * u, pad.y + 7 * u, 9 * u, 3 * u}, rgb(0x3A4856));
        draw_rect(.{pad.x + 8 * u, pad.y + 4 * u, 3 * u, 9 * u}, rgb(0x3A4856));
        draw_circle(pad.x + pad.w - 8 * u, pad.y + 6 * u, 2 * u, rgb(0xE8445E));
        draw_circle(pad.x + pad.w - 4 * u, pad.y + 9.5 * u, 2 * u, rgb(0x2C8FD6));
        draw_circle(pad.x + pad.w - 12 * u, pad.y + 9.5 * u, 2 * u, rgb(0x2E9E5B));
      case .CONTROL;
        draw_icon_glyph(.FOLDER, cx, gy, size);
        draw_monitor(cx + 3 * u, gy + 21 * u, 8 * u, 0);
      case .FILE;
        page := Rect.{gx + 6 * u, gy + 1 * u, size - 12 * u, size - 2 * u};
        draw_shadow(page, 1 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(page, rgb(0xFFFFFF), 1 * u, border = 1 * u, border_color = rgb(0x5A6B7C));
        draw_rect(.{page.x + 4 * u, page.y + page.h * 0.42, page.w - 8 * u, page.h * 0.3}, rgb(0xE4EAF0), 1 * u, border = 1 * u, border_color = rgb(0xB4C1CD));
        draw_heart_small(page.x + page.w / 2, page.y + page.h * 0.57, 3 * u, rgb(0xB4C1CD));
      case .FLOPPY;
        // A 3.5" floppy disk: its shutter, and a label (with a heart).
        disk := Rect.{gx + 4 * u, gy + 3 * u, size - 8 * u, size - 6 * u};
        draw_shadow(disk, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(disk, rgb(0x3E6FB8), 2 * u, fill_bottom = rgb(0x26508F), border = 1 * u, border_color = rgb(0x173764));
        draw_rect(.{disk.x + disk.w * 0.25, disk.y, disk.w * 0.5, disk.h * 0.34}, rgb(0xD5DCE4), 1 * u, fill_bottom = rgb(0xA9B4C0));
        draw_rect(.{disk.x + disk.w * 0.52, disk.y + 2 * u, disk.w * 0.12, disk.h * 0.26}, rgb(0x3E6FB8));
        label := Rect.{disk.x + disk.w * 0.14, disk.y + disk.h * 0.48, disk.w * 0.72, disk.h * 0.46};
        draw_rect(label, rgb(0xFFFFFF), 1 * u);
        draw_heart_small(label.x + label.w / 2, label.y + label.h / 2, 3.5 * u, Desk.pink);
      case .TRASH; #through;
      case .TRASH_FULL;
        if kind == .TRASH_FULL {
            // Crumpled paper sticking out.
            draw_shape(.ROUND_RECT, .{gx + 9 * u, gy + 1 * u, 9 * u, 11 * u}, .{fill = rgb(0xFFFFFF), border = 1 * u, border_color = rgb(0x8C9BAA), radius = 2 * u, rotation = -0.4});
            draw_shape(.ROUND_RECT, .{gx + 17 * u, gy + 2 * u, 9 * u, 10 * u}, .{fill = rgb(0xFFF3B8), border = 1 * u, border_color = rgb(0x8C9BAA), radius = 2 * u, rotation = 0.35});
        }
        body := Rect.{gx + 7 * u, gy + 9 * u, size - 14 * u, size - 10 * u};
        draw_shadow(body, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(body, rgb(0xE7EDF2), 2 * u, fill_bottom = rgb(0xB9C6D2), border = 1 * u, border_color = rgb(0x5A6B7C));
        for k: 1..3  draw_rect(.{body.x + body.w * k / 4.0 - 0.5 * u, body.y + 4 * u, 1 * u, body.h - 7 * u}, rgb(0x7E8FA0));
        draw_rect(.{gx + 4 * u, gy + 5 * u, size - 8 * u, 4 * u}, rgb(0xF2F6F9), 1.5 * u, border = 1 * u, border_color = rgb(0x5A6B7C));
      case .CARD;
        // A PlayStation memory card: grey, a label at the top, contacts at the bottom.
        card := Rect.{gx + 8 * u, gy + 2 * u, size - 16 * u, size - 4 * u};
        draw_shadow(card, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(card, rgb(0xD5DAE0), 2 * u, fill_bottom = rgb(0xA9B2BC), border = 1 * u, border_color = rgb(0x5A6B7C));
        label := Rect.{card.x + 3 * u, card.y + 3 * u, card.w - 6 * u, card.h * 0.42};
        draw_rect(label, rgb(0xFFFFFF), 1 * u);
        draw_heart_small(label.x + label.w / 2, label.y + label.h / 2, 3.5 * u, Desk.pink);
        for k: 0..4  draw_rect(.{card.x + 3.5 * u + k * (card.w - 7 * u) / 5, card.y + card.h - 6 * u, 1.8 * u, 4 * u}, rgb(0xD9B64A));
      case .INSTALL;
        // Add/Remove Programs: a disc going into an open cardboard box.
        draw_disc(cx + 3 * u, gy + 10 * u, 9 * u, spin = 0);
        box := Rect.{gx + 4 * u, gy + 15 * u, size - 8 * u, size - 17 * u};
        draw_shadow(box, 2 * u, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_rect(box, rgb(0xE2B878), 1.5 * u, fill_bottom = rgb(0xC08A4A), border = 1 * u, border_color = rgb(0x7A5228));
        draw_shape(.ROUND_RECT, .{box.x - 3 * u, box.y - 3 * u, box.w * 0.5, 4 * u}, .{fill = rgb(0xEDC98E), border = 1 * u, border_color = rgb(0x7A5228), radius = 1 * u, rotation = -0.25});
        draw_shape(.ROUND_RECT, .{box.x + box.w * 0.5 + 3 * u, box.y - 3 * u, box.w * 0.5, 4 * u}, .{fill = rgb(0xEDC98E), border = 1 * u, border_color = rgb(0x7A5228), radius = 1 * u, rotation = 0.25});
        draw_rect(.{box.x + box.w * 0.3, box.y + box.h * 0.45, box.w * 0.4, 1.5 * u}, rgb(0x7A5228, 0.6));
        draw_heart_small(cx, box.y + box.h * 0.72, 3 * u, Desk.pink);
      case .DISC;
        draw_disc(cx, gy + 17 * u, 15 * u, spin = 0);
        draw_heart_small(cx - 8 * u, gy + 10 * u, 4 * u, Desk.pink);
      case .WEB;
        r := 14 * u;
        cy := gy + 17 * u;
        draw_shadow(.{cx - r, cy - r, 2 * r, 2 * r}, r, 3 * u, rgb(0x05303D, 0.3), 1 * u);
        draw_shape(.ROUND_RECT, .{cx - r, cy - r, 2 * r, 2 * r}, .{fill = rgb(0x7CCBF5), fill_bottom = rgb(0x2C7FC8), radius = r});
        draw_shape(.ELLIPSE, .{cx - 7 * u, cy - 5 * u, 9 * u, 7 * u}, .{fill = rgb(0x6CC08A)});
        draw_shape(.ELLIPSE, .{cx + 2 * u, cy + 1 * u, 8 * u, 9 * u}, .{fill = rgb(0x6CC08A)});
        draw_shape(.ELLIPSE, .{cx - r * 0.45, cy - r, r * 0.9, 2 * r}, .{fill = TRANSPARENT, border = 1 * u, border_color = rgb(0xFFFFFF, 0.6)});
        draw_rect(.{cx - r, cy - 0.5 * u, 2 * r, 1 * u}, rgb(0xFFFFFF, 0.6));
        draw_rect(.{cx - r * 0.7, cy - r * 0.85, r * 1.1, r * 0.6}, rgb(0xFFFFFF, 0.45), r * 0.3, fill_bottom = rgb(0xFFFFFF, 0));
      case .POWER;
        r := 13 * u;
        cy := gy + 17 * u;
        draw_shape(.ROUND_RECT, .{cx - r, cy - r, 2 * r, 2 * r}, .{fill = rgb(0xF2797F), fill_bottom = rgb(0xC9343E), radius = r, border = 1 * u, border_color = rgb(0x8A1E26)});
        ring := 7 * u;
        draw_circle(cx, cy + 1 * u, ring, TRANSPARENT, border = 2.2 * u, border_color = rgb(0xFFFFFF));
        draw_rect(.{cx - 3 * u, cy - ring - 1 * u, 6 * u, 6 * u}, rgb(0xE65C64));
        draw_rect(.{cx - 1.1 * u, cy - ring - 1.5 * u, 2.2 * u, 8 * u}, rgb(0xFFFFFF), 1.1 * u);
    }
}

// The shortcut arrow in an icon's corner.
draw_shortcut_arrow :: (x: float, y: float, s: float) {
    S := ui_scale();
    r := Rect.{x, y, s, s};
    draw_rect(r, rgb(0xFFFFFF), 1 * S, border = 1 * S, border_color = Desk.ink);
    cx, cy := rect_center(r);
    k := s / 11;
    draw_shape(.TRIANGLE, .{cx - 1 * k, cy - 4.5 * k, 5 * k, 5 * k}, .{fill = Desk.ink, rotation = -PI * 0.75});
    draw_shape(.ROUND_RECT, .{cx - 3.5 * k, cy - 0.25 * k, 5.5 * k, 1.5 * k}, .{fill = Desk.ink, rotation = -PI / 4});
}

// --- Frames ---

// A Windows 95 bevel: light along the top and left, dark along the bottom
// and right (the other way round when sunken).
draw_bevel :: (r: Rect, sunken := false, face := Desk.face) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_rect(r, face);
    light := rgb(0xFFFFFF);
    lo := Desk.shade;
    outer := Desk.dark;
    if sunken {
        draw_rect(.{r.x, r.y, r.w, line}, outer);
        draw_rect(.{r.x, r.y, line, r.h}, outer);
        draw_rect(.{r.x + line, r.y + line, r.w - 2 * line, line}, lo);
        draw_rect(.{r.x + line, r.y + line, line, r.h - 2 * line}, lo);
        draw_rect(.{r.x, r.y + r.h - line, r.w, line}, light);
        draw_rect(.{r.x + r.w - line, r.y, line, r.h}, light);
        return;
    }
    draw_rect(.{r.x, r.y, r.w, line}, light);
    draw_rect(.{r.x, r.y, line, r.h}, light);
    draw_rect(.{r.x, r.y + r.h - line, r.w, line}, outer);
    draw_rect(.{r.x + r.w - line, r.y, line, r.h}, outer);
    draw_rect(.{r.x + line, r.y + r.h - 2 * line, r.w - 2 * line, line}, lo);
    draw_rect(.{r.x + r.w - 2 * line, r.y + line, line, r.h - 2 * line}, lo);
}

// A white field sunk into the frame (Windows 95's list and text boxes).
draw_field :: (r: Rect, fill := Desk.paper) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_rect(r, fill);
    draw_rect(.{r.x, r.y, r.w, line}, Desk.shade);
    draw_rect(.{r.x, r.y, line, r.h}, Desk.shade);
    draw_rect(.{r.x + line, r.y + line, r.w - 2 * line, line}, Desk.dark);
    draw_rect(.{r.x + line, r.y + line, line, r.h - 2 * line}, Desk.dark);
    draw_rect(.{r.x, r.y + r.h - line, r.w, line}, rgb(0xFFFFFF));
    draw_rect(.{r.x + r.w - line, r.y, line, r.h}, rgb(0xFFFFFF));
}

// Aqua's gel: the colour deepest under a bright gloss along the top,
// lighter towards the bottom, with a soft glow (the caustic) low inside.
draw_gel :: (r: Rect, radius: float, top: Color, bottom: Color, edge: Color, glow := 1.0) {
    S := ui_scale();
    draw_rect(r, top, radius, fill_bottom = bottom, border = 1 * S, border_color = edge);
    draw_shape(.ROUND_RECT, .{r.x + r.w * 0.1, r.y + r.h * 0.55, r.w * 0.8, r.h * 0.38},
               .{fill = rgb(0xFFFFFF, 0.28 * glow), radius = r.h * 0.19, softness = r.h * 0.22});
    gloss_r := min(radius, r.h * 0.24);
    inset_x := max(radius * 0.45, 2 * S);
    gloss := Rect.{r.x + inset_x, r.y + 1.5 * S, r.w - 2 * inset_x, r.h * 0.46};
    draw_rect(gloss, rgb(0xFFFFFF, 0.82), gloss_r, fill_bottom = rgb(0xFFFFFF, 0.12));
}

Title_Button :: enum s8 { NONE :: -1; CLOSE :: 0; MAXIMIZE; MINIMIZE; MENU; MINI; }

// A title bar's Mini Player button (the Music Player's), and which way it goes.
Mini_Button :: enum u8 { NONE; TO_MINI; TO_FULL; }

// A window: a bevelled frame, a gel title bar (blue when it's the active
// window) with the app's heart, its title and three square buttons, white
// pinstriped paper, and a status bar with two sunken panels. The title bar
// moves the window (`drag`). Returns its content rect (its height is the
// window's minus the insets) and the title button clicked.
draw_desk_window :: (card: Rect, title: string, status: string, status_right: string, active: bool, id: string, drag: *Desk_Offset,
                      maximized: *bool = null, has_status := true, close_only := false, has_menu := false,
                      no_maximize := false, mini := Mini_Button.NONE, double_clicked: *bool = null) -> Rect, Title_Button {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_shadow(card, 8 * S, 22 * S, rgb(0x05303D, 0.42), 10 * S);
    draw_rect(card, Desk.face, 6 * S, border = line, border_color = rgb(0x2B5568, 0.8));
    draw_rect(inset(card, line), TRANSPARENT, 5 * S, border = line, border_color = rgb(0xFFFFFF, 0.95));

    f := DESK_FRAME * S;
    bar := Rect.{card.x + f, card.y + f, card.w - 2 * f, DESK_TITLE * S};
    pressed := draw_title_gel(bar, title, active, id, drag, buttons = true, maximized = maximized, close_only = close_only,
                              double_clicked = double_clicked, no_maximize = no_maximize, mini = mini);

    body := desk_body(card, has_status, has_menu);
    draw_field(body);
    draw_shape(.SCANLINES, inset(body, 2 * line), .{fill = TRANSPARENT, border_color = Desk.stripe, p1 = 4 * S});

    if !has_status  return .{card.x + DESK_SIDE * S, card.y + DESK_TOP * S, card.w - 2 * DESK_SIDE * S, card.h - (DESK_TOP + DESK_PAD + DESK_FRAME) * S}, pressed;
    sb := Rect.{card.x + f, card.y + card.h - f - DESK_STATUS * S, card.w - 2 * f, DESK_STATUS * S};
    right_w := ifx status_right.count then 120 * S else 0.0;
    gap := 3 * S;
    left := Rect.{sb.x, sb.y + 2 * S, sb.w - right_w - (ifx right_w > 0 then gap else 0.0), sb.h - 2 * S};
    style := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};
    draw_bevel(left, sunken = true);
    draw_text(ellipsize_middle(status, left.w - 16 * S, style), left.x + 8 * S, left.y + (left.h - text_line_height(style)) / 2, style);
    if right_w > 0 {
        right := Rect.{left.x + left.w + gap, left.y, right_w, left.h};
        draw_bevel(right, sunken = true);
        draw_text(ellipsize_middle(status_right, right.w - 16 * S, style), right.x + 8 * S, right.y + (right.h - text_line_height(style)) / 2, style);
    }
    return .{card.x + DESK_SIDE * S, card.y + DESK_TOP * S, card.w - 2 * DESK_SIDE * S, card.h - (DESK_TOP + DESK_BOTTOM) * S}, pressed;
}

// The paper of a window (between its title bar and status bar).
desk_body :: (card: Rect, has_status := true, has_menu := false) -> Rect {
    S := ui_scale();
    f := DESK_FRAME * S;
    top := f + DESK_TITLE * S + 2 * S + (ifx has_menu then DESK_MENUBAR * S + 1 * S else 0.0);
    status := ifx has_status then DESK_STATUS * S + 2 * S else 0.0;
    return .{card.x + f, card.y + top, card.w - 2 * f, card.h - top - f - status};
}

// A companion window's (companion.jai): `owner_title` names its owner,
// with a link badge for the heart; `double_clicked` takes a double click
// on the title instead of maximizing.
draw_title_gel :: (bar: Rect, title: string, active: bool, id := "", drag: *Desk_Offset = null, buttons := false, maximized: *bool = null, close_only := false,
                   owner_title := "", double_clicked: *bool = null, no_maximize := false, mini := Mini_Button.NONE) -> Title_Button {
    S := ui_scale();
    if active  draw_gel(bar, 4 * S, rgb(0x3E97DE), rgb(0xA6DCF8), rgb(0x1E6AA8, 0.9));
    else       draw_gel(bar, 4 * S, rgb(0xA9B7C4), rgb(0xE1E8EE), rgb(0x8193A4, 0.9), glow = 0.6);
    // The app's icon: a heart on a little white badge. Clicking it, or a
    // right click on the bar, opens the window's menu.
    ic := bar.h / 2;
    if owner_title.count  draw_link_badge(bar.x + 6 * S + ic * 0.62, bar.y + ic, ic * 0.62, active);
    else {
        draw_circle(bar.x + 6 * S + ic * 0.62, bar.y + ic, ic * 0.62, rgb(0xFFFFFF, 0.95), border = 1 * S, border_color = rgb(0x1E6AA8, 0.5));
        draw_heart_small(bar.x + 6 * S + ic * 0.62, bar.y + ic + 0.5 * S, ic * 0.36, rgb(0xE8445E));
    }
    result := Title_Button.NONE;
    if id.count {
        icon_r := Rect.{bar.x + 6 * S, bar.y, ic * 1.24, bar.h};
        icon_clicked, _ := interact(hash_id(id, hash_id("desk-sysmenu")), icon_r, focusable = false);
        if icon_clicked  result = .MENU;
        if !ui.blocked && input.mouse_inside && input.right_released && contains(bar, input.mouse_x, input.mouse_y)  result = .MENU;
    }
    style := Text_Style.{font = .HEAVY, size = 13.5 * S * bar.h / (DESK_TITLE * S), color = rgb(0xFFFFFF)};
    shadow := style;
    shadow.color = ifx active then rgb(0x0B3E66, 0.55) else rgb(0x3A4856, 0.4);
    bw := bar.h - 10 * S;
    // Right to left: Close, Maximize, Minimize, and the Music Player's Mini Player.
    kinds: [4] Title_Button;
    count := 0;
    kinds[count] = .CLOSE; count += 1;
    if !close_only {
        if !no_maximize { kinds[count] = .MAXIMIZE; count += 1; }
        kinds[count] = .MINIMIZE; count += 1;
    }
    if mini != .NONE { kinds[count] = .MINI; count += 1; }
    buttons_w := ifx buttons then count * bw + (count - 1) * 2 * S + 8 * S else 0.0;
    room := bar.w - 2 * ic - 14 * S - buttons_w;
    tx := bar.x + 2 * ic + 8 * S;
    ty := bar.y + (bar.h - text_line_height(style)) / 2;
    if owner_title.count {
        // "Owner ▸ Title": the owner a little dimmer, a pointer (drawn: the
        // font has no ▸), the title in full.
        own := title;
        title_w := text_width(own, style);
        joint_w := 18 * S;
        owner_text := ellipsize_middle(owner_title, max(0.0, room - title_w - joint_w), style);
        dim := style;
        dim.color = rgb(0xFFFFFF, ifx active then 0.78 else 0.85);
        x := tx;
        if owner_text.count {
            draw_text(owner_text, x + 1 * S, ty + 1 * S, shadow);
            x += draw_text(owner_text, x, ty, dim);
            g := 3.5 * S;
            ax, ay := x + joint_w / 2, bar.y + bar.h / 2;
            draw_shape(.TRIANGLE, .{ax - g * 0.8 + 1 * S, ay - g + 1 * S, 2 * g, 1.6 * g}, .{fill = shadow.color, rotation = -PI / 2});
            draw_shape(.TRIANGLE, .{ax - g * 0.8, ay - g, 2 * g, 1.6 * g}, .{fill = dim.color, rotation = -PI / 2});
            x += joint_w;
        }
        text := ellipsize_middle(own, tx + room - x, style);
        draw_text(text, x + 1 * S, ty + 1 * S, shadow);
        draw_text(text, x, ty, style);
    } else {
        text := ellipsize_middle(title, room, style);
        draw_text(text, tx + 1 * S, ty + 1 * S, shadow);
        draw_text(text, tx, ty, style);
    }

    if drag || maximized  desk_title_drag(.{bar.x + ic * 1.3 + 6 * S, bar.y, bar.w - buttons_w - ic * 1.3 - 6 * S, bar.h}, hash_id(id, hash_id("desk-title")), drag, maximized, double_clicked);

    // Close, maximize, minimize: Windows 95's square buttons.
    if buttons  for k: 0..count - 1 {
        kind := kinds[k];
        r := Rect.{bar.x + bar.w - 5 * S - (k + 1) * bw - k * 2 * S, bar.y + 5 * S, bw, bar.h - 10 * S};
        clicked, a := interact(hash_id(tprint("%", cast(s64) kind), hash_id(id, hash_id("desk-button"))), r, focusable = false);
        down := a.press.value > 0.5;
        draw_bevel(r, sunken = down);
        cx, cy := rect_center(r);
        if down { cx += 1 * S; cy += 1 * S; }
        g := r.h * 0.28;
        if kind == {
          case .CLOSE;    draw_shape(.CROSS, .{cx - g, cy - g, 2 * g, 2 * g}, .{fill = Desk.ink, p1 = 0.9 * S});
          case .MAXIMIZE; draw_rect(.{cx - g, cy - g, 2 * g, 2 * g}, TRANSPARENT, border = 1 * S, border_color = Desk.ink); draw_rect(.{cx - g, cy - g, 2 * g, 2 * S}, Desk.ink);
          case .MINIMIZE; draw_rect(.{cx - g, cy + g - 2 * S, g * 1.4, 2 * S}, Desk.ink);
          case .MINI;
            // To the mini player: a window with a small one filled in its
            // corner. Back: a small window, outlined, opening into the big one.
            draw_rect(.{cx - g, cy - g, 2 * g, 2 * g}, TRANSPARENT, border = 1 * S, border_color = Desk.ink);
            draw_rect(.{cx - g, cy - g, 2 * g, 2 * S}, Desk.ink);
            if mini == .TO_MINI  draw_rect(.{cx + g * 0.05, cy + g * 0.2, g * 0.95, g * 0.8}, Desk.ink);
            else {
                draw_rect(.{cx - g * 0.6, cy - g * 0.2, g * 1.2, g * 0.9}, TRANSPARENT, border = 1 * S, border_color = Desk.ink);
                draw_rect(.{cx - g * 0.6, cy - g * 0.2, g * 1.2, 1.5 * S}, Desk.ink);
            }
            if a.hover.value > 0.5 { desk.tip = ifx mini == .TO_MINI then "Mini Player" else "Full Player"; desk.tip_x = input.mouse_x; desk.tip_y = input.mouse_y + 22 * S; }
        }
        if clicked  result = kind;
    }
    return result;
}

// Dragging a title bar moves its window (`offset`; none while maximized);
// a double click maximizes it (`maximized`), or else the real window.
desk_title_drag :: (r: Rect, id: u64, offset: *Desk_Offset, maximized: *bool = null, double_clicked: *bool = null) {
    S := ui_scale();
    if !desk_interactive()  return;
    _, a := interact(id, r, focusable = false);
    if ui.active_id != id || !input.mouse_down  return;
    if input.mouse_pressed {
        if desk.title_click_id == id && ui.time - desk.title_click_time < 0.4 {
            desk.title_click_id = 0;
            ui.active_id = 0;   // no drag: the window changes size under the mouse
            if double_clicked  double_clicked.* = true;
            else if maximized  maximized.* = !maximized.*;
            else          window_toggle_maximize();
            return;
        }
        desk.title_click_id = id;
        desk.title_click_time = ui.time;
        if offset  desk.grab = .{input.mouse_x - offset.x * S, input.mouse_y - offset.y * S};
        return;
    }
    if !offset  return;
    offset.x = (input.mouse_x - desk.grab.x) / S;
    offset.y = (input.mouse_y - desk.grab.y) / S;
}

// A window laid out at `base`, moved by its offset and kept where its
// title bar can still be grabbed (the offset is corrected to match).
desk_place :: (base: Rect, offset: *Desk_Offset) -> Rect {
    S := ui_scale();
    a := desk_area();
    r := base;
    r.x = clamp(base.x + offset.x * S, a.x - r.w + 120 * S, a.x + a.w - 120 * S);
    r.y = clamp(base.y + offset.y * S, a.y, a.y + a.h - (DESK_TITLE + DESK_FRAME + 6) * S);
    // Kept as clamped (so a drag past the edge doesn't need undoing), but
    // only on a desktop of a real size: never from a window being minimized.
    if a.w > 300 * S && a.h > 200 * S {
        offset.x = (r.x - base.x) / S;
        offset.y = (r.y - base.y) / S;
    }
    return r;
}

// The dialogue box as a little chat window, ときめき.exe's companion
// (companion.jai: its title bar names its owner): the speaker's name in
// pink, the line typing itself out, and a blinking text cursor.
draw_desk_chat :: (w: *Desk_Win, r: Rect, speaker_name: string, dialogue: string, start: float, active: bool) -> Title_Button {
    S := ui_scale();
    line := max(1.0, floor(S));
    body, pressed := draw_companion_frame(w, r, active);
    draw_field(body);
    draw_shape(.SCANLINES, inset(body, 2 * line), .{fill = TRANSPARENT, border_color = Desk.stripe, p1 = 4 * S});

    _, text_style := dialogue_styles();
    text_style.color = Desk.ink;
    y := body.y + 10 * S;
    tag_style := Text_Style.{font = .HEAVY, size = text_style.size, color = Desk.pink};
    draw_text(tprint("%:", speaker_name), body.x + 12 * S, y, tag_style);
    tx, text_w := dialogue_text_area(r.x, r.w);

    chars_per_second :: 55.0;
    elapsed := max(0.0, ui.time - max(start, 0.3));
    reveal := ifx reduced_motion then -1 else cast(s64) (elapsed * chars_per_second);
    lines := wrap_text(dialogue, text_w - 10 * S, text_style);
    lh := text_line_height(text_style) * 1.12;
    shown := 0;
    total := 0;
    for lines  total += count_codepoints(it);
    cursor_x := tx;
    cursor_y := y;
    for line, i: lines {
        if i >= 3  break;
        n := count_codepoints(line);
        visible := ifx reveal < 0 then -1 else clamp(reveal - shown, 0, n);
        if visible != 0 || i == 0 {
            w := draw_text(line, tx, y + i * lh, text_style, visible);
            cursor_x = tx + w;
            cursor_y = y + i * lh;
        }
        shown += n;
    }
    done := reveal < 0 || reveal >= total;
    blink := ifx done && !reduced_motion then (ifx sin(ui.time * 6) > 0 then 1.0 else 0.0) else 1.0;
    if blink > 0  draw_rect(.{cursor_x + 3 * S, cursor_y + 2 * S, 1.6 * S, text_line_height(text_style) - 3 * S}, Desk.ink);
    return pressed;
}

// --- Pieces of the PC side's screens ---

// A keyboard key (a beige 90s one) with its label, and what it does after
// it. Returns the width used.
draw_keycap :: (x: float, y: float, key: string, what: string) -> float {
    S := ui_scale();
    key_style := Text_Style.{font = .HEAVY, size = 12 * S, color = rgb(0x3A3226)};
    what_style := Text_Style.{font = .BOLD, size = 13 * S, color = Desk.ink_soft};
    kw := max(28 * S, text_width(key, key_style) + 16 * S);
    cap := Rect.{x, y, kw, 25 * S};
    draw_rect(.{cap.x, cap.y + 1 * S, cap.w, cap.h + 2 * S}, rgb(0x9C8E74), 4 * S);   // its sides
    draw_rect(cap, rgb(0xF4EEDF), 4 * S, fill_bottom = rgb(0xDCD1BA), border = 1 * S, border_color = rgb(0xB9AB8F));
    draw_label_centered(key, cap, key_style);
    ww := text_width(what, what_style);
    draw_text(what, x + kw + 7 * S, y + 3 * S, what_style);
    return kw + 7 * S + ww;
}

// A step's mark, a status and not a control (a check box read as
// clickable), each a gel bead like the buttons: done, green with a white
// tick; running, a pearl bead with a blue spinner; to do, a small grey bead.
Step_State :: enum u8 { TODO; RUNNING; DONE; }

draw_step_mark :: (cx: float, cy: float, state: Step_State, on_dark := false) {
    S := ui_scale();
    if state == {
      case .RUNNING;
        r := 9 * S;
        // A pearl bead, so it shows on the running row's blue highlight.
        draw_gel_bead(cx, cy, r, rgb(0xC4DCF2), rgb(0xFFFFFF), rgb(0x5C8DBB), glow = 0.5);
        draw_spinner(cx, cy + 0.5 * S, r * 0.74, rgb(0x0F5FAE));
      case .DONE;
        r := 9 * S;
        draw_gel_bead(cx, cy, r, rgb(0x17853F), rgb(0x5CCB7C), rgb(0x116A32));
        tick := r * 0.56;
        tick_box := Rect.{cx - tick, cy - tick + 0.5 * S, 2 * tick, 2 * tick};
        draw_shape(.CHECK, .{tick_box.x, tick_box.y + 0.8 * S, tick_box.w, tick_box.h}, .{fill = rgb(0x0A4420, 0.55), p1 = 1.4 * S});   // its shadow
        draw_shape(.CHECK, tick_box, .{fill = rgb(0xFFFFFF), p1 = 1.4 * S});
      case .TODO;
        draw_gel_bead(cx, cy, 4.5 * S, rgb(0x7F8C99), rgb(0xC9D3DC), ifx on_dark then rgb(0xFFFFFF, 0.7) else rgb(0x6C7987), glow = 0.8);
    }
}

// A round gel bead on a soft shadow: deep at the top, bright below with a
// glow low inside, and a small highlight cap (draw_gel's covers half a
// button, too much for a mark this size: the tick on it lost its contrast).
draw_gel_bead :: (cx: float, cy: float, r: float, top: Color, bottom: Color, edge: Color, glow := 1.0) {
    S := ui_scale();
    draw_shape(.ROUND_RECT, .{cx - r, cy - r + 1 * S, 2 * r, 2 * r}, .{fill = rgb(0x000000, 0.2), radius = r, softness = 1.5 * S});
    draw_rect(.{cx - r, cy - r, 2 * r, 2 * r}, top, r, fill_bottom = bottom, border = 1 * S, border_color = edge);
    draw_shape(.ELLIPSE, .{cx - r * 0.7, cy + r * 0.05, r * 1.4, r * 0.8}, .{fill = rgb(0xFFFFFF, 0.3 * glow), softness = r * 0.35});
    cap := Rect.{cx - r * 0.6, cy - r + max(1.2 * S, r * 0.1), r * 1.2, r * 0.7};
    draw_rect(cap, rgb(0xFFFFFF, 0.7 * glow), cap.h / 2, fill_bottom = rgb(0xFFFFFF, 0.05));
}

// Aqua's spinner: twelve spokes, the darkest one going round.
draw_spinner :: (cx: float, cy: float, r: float, color: Color) {
    S := ui_scale();
    turn := ifx reduced_motion then 0.0 else ui.time * 1.1;
    for k: 0..11 {
        a := k * TAU / 12;
        age := fraction(turn - k / 12.0);   // 0 = the leading spoke
        len := r * 0.55;
        mid := r - len / 2;
        draw_shape(.ROUND_RECT, .{cx + cos(a) * mid - len / 2, cy + sin(a) * mid - 1 * S, len, 2 * S},
                   .{fill = with_alpha(color, 0.15 + 0.85 * (1 - age)), radius = 1 * S, rotation = a});
    }
}

// Aqua's progress bar: a sunken pill with a blue gel bar in it, its
// diagonal stripes moving. Returns the height used.
draw_aqua_progress :: (r: Rect, progress: float) -> float {
    S := ui_scale();
    radius := r.h / 2;
    draw_rect(r, rgb(0xD2DDE7), radius, fill_bottom = rgb(0xF5F9FC), border = 1 * S, border_color = rgb(0x8EA2B4));
    draw_rect(.{r.x + 3 * S, r.y + 1.5 * S, r.w - 6 * S, r.h * 0.35}, rgb(0x5A7086, 0.16), r.h * 0.17, fill_bottom = rgb(0x5A7086, 0));
    fill := Rect.{r.x, r.y, max(r.h, r.w * clamp(progress, 0, 1)), r.h};
    draw_shape(.STRIPES, fill, .{fill = rgb(0x2F8ADB), fill_bottom = rgb(0x9CD4FA), border_color = rgb(0xFFFFFF, 0.32),
                                 radius = radius, p1 = 16 * S, p2 = ifx reduced_motion then 0.0 else 1.0});
    gloss := Rect.{fill.x + radius * 0.5, fill.y + 1.5 * S, fill.w - radius, r.h * 0.44};
    if gloss.w > 2 * S  draw_rect(gloss, rgb(0xFFFFFF, 0.75), gloss.h / 2, fill_bottom = rgb(0xFFFFFF, 0.1));
    draw_rect(fill, TRANSPARENT, radius, border = 1 * S, border_color = rgb(0x1F6FB3, 0.85));
    return r.h;
}

// A heartbeat line across `r`, scrolling, on a little dark monitor.
draw_heartbeat :: (r: Rect) {
    S := ui_scale();
    draw_field(r, rgb(0x0D2633));
    inner := inset(r, 2 * S);
    {
        push_clip(inner);
        step := 14 * S;
        x := inner.x + step;
        while x < inner.x + inner.w { draw_rect(.{x, inner.y, 1 * S, inner.h}, rgb(0x7DE8FF, 0.10)); x += step; }
        y := inner.y + step / 2;
        while y < inner.y + inner.h { draw_rect(.{inner.x, y, inner.w, 1 * S}, rgb(0x7DE8FF, 0.10)); y += step; }
        draw_shape(.SCANLINES, inner, .{fill = TRANSPARENT, border_color = rgb(0x000000, 0.25), p1 = 3 * S});
    }
    trace := inset(r, 10 * S);
    t := ifx reduced_motion then 0.0 else ui.time;
    beat :: (u: float) -> float {
        // One beat per unit: flat, a small bump, the spike, a dip, flat.
        x := fraction(u);
        if x < 0.30  return 0;
        if x < 0.38  return sin((x - 0.30) / 0.08 * PI) * 0.12;
        if x < 0.44  return 0;
        if x < 0.47  return -(x - 0.44) / 0.03 * 0.18;
        if x < 0.51  return -0.18 + (x - 0.47) / 0.04 * 1.18;
        if x < 0.55  return 1.0 - (x - 0.51) / 0.04 * 1.35;
        if x < 0.59  return -0.35 + (x - 0.55) / 0.04 * 0.35;
        if x < 0.70  return 0;
        if x < 0.82  return sin((x - 0.70) / 0.12 * PI) * 0.18;
        return 0;
    }
    beats := 2.6;   // across the width
    mid := trace.y + trace.h * 0.62;
    amp := trace.h * 0.55;
    steps := 90;
    prev_x, prev_y: float;
    for k: 0..steps {
        f := cast(float) k / steps;
        x := trace.x + f * trace.w;
        y := mid - beat(f * beats - t * 1.1) * amp;
        if k > 0 {
            dx := x - prev_x;
            dy := y - prev_y;
            len := sqrt(dx * dx + dy * dy);
            fade := smoothstep(0.0, 0.12, f) * (1 - smoothstep(0.88, 1.0, f));
            seg := Rect.{(prev_x + x) / 2 - len / 2 - 0.5 * S, (prev_y + y) / 2 - 1.3 * S, len + 1 * S, 2.6 * S};
            draw_shape(.ROUND_RECT, seg, .{fill = with_alpha(Desk.heart, 0.95 * fade), radius = 1.3 * S, rotation = atan2(dy, dx)});
            glow := inset(seg, -3 * S);
            draw_shape(.ROUND_RECT, glow, .{fill = with_alpha(Desk.heart, 0.18 * fade), radius = 4 * S, softness = 4 * S, rotation = atan2(dy, dx)});
        }
        prev_x = x;
        prev_y = y;
    }
}

// A small heading in the windows' blue, letter-spaced, with an etched line
// after it to `right` (Windows 95's group boxes).
desk_heading :: (text: string, x: float, y: float, right: float = -1) {
    S := ui_scale();
    style := Text_Style.{font = .HEAVY, size = 11.5 * S, color = Desk.aqua_dark, tracking = 1.6 * S};
    w := draw_text(text, x, y, style);
    if right > x + w + 20 * S  draw_etched(x + w + 10 * S, right, y + text_line_height(style) / 2);
}

draw_etched :: (x0: float, x1: float, y: float) {
    S := ui_scale();
    line := max(1.0, floor(S));
    draw_rect(.{x0, y, x1 - x0, line}, rgb(0xB4C1CD));
    draw_rect(.{x0, y + line, x1 - x0, line}, rgb(0xFFFFFF));
}


// --- A scrollbar (Windows 95's: arrows, the dotted track, the thumb) ---

draw_v_scrollbar :: (sb: Rect, scroll: *float, grab: *float, total: float, page: float, step: float, salt: u64) {
    S := ui_scale();
    line_px := max(1.0, floor(S));
    sb_w := sb.w;
    up := Rect.{sb.x, sb.y, sb_w, sb_w};
    down := Rect.{sb.x, sb.y + sb.h - sb_w, sb_w, sb_w};
    track := Rect.{sb.x, sb.y + sb_w, sb_w, sb.h - 2 * sb_w};
    max_scroll := max(0.0, total - page);
    draw_shape(.CHECKER, track, .{fill = rgb(0xFFFFFF), fill_bottom = rgb(0xD6DEE5), p1 = line_px});
    for arrow: 0..1 {
        r := ifx arrow then down else up;
        clicked, a := interact(hash_id(ifx arrow then "down" else "up", salt), r, focusable = false);
        if clicked  scroll.* += (ifx arrow then 1.0 else -1.0) * step;
        pressed := a.press.value > 0.5;
        draw_bevel(r, sunken = pressed);
        g := r.w * 0.22;
        cx, cy := rect_center(r);
        draw_shape(.TRIANGLE, .{cx - g + (ifx pressed then line_px else 0.0), cy - g * 0.6, 2 * g, 1.2 * g}, .{fill = Desk.ink, rotation = ifx arrow then 0.0 else PI});
    }
    if max_scroll > 0 {
        th := max(18 * S, track.h * page / total);
        id := hash_id("thumb", salt);
        scroll.* = clamp(scroll.*, 0, max_scroll);
        ty := track.y + (track.h - th) * scroll.* / max_scroll;
        thumb := Rect.{track.x, ty, sb_w, th};
        interact(id, thumb, focusable = false);
        if ui.active_id == id && input.mouse_down {
            if input.mouse_pressed  grab.* = input.mouse_y - ty;
            else scroll.* = (input.mouse_y - grab.* - track.y) / max(track.h - th, 1) * max_scroll;
        }
        draw_bevel(thumb);
    }
    scroll.* = clamp(scroll.*, 0, max_scroll);
}

// --- Form controls (property sheets and dialogs) ---

// A checkbox and its label. Returns true when clicked (the value flipped).
desk_checkbox :: (x: float, y: float, w: float, label: string, value: *bool, salt: u64, enabled := true) -> bool {
    S := ui_scale();
    r := Rect.{x, y, w, 24 * S};
    clicked, _ := interact(hash_id(label, salt), ifx enabled then r else Rect.{}, focusable = false);
    if clicked  value.* = !value.*;
    box := Rect.{r.x, r.y + 4 * S, 15 * S, 15 * S};
    draw_field(box, ifx enabled then rgb(0xFFFFFF) else Desk.face);
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = ifx enabled then Desk.ink else Desk.ink_dim};
    if value.*  draw_shape(.CHECK, inset(box, 2.5 * S), .{fill = style.color, p1 = 1.2 * S});
    draw_text(label, r.x + 22 * S, r.y + 3 * S, style);
    return clicked;
}

// A radio button and its label. Returns true when clicked.
desk_radio :: (x: float, y: float, w: float, label: string, selected: bool, salt: u64) -> bool {
    S := ui_scale();
    r := Rect.{x, y, w, 24 * S};
    clicked, _ := interact(hash_id(label, salt), r, focusable = false);
    cx, cy := r.x + 7.5 * S, r.y + 11.5 * S;
    draw_circle(cx, cy, 7.5 * S, rgb(0xFFFFFF), border = 1 * S, border_color = Desk.shade);
    if selected  draw_circle(cx, cy, 3.2 * S, Desk.ink);
    draw_text(label, r.x + 22 * S, r.y + 3 * S, Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink});
    return clicked;
}

// A drop-down list, as Aqua's pop-up button: the current choice on a white
// gel with a blue cap of up/down arrows. A click (or Enter/Space when it
// has the focus) opens the choices as a menu under it, the current one
// checked; the menu takes the arrows, Enter and Esc. `choices` must
// outlive the frame (constant strings). Returns the choice picked, on the
// frame after it's picked, or -1.
desk_dropdown :: (r: Rect, choices: [] string, current: s64, id: u64, enabled := true) -> s64 {
    S := ui_scale();
    picked := -1;
    if dropdown.picked_id == id { picked = dropdown.picked; dropdown.picked_id = 0; }
    open := menu.open && menu.ctx == .DROPDOWN && dropdown.id == id;
    clicked, a := interact(id, ifx enabled then r else Rect.{}, focusable = enabled);
    if dropdown_open_for_shot == id && desk_interactive() { clicked = true; dropdown_open_for_shot = 0; }
    if clicked && !open && choices.count {
        dropdown.id = id;
        dropdown.box = r;
        dropdown.choices = choices;
        dropdown.current = current;
        menu_open(.DROPDOWN, 0, r.x, r.y + r.h);
        menu.levels[0].hot = current;
        menu.levels[0].hot_since = ui.time + 100;
        open = true;
    }

    radius := 5 * S;
    if enabled  draw_shadow(r, radius, 3 * S, rgb(0x1A3A50, 0.16), 1 * S);
    draw_gel(r, radius, ifx enabled then rgb(0xFFFFFF) else rgb(0xEEF1F4), ifx enabled then rgb(0xDDE5EC) else rgb(0xE6EBF0),
             ifx enabled then rgb(0x7F93A6) else rgb(0xB5C2CE));
    if enabled && a.hover.value > 0.01 && !open  draw_rect(r, rgb(0x2C8FD6, 0.08 * a.hover.value), radius);
    cap_w := 22 * S;
    cap := Rect.{r.x + r.w - cap_w, r.y, cap_w, r.h};
    if enabled {
        push_clip(cap);
        draw_gel(r, radius, rgb(0x2F8ADB), rgb(0x9CD4FA), rgb(0x1F6FB3));
    }
    arrow := ifx enabled then rgb(0xFFFFFF) else rgb(0x9AA8B6);
    g := 3.5 * S;
    cx, cy := cap.x + cap.w / 2, cap.y + cap.h / 2;
    draw_shape(.TRIANGLE, .{cx - g, cy - 2 * g - 1 * S, 2 * g, 1.6 * g}, .{fill = arrow, rotation = PI});
    draw_shape(.TRIANGLE, .{cx - g, cy + 1 * S + 0.4 * g, 2 * g, 1.6 * g}, .{fill = arrow});
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = ifx enabled then Desk.ink else Desk.ink_dim};
    if current >= 0 && current < choices.count {
        label := ellipsize_middle(choices[current], r.w - cap_w - 18 * S, style);
        draw_text(label, r.x + 10 * S, r.y + (r.h - text_line_height(style)) / 2, style);
    }
    if a.focus.value > 0.01 {
        ring := inset(.{r.x, r.y, r.w - cap_w, r.h}, 3 * S);
        draw_shape(.DASHED, ring, .{fill = TRANSPARENT, border = 1.2 * S, border_color = rgb(0x1C2A3A, a.focus.value), radius = 3 * S, p1 = 3 * S});
    }
    return picked;
}

dropdown_open_for_shot: u64;   // screenshots (--hover crt): opens that drop-down

// A trackbar (Windows 95's slider): a groove and a pointer, from lo to hi.
// Returns true while it's being changed; a disabled one is drawn dimmed.
desk_trackbar :: (r: Rect, value: *float, lo: float, hi: float, salt: u64, ticks := 7, enabled := true) -> bool {
    S := ui_scale();
    id := hash_id("track", salt);
    interact(id, ifx enabled then r else Rect.{}, focusable = false);
    groove := Rect.{r.x + 6 * S, r.y + r.h / 2 - 2 * S, r.w - 12 * S, 4 * S};
    draw_bevel(groove, sunken = true, face = rgb(0xFFFFFF));
    for k: 0..ticks - 1 {
        tx := groove.x + groove.w * k / max(ticks - 1, 1);
        draw_rect(.{tx, r.y + r.h - 5 * S, max(1.0, floor(S)), 5 * S}, ifx enabled then Desk.ink_soft else Desk.ink_dim);
    }
    changing := enabled && ui.active_id == id && input.mouse_down;
    if changing  value.* = lo + clamp((input.mouse_x - groove.x) / groove.w, 0, 1) * (hi - lo);
    t := clamp((value.* - lo) / (hi - lo), 0, 1);
    px := groove.x + groove.w * t;
    thumb := Rect.{px - 6 * S, r.y + 2 * S, 12 * S, r.h - 10 * S};
    draw_bevel(thumb, face = ifx enabled then Desk.face else rgb(0xE6EBF0));
    return changing;
}

// A property sheet's page and its tabs; the current one is in front.
// Returns the page's rect (inside its border).
desk_property_sheet :: (body: Rect, tabs: [] string, current: *s32, salt: u64) -> Rect {
    S := ui_scale();
    page := Rect.{body.x + 8 * S, body.y + 30 * S, body.w - 16 * S, body.h - 80 * S};
    draw_bevel(page);
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    x := page.x;
    front: Rect;
    for label, i: tabs {
        tw := text_width(label, style) + 24 * S;
        tab := Rect.{x, page.y - 24 * S, tw, 26 * S};
        if i == current.*  front = tab;
        else {
            back := Rect.{tab.x, tab.y + 3 * S, tab.w, tab.h - 3 * S};
            draw_bevel(back);
            clicked, _ := interact(hash_id(label, salt), back, focusable = false);
            if clicked  current.* = cast(s32) i;
            draw_label_centered(label, .{back.x, back.y, back.w, back.h - 3 * S}, style);
        }
        x += tw - 1 * S;
    }
    if front.w > 0 {
        draw_bevel(.{front.x - 2 * S, front.y - 2 * S, front.w + 4 * S, front.h + 2 * S});
        draw_rect(.{front.x - 1 * S, page.y - 1 * S, front.w + 2 * S, 3 * S}, Desk.face);
        draw_label_centered(tabs[current.*], .{front.x, front.y - 2 * S, front.w, front.h}, style);
    }
    return page;
}

// OK, Cancel and Apply at a sheet's bottom right. Returns which was pressed.
Sheet_Button :: enum u8 { NONE; OK; CANCEL; APPLY; }
desk_sheet_buttons :: (body: Rect, changed: bool, salt: string) -> Sheet_Button {
    S := ui_scale();
    bw := 84 * S;
    bx := body.x + body.w - 3 * (bw + 8 * S);
    by := body.y + body.h - 40 * S;
    if button("OK", .{bx, by, bw, 28 * S}, .GEL_SMALL, salt)  return .OK;
    if button("Cancel", .{bx + bw + 8 * S, by, bw, 28 * S}, .GEL_SMALL, salt)  return .CANCEL;
    if button("Apply", .{bx + 2 * (bw + 8 * S), by, bw, 28 * S}, .GEL_SMALL, salt, enabled = changed)  return .APPLY;
    return .NONE;
}

// A single-line text field (the dialogs' boxes). Returns Enter/Esc.
desk_text_field :: (e: *Text_Edit, r: Rect, focused: bool) -> Te_Keys_Result {
    S := ui_scale();
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    draw_field(r, rgb(0xFFFFFF));
    lh := text_line_height(style);
    lines := te_layout(e, 10000 * S, style);
    oy := r.y + (r.h - lh) / 2;
    if input.mouse_pressed && contains(r, input.mouse_x, input.mouse_y) && !ui.blocked  focused = true;
    te_mouse(e, r, lines, r.x + 6 * S, oy, lh, style);
    result: Te_Keys_Result;
    if focused  result = te_keys(e, 10000 * S, style);
    push_clip(inset(r, 2 * S));
    te_draw(e, te_layout(e, 10000 * S, style), r.x + 6 * S, oy, lh, style, r, focused);
    return result;
}

// Draw a paragraph and advance the next row past its last line.
desk_paragraph :: (x: float, y: *float, width: float, style: Text_Style, text: string) {
    height := text_line_height(style);
    for line: wrap_text(text, width, style) {
        draw_text(line, x, y.*, style);
        y.* += height;
    }
}

// --- Toolbars ---

Toolbar :: struct {
    bar: Rect;
    x: float;
    salt: u64;
}

begin_toolbar :: (bar: Rect, salt: u64) -> Toolbar {
    S := ui_scale();
    draw_etched(bar.x, bar.x + bar.w, bar.y + bar.h - 2 * max(1.0, floor(S)));
    return .{bar, bar.x + 4 * S, salt};
}

toolbar_slot :: (tools: *Toolbar, width: float) -> Rect {
    S := ui_scale();
    r := Rect.{tools.x, tools.bar.y + 3 * S, width, tools.bar.h - 8 * S};
    tools.x += width + 2 * S;
    return r;
}

toolbar_item :: (tools: *Toolbar, label: string, icon: Icon_Kind, enabled: bool, selected := false) -> bool {
    r := toolbar_slot(tools, toolbar_button_width(label));
    if selected  draw_bevel(r, sunken = true, face = rgb(0xF4F7FA));
    return toolbar_button(r, label, icon, enabled, hash_id(label, tools.salt));
}

// A toolbar button, flat as Windows 95's: raised when the mouse is over
// it, pressed in when clicked, grey when it can't be used.
toolbar_press :: (r: Rect, id: u64, enabled: bool) -> bool, float {
    clicked, a := interact(id, ifx enabled then r else Rect.{}, focusable = false);
    down := enabled && a.press.value > 0.5;
    if down  draw_bevel(r, sunken = true);
    else if enabled && a.hover.value > 0.3  draw_bevel(r);
    return enabled && clicked, ifx down then ui_scale() else 0.0;
}

toolbar_button :: (r: Rect, label: string, icon: Icon_Kind, enabled: bool, id: u64) -> bool {
    S := ui_scale();
    clicked, push := toolbar_press(r, id, enabled);
    old := global_alpha;
    if !enabled  global_alpha *= 0.4;
    draw_icon_glyph(icon, r.x + 15 * S + push, r.y + (r.h - 18 * S) / 2 + push, 18 * S);
    global_alpha = old;
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = ifx enabled then Desk.ink else Desk.ink_dim};
    draw_text(label, r.x + 29 * S + push, r.y + (r.h - text_line_height(style)) / 2 + push, style);
    return clicked;
}

toolbar_button_width :: (label: string) -> float {
    S := ui_scale();
    return text_width(label, Text_Style.{font = .BOLD, size = 12.5 * S}) + 38 * S;
}

// --- Labels with a mnemonic: "&File" is File with the F underlined (Alt+F) ---

// The label without its &, and the mnemonic letter (lower case; 0 if none).
mnemonic_split :: (label: string) -> string, u8 {
    i := find_index_from_left(label, #char "&");
    if i < 0 || i + 1 >= label.count  return label, 0;
    shown := tprint("%1%2", slice(label, 0, i), slice(label, i + 1, label.count - i - 1));
    c := label[i + 1];
    if c >= #char "A" && c <= #char "Z"  c += 32;
    return shown, c;
}

// Draws it with the mnemonic underlined. Returns the width.
draw_mnemonic :: (label: string, x: float, y: float, style: Text_Style, underline := true) -> float {
    S := ui_scale();
    i := find_index_from_left(label, #char "&");
    shown, _ := mnemonic_split(label);
    w := draw_text(shown, x, y, style);
    if underline && i >= 0 && i + 1 < label.count {
        before := text_width(slice(shown, 0, i), style);
        letter := text_width(slice(shown, i, 1), style);
        draw_rect(.{x + before, y + text_line_height(style) - 2 * S, letter, max(1.0, floor(S))}, style.color);
    }
    return w;
}
