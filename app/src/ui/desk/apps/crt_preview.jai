// The Live Preview: Game Properties' companion (companion.jai) beside its
// CRT settings tab. It shows a picture through the game's own CRT pipeline
// (native/src/render/crt_d3d11.jai), run on the launcher's device into a
// texture every frame, with the TV and the settings being edited (before
// Apply). docs/native-app.md "Live Preview".
//
// Pictures: a scene (a date background from the Image Viewer's library, or
// a painted sky when it hasn't been made, under a dialogue box) and a test
// card. Sizes: fit to the window, or a part of the picture at the size the
// game's window shows it, or full screen, dragged to look around: the
// phosphor mask only shows from 900 lines (crt_present), as in the game.

Crt_Preview :: struct {
    source:   s32;               // CRT_PREVIEW_SOURCES
    size:     s32;               // CRT_PREVIEW_SIZES
    pan_x:    float = 0.5;       // a close-up: the middle of what's seen, 0..1 of the screen
    pan_y:    float = 0.74;      // (the dialogue box)
    grab_x, grab_y, grab_pan_x, grab_pan_y: float;
    target:   s32;               // the screen through the CRT (renderer_create_target)
    target_w, target_h: s64;
    frames:   u64;               // the source "frames" (the afterglow, dot crawl and snow move on)
}

CRT_PREVIEW_SOURCES :: string.["Scene", "Test card"];
CRT_PREVIEW_SIZES   :: string.["Fit", "Game window", "Full screen"];
PREVIEW_W :: 320;
PREVIEW_H :: 240;

crt_preview_free :: (w: *Desk_Win) {
    if w.preview.target  renderer_free_image(w.preview.target);
    w.preview.target = 0;
}

// The pictures, made once (on the device; their pixels are kept, so a lost
// device gets them back).
preview_sources: [CRT_PREVIEW_SOURCES.count] s32;
preview_crt_failed: bool;

