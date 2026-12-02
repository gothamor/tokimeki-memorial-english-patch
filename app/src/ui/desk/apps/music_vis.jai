// The Music Player's visualizations, after Windows Media Player's of the
// early 2000s: shown in the list's place (the deck's Visualizations button,
// or V), and in the mini player's display. The player's thread keeps every
// frame it queues in `music.wave`; each frame here takes the 2048 the
// speakers are playing now (the ring is ahead by what's still queued), runs
// an FFT, and reduces it to bands, a few levels and a beat. The styles draw
// from those with the desktop's shapes. A click on the picture goes to the
// next style; the arrows in its corner go either way.

VIS_STYLES :: string.["Bars", "Sakura Swirl", "Ring", "Waterfall"];

VIS_FFT   :: 2048;
VIS_BANDS :: 40;
VIS_LOW   :: 50.0;      // Hz, the first band's
VIS_HIGH  :: 11000.0;   // the last band's (the game's sound has little above)
VIS_TRAIL :: 7;         // the ring's afterimages
VIS_RING  :: 128;       // points around the ring
VIS_FALL  :: 30;        // the waterfall's rows
LN10 :: 2.302585;
LN2  :: 0.693147;

Music_Vis :: struct {
    bands:      [VIS_BANDS] float;   // 0..1, quick up, slower down
    peaks:      [VIS_BANDS] float;   // the bars' caps
    peak_hold:  [VIS_BANDS] float;   // seconds before a cap falls
    peak_speed: [VIS_BANDS] float;
    bass, mid, treble, level: float;
    bass_avg:   float;
    beat:       float;               // 1 on a kick, fading
    spin:       float;               // the swirl's turn
    hue:        float;               // slowly round the colour wheel, faster when loud
    ring:       [VIS_TRAIL][VIS_RING] float;   // the ring's last shapes (newest at ring_head)
    ring_head:  s64;
    ring_timer: float;
    fall:       [VIS_FALL][VIS_BANDS] float;   // the waterfall's rows (newest at fall_head)
    fall_head:  s64;
    fall_timer: float;
    last_time:  float = -1;
    changed_at: float = -100;        // the style's name shows for a moment after a change
}

music_toggle_visuals :: () {
    music.visuals = !music.visuals;
    if music.visuals  music.vis.changed_at = ui.time;
    files_changed();   // kept in desktop.ini (music_view=)
}

music_vis_step :: (by: s64) {
    n := VIS_STYLES.count;
    music.vis_style = cast(s32) (((music.vis_style + by) % n + n) % n);
    music.vis.changed_at = ui.time;
    files_changed();
}

// Still moving: the app's loop keeps its full rate (app_is_calm).
music_vis_moving :: () -> bool {
    if !music.visuals && !music.mini  return false;
    if !desk_find_kind(.MUSIC)  return false;
    return music_playing() || music.vis.level > 0.002 || music.vis.beat > 0.002 || ui.time - music.vis.changed_at < 3;
}

