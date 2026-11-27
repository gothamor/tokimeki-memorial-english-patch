// Colors and sizes. The palette comes from the game's own screens: the
// pastel pink title backdrop with its blue/pink lettering, wooden frames
// around green panels, the gold pill headers, the teal checker border of
// the main screen and its calendar strip. Everything is drawn from our own
// shapes; no game art is used.

Theme :: struct {
    backdrop_top        :: #run rgb(0xFFEAF2);
    backdrop_bottom     :: #run rgb(0xFFD9E7);
    watermark_blue      :: #run rgb(0x8EC0EE, 0.42);
    watermark_pink      :: #run rgb(0xF29AB9, 0.40);
    watermark_outline   :: #run rgb(0xFFFFFF, 0.75);

    wood_light          :: #run rgb(0xC0743A);
    wood_dark           :: #run rgb(0x7A3B12);
    wood_edge           :: #run rgb(0x4E220A);
    wood_highlight      :: #run rgb(0xF0B070, 0.55);

    green_top           :: #run rgb(0x3E9F4C);
    green_bottom        :: #run rgb(0x1E6A2E);
    green_edge          :: #run rgb(0x124A1E);
    green_deep          :: #run rgb(0x0E3A17, 0.38);

    gold_top            :: #run rgb(0xFFF27E);
    gold_bottom         :: #run rgb(0xF3A200);
    gold_edge           :: #run rgb(0xB06800);
    gold_text           :: #run rgb(0x5C2C00);

    teal_a              :: #run rgb(0x46CDBB);
    teal_b              :: #run rgb(0x2BA595);

    cream               :: #run rgb(0xFFF8E6);
    cream_soft          :: #run rgb(0xFFF8E6, 0.72);
    cream_faint         :: #run rgb(0xFFF8E6, 0.14);
    violet              :: #run rgb(0xE59CF5);
    heart_red           :: #run rgb(0xE8344A);
    petal               :: #run rgb(0xFFB3C9);
    petal_light         :: #run rgb(0xFFE1EA);
    brown_text          :: #run rgb(0x7A3B12);
    pink_text           :: #run rgb(0xD9467C);
    navy                :: #run rgb(0x1F2B4D);
    glove_blue          :: #run rgb(0x8CC7F7);
    error_red           :: #run rgb(0xFF6F86);
    ok_green            :: #run rgb(0x9CF0A8);
}

// Logical sizes (multiplied by the DPI scale when drawing).
CAPTION_HEIGHT :: 46.0;
CARD_MAX_WIDTH :: 660.0;
CARD_FRAME     :: 16.0;
PANEL_PADDING  :: 26.0;