draw_crt_preview :: (w: *Desk_Win, body: Rect, active: bool) {
    S := ui_scale();
    p := *w.preview;
    owner := desk_owner(w);
    if !owner { draw_text("No settings to show.", body.x + 12 * S, body.y + 12 * S, Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft}); return; }
    tv := clamp(owner.crt, 0, CRT_LOOKS.count - 1);
    look := *game_panel.looks[tv];
    salt := hash_id(tprint("preview%", w.id));
    style := Text_Style.{font = .BOLD, size = 12.5 * S, color = Desk.ink};
    soft := Text_Style.{font = .BOLD, size = 12 * S, color = Desk.ink_soft};

    // The toolbar: which picture, at what size.
    x := body.x + 10 * S;
    y := body.y + 8 * S;
    draw_text("Picture", x, y + 6 * S, style);
    x += text_width("Picture", style) + 8 * S;
    got := desk_dropdown(.{x, y, 112 * S, 26 * S}, CRT_PREVIEW_SOURCES, p.source, hash_id("src", salt));
    if got >= 0  p.source = cast(s32) got;
    size_w := 128 * S;
    sx := body.x + body.w - 10 * S - size_w;
    draw_text("Size", sx - text_width("Size", style) - 8 * S, y + 6 * S, style);
    got = desk_dropdown(.{sx, y, size_w, 26 * S}, CRT_PREVIEW_SIZES, p.size, hash_id("size", salt));
    if got >= 0  p.size = cast(s32) got;
    y += 36 * S;

    // The screen: black, as a TV off is; the caption under it.
    caption_h := 2 * text_line_height(soft) + 12 * S;
    screen := Rect.{body.x + 8 * S, y, body.w - 16 * S, body.y + body.h - 8 * S - caption_h - y};
    draw_bevel(screen, sunken = true, face = rgb(0x000000));
    view := inset(screen, 2 * S);
    vx, vy := floor(view.x), floor(view.y);
    vw, vh := cast(s64) view.w, cast(s64) view.h;
    view = .{vx, vy, cast(float) vw, cast(float) vh};

    // The size the screen is drawn at: the view, or the game's.
    dw, dh := vw, vh;
    if p.size == 1  dw, dh = preview_game_window_size();
    if p.size == 2  dw, dh = preview_monitor_size();
    closeup := p.size != 0;

    // A close-up is dragged around.
    if closeup {
        id := hash_id("pan", salt);
        interact(id, view, focusable = false);
        if ui.active_id == id && input.mouse_down {
            if input.mouse_pressed { p.grab_x, p.grab_y = input.mouse_x, input.mouse_y; p.grab_pan_x, p.grab_pan_y = p.pan_x, p.pan_y; }
            else {
                p.pan_x = p.grab_pan_x - (input.mouse_x - p.grab_x) / dw;
                p.pan_y = p.grab_pan_y - (input.mouse_y - p.grab_y) / dh;
            }
        }
        if contains(view, input.mouse_x, input.mouse_y) && !ui.blocked  ui.cursor = .HAND;
        half_x := 0.5 * min(1.0, cast(float) vw / dw);
        half_y := 0.5 * min(1.0, cast(float) vh / dh);
        p.pan_x = clamp(p.pan_x, half_x, 1 - half_x);
        p.pan_y = clamp(p.pan_y, half_y, 1 - half_y);
    }
    // What part of the drawn screen is seen (in its pixels).
    seen_w := min(vw, dw);
    seen_h := min(vh, dh);
    sx0 := ifx closeup then clamp(cast(s64) (p.pan_x * dw - seen_w / 2.0), 0, dw - seen_w) else 0;
    sy0 := ifx closeup then clamp(cast(s64) (p.pan_y * dh - seen_h / 2.0), 0, dh - seen_h) else 0;
    shown := Rect.{vx + (vw - seen_w) / 2, vy + (vh - seen_h) / 2, cast(float) seen_w, cast(float) seen_h};

    src := preview_source(p.source);
    dev, ctx := renderer_device();
    message := "";
    if !dev || !src  message = "Starting...";
    else if tv == 0 {
        // No TV: the picture as it is, its pixels as squares (the game's Off).
        pic := fit_4_3(cast(float) dw, cast(float) dh);
        u0 := (sx0 - pic.x) / pic.w; v0 := (sy0 - pic.y) / pic.h;
        u1 := (sx0 + seen_w - pic.x) / pic.w; v1 := (sy0 + seen_h - pic.y) / pic.h;
        // Only the part of the view the picture covers (the rest stays black).
        cu0, cv0, cu1, cv1 := max(u0, 0.0), max(v0, 0.0), min(u1, 1.0), min(v1, 1.0);
        if cu1 > cu0 && cv1 > cv0 {
            r := Rect.{shown.x + (cu0 - u0) / (u1 - u0) * shown.w, shown.y + (cv0 - v0) / (v1 - v0) * shown.h, 0, 0};
            r.w = (cu1 - cu0) / (u1 - u0) * shown.w;
            r.h = (cv1 - cv0) / (v1 - v0) * shown.h;
            draw_image(r, src, float32.[cu0, cv0, cu1, cv1]);
        }
    } else {
        #if OS == .WINDOWS {
            if crt_device() != dev && !preview_crt_failed {
                crt_release();
                if !crt_init(dev, ctx)  preview_crt_failed = true;
            }
            if preview_crt_failed  message = "The CRT display isn't available on this graphics card.";
            else {
                if p.target && (p.target_w != dw || p.target_h != dh) { renderer_free_image(p.target); p.target = 0; }
                if !p.target { p.target = renderer_create_target(dw, dh); p.target_w, p.target_h = dw, dh; }
                rtv := renderer_target_view(p.target);
                source_view := renderer_image_view(src);
                if rtv && source_view {
                    black := float.[0, 0, 0, 1];
                    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, *black);
                    p.frames += 1;
                    // The panel's white and curve, as they'd be after Apply.
                    serial := look_serial(look) ^ (cast(u64) game_panel.white << 40) ^ ((ifx game_panel.curvature then cast(u64) 1 else 0) << 48);
                    crt_present(source_view, PREVIEW_W, PREVIEW_H, PREVIEW_W, p.frames, look, tv, serial,
                                game_panel.curvature, crt_white_kelvin_for(game_panel.white, look), rtv, dw, dh);
                    uv := float32.[cast(float) sx0 / dw, cast(float) sy0 / dh, cast(float) (sx0 + seen_w) / dw, cast(float) (sy0 + seen_h) / dh];
                    draw_image(shown, p.target, uv);   // one pixel for one: never filtered
                } else message = "Starting...";
            }
        } else #if OS == .LINUX {
            // Vulkan: the passes in their own command buffer on the UI's
            // queue, submitted before the frame that shows the target.
            if crt_device() != dev && !preview_crt_failed {
                crt_release();
                if !crt_init()  preview_crt_failed = true;
            }
            if preview_crt_failed  message = "The CRT display isn't available on this graphics card.";
            else {
                if p.target && (p.target_w != dw || p.target_h != dh) { renderer_free_image(p.target); p.target = 0; }
                if !p.target { p.target = renderer_create_target(dw, dh); p.target_w, p.target_h = dw, dh; }
                target := renderer_target_view(p.target);
                source := renderer_image_view(src);
                cmd: VkCommandBuffer;
                if target && source  cmd = vk_async_begin(*preview_commands);
                if cmd {
                    p.frames += 1;
                    serial := look_serial(look) ^ (cast(u64) game_panel.white << 40) ^ ((ifx game_panel.curvature then cast(u64) 1 else 0) << 48);
                    vk_transition(cmd, source, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
                    vk_transition(cmd, target, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
                    crt_present(source, PREVIEW_W, PREVIEW_H, PREVIEW_W, p.frames, look, tv, serial,
                                game_panel.curvature, crt_white_kelvin_for(game_panel.white, look), cmd, target.view, target.format, dw, dh);
                    vk_transition(cmd, target, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
                    vk_async_submit(*preview_commands, cmd);
                    uv := float32.[cast(float) sx0 / dw, cast(float) sy0 / dh, cast(float) (sx0 + seen_w) / dw, cast(float) (sy0 + seen_h) / dh];
                    draw_image(shown, p.target, uv);   // one pixel for one: never filtered
                } else message = "Starting...";
            }
        } else {
            // Metal: the passes in their own command buffer on the UI's
            // queue, so they run before the frame that shows the target.
            if crt_device() != dev && !preview_crt_failed {
                crt_release();
                if !crt_init(dev)  preview_crt_failed = true;
            }
            if preview_crt_failed  message = "The CRT display isn't available on this graphics card.";
            else {
                if p.target && (p.target_w != dw || p.target_h != dh) { renderer_free_image(p.target); p.target = 0; }
                if !p.target { p.target = renderer_create_target(dw, dh); p.target_w, p.target_h = dw, dh; }
                target := renderer_target_view(p.target);
                source_view := renderer_image_view(src);
                if target && source_view {
                    p.frames += 1;
                    serial := look_serial(look) ^ (cast(u64) game_panel.white << 40) ^ ((ifx game_panel.curvature then cast(u64) 1 else 0) << 48);
                    command_buffer := objc_msg(ctx, "commandBuffer", *void);
                    crt_present(source_view, PREVIEW_W, PREVIEW_H, PREVIEW_W, p.frames, look, tv, serial,
                                game_panel.curvature, crt_white_kelvin_for(game_panel.white, look), command_buffer, target, dw, dh, dest_rgba = true);
                    objc_send(command_buffer, "commit");
                    uv := float32.[cast(float) sx0 / dw, cast(float) sy0 / dh, cast(float) (sx0 + seen_w) / dw, cast(float) (sy0 + seen_h) / dh];
                    draw_image(shown, p.target, uv);   // one pixel for one: never filtered
                } else message = "Starting...";
            }
        }
    }
    if message.count  draw_text_centered(message, view.x + view.w / 2, view.y + view.h / 2 - 8 * S, Text_Style.{font = .BOLD, size = 12 * S, color = rgb(0xC9D3DD)});

    // The caption: what's shown, and how.
    cy := screen.y + screen.h + 6 * S;
    title := CRT_PRESET_TITLES[tv];
    def := crt_default_look(tv);
    if tv != 0 && crt_look_differs(look, *def)  title = tprint("%, adjusted", title);
    if !companion_applied(owner)  title = tprint("% (not applied yet)", title);
    draw_text(ellipsize_middle(title, body.w - 20 * S, style), body.x + 10 * S, cy, style);
    cy += text_line_height(style) + 2 * S;
    how := "";
    if p.size == 0 {
        how = ifx vh < 900 && tv != 0 then "Fitted: too small for the mask (try Game window)." else "Fitted to this window.";
    } else {
        how = tprint("Actual size, % (%x%): drag to look around.", ifx p.size == 1 then "game window" else "full screen", dw, dh);
    }
    draw_text(ellipsize_middle(how, body.w - 20 * S, soft), body.x + 10 * S, cy, soft);
}