// Once a frame (the first call does it; later ones in the same frame return).
music_vis_update :: () {
    v := *music.vis;
    if v.last_time == ui.time  return;
    dt := ifx v.last_time < 0 then 1.0 / 60 else clamp(ui.time - v.last_time, 0, 0.1);
    v.last_time = ui.time;

    raw: [VIS_BANDS] float;
    shape: [VIS_RING] float;
    if music_playing() {
        // What's heard now: the ring's newest, less what's still queued.
        newest := music.wave_pos;
        end := clamp(newest - audio_out_queued(), newest - WAVE_SIZE + VIS_FFT, newest);
        sample :: (i: s64) -> float #expand { return cast(float) music.wave[(i % WAVE_SIZE + WAVE_SIZE) % WAVE_SIZE] / 32768.0; }
        re, im: [VIS_FFT] float;
        for i: 0..VIS_FFT - 1 {
            hann := 0.5 - 0.5 * cos(2 * PI * i / (VIS_FFT - 1));
            re[i] = sample(end - VIS_FFT + i) * hann;
        }
        fft(re, im);
        mag: [VIS_FFT / 2] float;
        for k: 0..VIS_FFT / 2 - 1  mag[k] = sqrt(re[k] * re[k] + im[k] * im[k]) / (VIS_FFT / 4);   // a full-scale sine: 1
        bin_of :: (hz: float) -> float { return hz * VIS_FFT / AUDIO_RATE; }
        for b: 0..VIS_BANDS - 1 {
            lo := VIS_LOW * pow(VIS_HIGH / VIS_LOW, cast(float) b / VIS_BANDS);
            hi := VIS_LOW * pow(VIS_HIGH / VIS_LOW, cast(float) (b + 1) / VIS_BANDS);
            a, z := bin_of(lo), bin_of(hi);
            m: float;
            if z - a < 1 {
                // Narrower than a bin (the bass): read between the bins.
                c := (a + z) / 2;
                k := cast(s64) c;
                f := c - k;
                m = mag[k] * (1 - f) + mag[min(k + 1, VIS_FFT / 2 - 1)] * f;
            } else {
                for k: cast(s64) a..min(cast(s64) z, VIS_FFT / 2 - 1)  m = max(m, mag[k]);
            }
            // Music is quieter up high: lift it about 4 dB an octave above 300 Hz.
            db := 20 * log(max(m, 0.000001)) / LN10 + 4 * log(max(sqrt(lo * hi) / 300, 0.35)) / LN2;
            raw[b] = clamp((db + 58) / 52, 0, 1);
        }
        // The ring's shape: the last 1024 frames, a little smoothed.
        for i: 0..VIS_RING - 1 {
            at := end - 1024 + i * 1024 / VIS_RING;
            shape[i] = (sample(at) + sample(at + 2) + sample(at + 4)) / 3;
        }
    }

    for b: 0..VIS_BANDS - 1 {
        if raw[b] > v.bands[b]  v.bands[b] += (raw[b] - v.bands[b]) * (1 - exp(-dt * 40));
        else                    v.bands[b] = max(raw[b], v.bands[b] - dt * 1.3);
        if v.bands[b] >= v.peaks[b] { v.peaks[b] = v.bands[b]; v.peak_hold[b] = 0.45; v.peak_speed[b] = 0; }
        else if v.peak_hold[b] > 0  v.peak_hold[b] -= dt;
        else { v.peak_speed[b] += dt * 2.2; v.peaks[b] = max(v.bands[b], v.peaks[b] - v.peak_speed[b] * dt); }
    }
    average :: (from: s64, to: s64) -> float #expand { t := 0.0; for from..to  t += v.bands[it]; return t / (to - from + 1); }
    v.bass   = average(0, 7);
    v.mid    = average(8, 23);
    v.treble = average(24, VIS_BANDS - 1);
    v.level  = average(0, VIS_BANDS - 1);
    v.bass_avg += (v.bass - v.bass_avg) * (1 - exp(-dt * 2.5));
    if v.bass > v.bass_avg + 0.1 && v.beat < 0.35  v.beat = 1;
    v.beat = max(0.0, v.beat - dt * 2.8);
    v.spin += dt * (0.18 + v.level * 1.4 + v.beat * 0.8);
    v.hue  += dt * (0.02 + v.level * 0.08);
    v.hue  -= floor(v.hue);

    // The ring keeps a shape 30 times a second; the waterfall a row 20.
    v.ring_timer += dt;
    if v.ring_timer >= 1.0 / 30 {
        v.ring_timer = 0;
        v.ring_head = (v.ring_head + 1) % VIS_TRAIL;
        v.ring[v.ring_head] = shape;
    }
    v.fall_timer += dt;
    if v.fall_timer >= 1.0 / 20 {
        v.fall_timer = 0;
        v.fall_head = (v.fall_head + 1) % VIS_FALL;
        v.fall[v.fall_head] = v.bands;
    }
}

// In-place radix-2 FFT (VIS_FFT points).
fft :: (re: [] float, im: [] float) {
    n := re.count;
    j := 0;
    for i: 1..n - 1 {
        bit := n >> 1;
        while j & bit { j ^= bit; bit >>= 1; }
        j |= bit;
        if i < j { re[i], re[j] = re[j], re[i]; im[i], im[j] = im[j], im[i]; }
    }
    len := 2;
    while len <= n {
        angle := -2 * PI / len;
        wr, wi := cos(angle), sin(angle);
        for start: 0..(n / len) - 1 {
            i0 := start * len;
            cr, ci := 1.0, 0.0;
            for k: 0..len / 2 - 1 {
                a := i0 + k;
                b := a + len / 2;
                tr := re[b] * cr - im[b] * ci;
                ti := re[b] * ci + im[b] * cr;
                re[b] = re[a] - tr; im[b] = im[a] - ti;
                re[a] += tr;        im[a] += ti;
                cr, ci = cr * wr - ci * wi, cr * wi + ci * wr;
            }
        }
        len <<= 1;
    }
}

