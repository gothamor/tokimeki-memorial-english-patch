// --- The love letter ---

LETTER_TEXT :: string.[
    "To you,",
    "",
    "There's something I've wanted to tell you for a long time. Every time I see you, the words just won't come out.",
    "So I'll tell you in the one place that matters.",
    "After the graduation ceremony, I'll be waiting for you under the Legendary Tree.",
];
LETTER_SIGNATURE :: "Someone who's always watching you ♥";

draw_letter :: (body: Rect) {
    S := ui_scale();
    push_clip(body);
    draw_rect(body, rgb(0xEAD9E0), fill_bottom = rgb(0xDCC5CF));   // the desk under the paper
    paper := inset(body, 14 * S);
    draw_shadow(paper, 2 * S, 8 * S, rgb(0x6A2E46, 0.25), 3 * S);
    draw_rect(paper, rgb(0xFFF8FA), 2 * S, fill_bottom = rgb(0xFFEBF2), border = 1 * S, border_color = rgb(0xF2B5C8));
    draw_rect(inset(paper, 7 * S), TRANSPARENT, 1 * S, border = 1 * S, border_color = rgb(0xF7C6D6, 0.8));

    // Petals in the top-left corner, and the heart seal at the top right.
    for k: 0..4 {
        a := -0.6 + k * 0.55;
        px := paper.x + 20 * S + cos(a) * 11 * S;
        py := paper.y + 20 * S + sin(a) * 11 * S;
        size := (9 + (k % 2) * 3) * S;
        draw_shape(.PETAL, .{px - size / 2, py - size * 0.65, size, size * 1.3}, .{fill = rgb(0xFFE4EE), fill_bottom = rgb(0xF59AB8), rotation = a + PI / 2});
    }
    sx := paper.x + paper.w - 32 * S;
    sy := paper.y + 30 * S;
    draw_circle(sx, sy + 1.5 * S, 14 * S, rgb(0x8A1A3A, 0.3));
    draw_circle(sx, sy, 14 * S, rgb(0xE8445E), border = 1.5 * S, border_color = rgb(0xB82E48));
    draw_circle(sx, sy, 10.5 * S, TRANSPARENT, border = 1 * S, border_color = rgb(0xFFB3C1, 0.7));
    draw_heart_small(sx, sy + 0.5 * S, 6 * S, rgb(0xFFF0F4));

    // The ruled lines, and the letter written on them.
    pen := Text_Style.{font = .BOLD, size = 15 * S, color = rgb(0x5B3A86)};
    lh := 25 * S;
    tx := paper.x + 30 * S;
    tw := paper.w - 64 * S;
    y0 := paper.y + 44 * S;
    rule := y0 + text_line_height(pen) + 2 * S;
    while rule < paper.y + paper.h - 12 * S {
        draw_rect(.{paper.x + 18 * S, rule, paper.w - 36 * S, 1 * S}, rgb(0xF5B8CB, 0.55));
        rule += lh;
    }
    n := 0;
    for para: LETTER_TEXT {
        if !para.count { n += 1; continue; }
        for wrap_text(para, tw, pen) { draw_text(it, tx, y0 + n * lh, pen); n += 1; }
    }
    n += 1;
    sig := pen;
    sig.font = .HEAVY;
    draw_text(LETTER_SIGNATURE, paper.x + paper.w - 30 * S - text_width(LETTER_SIGNATURE, sig), y0 + n * lh, sig);
}