// The Game panel's TV and settings are what the game would get (nothing
// left to Apply).
companion_applied :: (owner: *Desk_Win) -> bool {
    if owner.crt != nat.crt  return false;
    for crt_looks  if crt_look_differs(*game_panel.looks[it_index], *it)  return false;
    return true;
}

// Changes whenever a setting of the look does (the CRT passes run again).
look_serial :: (look: *Crt_Look) -> u64 {
    h: u64 = 14695981039346656037;
    for k: CRT_KNOBS {
        v := crt_knob_get(look, k);
        bits := (cast(*u32) *v).*;
        h = (h ^ bits) * 1099511628211;
    }
    return h;
}

// A 4:3 picture letterboxed in w x h (as crt_present and the game place it).
fit_4_3 :: (w: float, h: float) -> Rect {
    pw := w; ph := w * 3 / 4;
    if ph > h { ph = h; pw = h * 4 / 3; }
    return .{(w - pw) / 2, (h - ph) / 2, pw, ph};
}

// The game's window as it opens (game_window.jai): three times the
// PlayStation's height at the screen's DPI, at most 90% of the work area.
preview_game_window_size :: () -> s64, s64 {
    ch := 720 * cast(s64) window_dpi / 96;
    _, _, work_h := monitor_size();
    if work_h > 0 && ch > work_h * 9 / 10  ch = work_h * 9 / 10;
    return ch * 4 / 3, ch;
}