hsv :: (h: float, s: float, v: float, alpha := 1.0) -> Color {
    h = (h - floor(h)) * 6;
    i := cast(s64) h;
    f := h - i;
    p := v * (1 - s);
    q := v * (1 - s * f);
    t := v * (1 - s * (1 - f));
    if i == {
      case 0; return .{v, t, p, alpha};
      case 1; return .{q, v, p, alpha};
      case 2; return .{p, v, t, alpha};
      case 3; return .{p, q, v, alpha};
      case 4; return .{t, p, v, alpha};
    }
    return .{v, p, q, alpha};
}

// A line of `thick` pixels with round ends.
vis_line :: (x0: float, y0: float, x1: float, y1: float, thick: float, color: Color) {
    dx, dy := x1 - x0, y1 - y0;
    len := sqrt(dx * dx + dy * dy);
    draw_shape(.ROUND_RECT, .{(x0 + x1) / 2 - len / 2 - thick / 2, (y0 + y1) / 2 - thick / 2, len + thick, thick},
               .{fill = color, radius = thick / 2, rotation = atan2(dy, dx)});
}

// The visualization in `r`: a dark screen, the style, and (unless `compact`,
// the mini player's) its name with arrows in the corner.
draw_music_visuals :: (r: Rect, salt: u64, compact := false) {
    S := ui_scale();
    music_vis_update();
    if !compact  draw_field(r, rgb(0x061019));
    inner := ifx compact then r else inset(r, 2 * S);
    push_clip(inner);
    if !compact  draw_rect(inner, rgb(0x0B2140), fill_bottom = rgb(0x020509));

    if music.vis_style == {
      case 0; vis_bars(inner, compact);
      case 1; vis_swirl(inner, compact);
      case 2; vis_ring(inner, compact);
      case;   vis_waterfall(inner, compact);
    }
    if compact  return;
    draw_shape(.SCANLINES, inner, .{fill = TRANSPARENT, border_color = rgb(0x000000, 0.18), p1 = 3 * S});

    // A click goes to the next style; the name and arrows show while the
    // mouse is over the picture, and for a moment after a change.
    area_id := hash_id("vis-area", salt);
    area_clicked, _ := interact(area_id, inner, focusable = false);
    hovered := !ui.blocked && input.mouse_inside && contains(inner, input.mouse_x, input.mouse_y);
    shown := max(ifx hovered then 1.0 else 0.0, 1 - smoothstep(2.2, 2.8, ui.time - music.vis.changed_at));
    style := Text_Style.{font = .BOLD, size = 12 * S, color = rgb(0x9BEBFF, shown)};
    name := VIS_STYLES[music.vis_style];
    arrow := 18 * S;
    pill := Rect.{inner.x + 8 * S, inner.y + inner.h - 30 * S, text_width(name, style) + 2 * arrow + 22 * S, 22 * S};
    if shown > 0.01 {
        draw_rect(pill, rgb(0x000000, 0.5 * shown), pill.h / 2, border = 1 * S, border_color = rgb(0x7DE8FF, 0.35 * shown));
        draw_text(name, pill.x + arrow + 11 * S, pill.y + (pill.h - text_line_height(style)) / 2, style);
    }
    left  := Rect.{pill.x + 4 * S, pill.y, arrow, pill.h};
    right := Rect.{pill.x + pill.w - arrow - 4 * S, pill.y, arrow, pill.h};
    prev_clicked, pa := interact(hash_id("vis-prev", salt), ifx shown > 0.5 then left else Rect.{}, focusable = false);
    next_clicked, na := interact(hash_id("vis-next", salt), ifx shown > 0.5 then right else Rect.{}, focusable = false);
    if shown > 0.01 {
        g := 9 * S;
        lc := mix(rgb(0x7DE8FF, shown), rgb(0xFFFFFF, shown), pa.hover.value);
        rc := mix(rgb(0x7DE8FF, shown), rgb(0xFFFFFF, shown), na.hover.value);
        lx, ly := rect_center(left);
        rx, ry := rect_center(right);
        draw_shape(.TRIANGLE, .{lx - g / 2, ly - g / 2, g, g}, .{fill = lc, rotation = PI / 2});
        draw_shape(.TRIANGLE, .{rx - g / 2, ry - g / 2, g, g}, .{fill = rc, rotation = -PI / 2});
    }
    if prev_clicked       music_vis_step(-1);
    else if next_clicked  music_vis_step(1);
    else if area_clicked && ui.active_id == area_id  music_vis_step(1);
}

// Bars and their caps over a glossy floor that mirrors them.
vis_bars :: (r: Rect, compact: bool) {
    S := ui_scale();
    v := *music.vis;
    margin := ifx compact then 2 * S else 12 * S;
    floor_y := r.y + r.h * (ifx compact then 0.92 else 0.76);
    top := r.y + (ifx compact then 3 * S else 14 * S);
    tall := floor_y - top;
    n := VIS_BANDS;
    gap := max(1.0, ifx compact then 1 * S else 2 * S);
    bw := (r.w - 2 * margin - gap * (n - 1)) / n;
    if bw < 1  return;
    if !compact {
        for k: 1..4 {
            y := floor_y - tall * k / 4;
            draw_rect(.{r.x + margin, y, r.w - 2 * margin, max(1.0, floor(S))}, rgb(0x7DE8FF, 0.07));
        }
    }
    for b: 0..n - 1 {
        x := r.x + margin + b * (bw + gap);
        h := max(v.bands[b] * tall, 1 * S);
        hot := v.bands[b];
        tint := hsv(0.55 + v.hue * 0.25 - b * 0.004, 0.75, 1);
        top_c := mix(mix(rgb(0x5FD8FF), tint, 0.5), rgb(0xFF7AB6), smoothstep(0.55, 0.95, hot));
        bar := Rect.{x, floor_y - h, bw, h};
        draw_rect(bar, top_c, min(2 * S, bw / 3), fill_bottom = rgb(0x1A4FB8));
        if bw > 4 * S  draw_rect(.{x + bw * 0.18, floor_y - h + 1 * S, bw * 0.22, h - 2 * S}, rgb(0xFFFFFF, 0.18), bw * 0.1);
        cap_y := floor_y - v.peaks[b] * tall - 3 * S;
        draw_rect(.{x, cap_y, bw, ifx compact then 1.5 * S else 2.5 * S}, rgb(0xFFFFFF, 0.9), 1 * S);
        if !compact {
            mh := h * 0.4;
            draw_rect(.{x, floor_y + 2 * S, bw, mh}, with_alpha(top_c, 0.0), fill_bottom = with_alpha(top_c, 0.28));
            draw_rect(.{x, floor_y + 2 * S, bw, mh}, rgb(0x1A4FB8, 0.3), fill_bottom = rgb(0x1A4FB8, 0.0));
        }
    }
    if !compact  draw_rect(.{r.x, floor_y, r.w, 1 * S}, rgb(0x9BEBFF, 0.35));
}

// Petals turning round a glowing middle: an inner ring by the bands, an
// outer one breathing with the bass, and sparks flying out on the treble.
vis_swirl :: (r: Rect, compact: bool) {
    S := ui_scale();
    v := *music.vis;
    cx, cy := rect_center(r);
    size := min(r.w, r.h * (ifx compact then 1.6 else 1.0));
    hue := v.hue;
    // The glow.
    glow := size * (0.16 + 0.2 * v.bass + 0.1 * v.beat);
    draw_shape(.ELLIPSE, .{cx - glow, cy - glow, 2 * glow, 2 * glow}, .{fill = hsv(hue + 0.9, 0.5, 1, 0.35 + 0.3 * v.beat), softness = glow * 0.9});
    // The outer ring: seven big soft petals, turning back.
    outer := 7;
    for k: 0..outer - 1 {
        a := -v.spin * 0.6 + k * 2 * PI / outer;
        len := size * (0.2 + 0.24 * v.bass + 0.08 * v.beat);
        wid := len * 0.7;
        px, py := cx + cos(a) * len * 0.62, cy + sin(a) * len * 0.62;
        draw_shape(.PETAL, .{px - wid / 2, py - len / 2, wid, len},
                   .{fill = hsv(hue + 0.92 + k * 0.02, 0.35, 1, 0.38), fill_bottom = hsv(hue + 0.8, 0.6, 0.9, 0.12), rotation = a + PI / 2, softness = 3 * S});
    }
    // The inner ring: twelve petals, each a band.
    inner := 12;
    for k: 0..inner - 1 {
        a := v.spin + k * 2 * PI / inner;
        level := v.bands[2 + k * 3];
        len := size * (0.08 + 0.26 * level);
        wid := len * 0.62;
        px, py := cx + cos(a) * len * 0.55, cy + sin(a) * len * 0.55;
        draw_shape(.PETAL, .{px - wid / 2, py - len / 2, wid, len},
                   .{fill = hsv(hue + k * 0.035, 0.25, 1, 0.9), fill_bottom = hsv(hue + 0.95 + k * 0.035, 0.7, 1, 0.75), rotation = a + PI / 2});
    }
    // Sparks on a slow spiral, out with the treble.
    sparks := ifx compact then 12 else 28;
    for k: 0..sparks - 1 {
        f := cast(float) k / sparks;
        a := v.spin * 1.7 + f * 2 * PI * 3;
        d := size * (0.18 + 0.32 * fmod_cycling(f + ui.time * 0.07, 1.0)) * (0.8 + 0.6 * v.treble);
        rad := (1.2 + 2.4 * v.treble) * S * (1 - f * 0.4);
        draw_circle(cx + cos(a) * d, cy + sin(a) * d, rad, hsv(hue + 0.45 + f * 0.2, 0.4, 1, 0.5 + 0.5 * v.treble));
    }
    draw_circle(cx, cy, size * (0.025 + 0.02 * v.beat), rgb(0xFFFFFF, 0.9));
}