preview_monitor_size :: () -> s64, s64 {
    w, h := monitor_size();
    if w > 0 && h > 0  return w, h;
    return 1920, 1080;
}

#if OS == .LINUX  preview_commands: Vk_Async;   // the CRT passes' command buffers

// --- The pictures (320 x 240, the game's screen) ---

preview_source :: (index: s32) -> s32 {
    i := clamp(index, 0, preview_sources.count - 1);
    if preview_sources[i]  return preview_sources[i];
    dev := renderer_device();
    if !dev  return 0;
    preview_sources[i] = ifx i == 0 then make_scene_picture() else make_test_card();
    return preview_sources[i];
}

// Draws with the UI's own drawing into a 320 x 240 picture (offscreen):
// offscreen_begin, the drawing, offscreen_end.
Offscreen :: struct { list: [..] Instance; clip: Rect; alpha: float; }

offscreen_begin :: () -> Offscreen {
    saved := Offscreen.{draw_list, clip_rect, global_alpha};
    fresh: [..] Instance;
    draw_list = fresh;
    clip_rect = NO_CLIP;
    global_alpha = 1;
    return saved;
}

offscreen_end :: (saved: Offscreen) -> s32 {
    pixels := renderer_capture(PREVIEW_W, PREVIEW_H, draw_list, rgb(0x000000), 0);
    array_free(draw_list);
    draw_list = saved.list;
    clip_rect = saved.clip;
    global_alpha = saved.alpha;
    if !pixels.count  return 0;
    defer array_free(pixels);
    for i: 0..PREVIEW_W * PREVIEW_H - 1 {   // BGRA to RGBA, opaque
        px := pixels.data + i * 4;
        b := px[0]; px[0] = px[2]; px[2] = b; px[3] = 255;
    }
    return renderer_create_image(PREVIEW_W, PREVIEW_H, pixels.data);
}

// A date's background (or a painted sky) over the game's dialogue box.
make_scene_picture :: () -> s32 {
    background: s32;
    if !pictures.lib.loaded  picture_library_load(*pictures.lib);
    pick: *Picture_Entry;
    for * pictures.lib.entries  if it.category == "Dates" && it.w == 320 && it.h == 160 {
        if !pick || it.title == "D_01_54"  pick = it;   // a school path under a cherry tree, else the first
        if it.title == "D_01_54"  break;
    }
    if pick {
        data, ok := read_entire_file(path_combine(pictures.lib.folder, pick.file), log_errors = false);
        if ok {
            bw, bh, rgba, error := read_png(cast([] u8) data);
            if !error.count && bw == 320 && bh == 160  background = renderer_create_image(bw, bh, rgba.data);
            array_free(rgba);
            free(data);
        }
    }
    defer if background  renderer_free_image(background);

    saved := offscreen_begin();
    {
        if background  draw_image(.{0, 0, 320, 160}, background);
        else {
            draw_rect(.{0, 0, 320, 112}, rgb(0x6FB8EE), fill_bottom = rgb(0xD8F0FF));
            draw_circle(262, 34, 16, rgb(0xFFF4C4));
            draw_rect(.{0, 112, 320, 48}, rgb(0x7CC45A), fill_bottom = rgb(0x3F8A3A));
            for k: 0..5  draw_circle(24.0 + k * 56, 104, 22, rgb(0xFFC3D8));
        }
        // The dialogue box, as the game draws it under the picture.
        draw_rect(.{0, 160, 320, 80}, rgb(0x0B1640));
        box := Rect.{6, 164, 308, 72};
        draw_rect(box, rgb(0x2448A8), 4, fill_bottom = rgb(0x0E1E5E), border = 1.5, border_color = rgb(0xFFFFFF));
        name := Text_Style.{font = .HEAVY, size = 11, color = rgb(0xFFE36E)};
        text := Text_Style.{font = .BOLD, size = 11, color = rgb(0xFFFFFF)};
        draw_text("Shiori", 14, 168, name);
        draw_text("Good morning! The cherry trees are", 14, 184, text);
        draw_text("in full bloom. Shall we walk together?", 14, 200, text);
        draw_shape(.TRIANGLE, .{296, 222, 8, 6}, .{fill = rgb(0xFFFFFF)});
    }
    return offscreen_end(saved);
}

// Colour bars, a grey ramp, fine stripes and a checkerboard, a circle and
// a grid: what scanlines, the mask, the signal's bandwidth and the
// curvature do.
make_test_card :: () -> s32 {
    saved := offscreen_begin();
    {
        BARS :: u32.[0xBFBFBF, 0xBFBF00, 0x00BFBF, 0x00BF00, 0xBF00BF, 0xBF0000, 0x0000BF];
        bw := 320.0 / BARS.count;
        for BARS  draw_rect(.{it_index * bw, 0, bw + 0.5, 112}, rgb(it));
        REVERSE :: u32.[0x0000BF, 0x131313, 0xBF00BF, 0x131313, 0x00BFBF, 0x131313, 0xBFBFBF];
        for REVERSE  draw_rect(.{it_index * bw, 112, bw + 0.5, 16}, rgb(it));
        // A grey ramp in 16 steps.
        for k: 0..15 { v := cast(u32) (k * 17); draw_rect(.{k * 20.0, 128, 20, 32}, rgb((v << 16) | (v << 8) | v)); }
        // Detail: 1 px and 2 px stripes, a 1 px checkerboard, text.
        draw_rect(.{0, 160, 320, 80}, rgb(0x101010));
        for k: 0..39  draw_rect(.{8 + k * 2.0, 168, 1, 30}, rgb(0xFFFFFF));
        for k: 0..19  draw_rect(.{96 + k * 4.0, 168, 2, 30}, rgb(0xFFFFFF));
        for row: 0..29  for k: 0..39  if (row + k) % 2 == 0  draw_rect(.{184.0 + k, 168.0 + row, 1, 1}, rgb(0xFFFFFF));
        draw_rect(.{232, 168, 80, 30}, rgb(0xE02020));
        draw_rect(.{252, 168, 40, 30}, rgb(0x2040E0));
        text := Text_Style.{font = .BOLD, size = 11, color = rgb(0xFFFFFF)};
        draw_text("TOKIMEKI  320 x 240  The quick brown fox", 8, 210, text);
        // A circle and a grid over everything (straight lines show the bend).
        for k: 1..7   draw_rect(.{k * 40.0, 0, 1, 160}, rgb(0xFFFFFF, 0.55));
        for k: 1..3   draw_rect(.{0, k * 40.0, 320, 1}, rgb(0xFFFFFF, 0.55));
        draw_circle(160, 80, 72, TRANSPARENT, border = 2, border_color = rgb(0xFFFFFF));
    }
    return offscreen_end(saved);
}