// The sound drawn round a circle, its last shapes spreading out behind it.
vis_ring :: (r: Rect, compact: bool) {
    S := ui_scale();
    v := *music.vis;
    cx, cy := rect_center(r);
    base := min(r.w, r.h) * (ifx compact then 0.3 else 0.26) * (1 + 0.18 * v.bass + 0.08 * v.beat);
    for age: 0..VIS_TRAIL - 1 {
        t := VIS_TRAIL - 1 - age;   // oldest first
        shape := *v.ring[(v.ring_head - t + VIS_TRAIL) % VIS_TRAIL];
        grow := 1 + t * 0.14;
        alpha := (1 - cast(float) t / VIS_TRAIL) * (ifx t == 0 then 1.0 else 0.5);
        color := hsv(v.hue + 0.5 + t * 0.05, ifx t == 0 then 0.35 else 0.7, 1, alpha);
        thick := (ifx t == 0 then 2.2 else 1.6) * S;
        turn := v.spin * 0.3 + t * 0.06;
        px, py: float;
        for i: 0..VIS_RING {
            k := i % VIS_RING;
            a := turn + 2 * PI * k / VIS_RING;
            // The ends meet: the shape eases to zero at the seam.
            seam := min(1.0, min(cast(float) k, cast(float) (VIS_RING - k)) / 8);
            rad := base * grow * (1 + clamp(shape.*[k] * 1.8, -0.5, 0.5) * seam);
            x, y := cx + cos(a) * rad, cy + sin(a) * rad;
            if i > 0  vis_line(px, py, x, y, thick, color);
            px, py = x, y;
        }
    }
    glow := base * (0.5 + 0.5 * v.beat);
    draw_shape(.ELLIPSE, .{cx - glow, cy - glow, 2 * glow, 2 * glow}, .{fill = hsv(v.hue + 0.5, 0.5, 1, 0.12 + 0.25 * v.beat), softness = glow * 0.8});
}

// The spectrum's last moments as lines going back into the distance.
vis_waterfall :: (r: Rect, compact: bool) {
    S := ui_scale();
    v := *music.vis;
    rows := ifx compact then 12 else VIS_FALL;
    front := r.y + r.h * (ifx compact then 0.95 else 0.9);
    back := r.y + r.h * (ifx compact then 0.35 else 0.3);
    amp := r.h * (ifx compact then 0.5 else 0.36);
    for age_from_back: 0..rows - 1 {
        age := rows - 1 - age_from_back;
        row := *v.fall[(v.fall_head - age + VIS_FALL) % VIS_FALL];
        d := cast(float) age / (rows - 1);         // 0 the front, 1 the back
        depth := 1 / (1 + d * 2.2);                // nearer is bigger
        y0 := back + (front - back) * (depth - 1 / 3.2) / (1 - 1 / 3.2);
        half := r.w * 0.47 * depth;
        a := ifx age == 0 then 1.0 else (1 - d) * 0.75;
        color := hsv(v.hue + 0.55 + d * 0.35, ifx age == 0 then 0.3 else 0.75, 1, a);
        thick := max(1.0, (ifx age == 0 then 2.2 else 1.4) * S * depth);
        px, py: float;
        for b: 0..VIS_BANDS - 1 {
            x := r.x + r.w / 2 - half + 2 * half * b / (VIS_BANDS - 1);
            y := y0 - row.*[b] * amp * depth;
            if b > 0  vis_line(px, py, x, y, thick, color);
            px, py = x, y;
        }
    }
}
