// The CRT display's TVs (docs/native-port.md "CRT display"): each preset's
// look, the player's adjustments to it, and the settings the game's
// settings page and function keys change. No Direct3D here: the launcher's
// Control Panel and app/tests/crt_test.jai use it too; present_d3d11.jai
// draws with it.

Crt_Signal :: enum s32 { RGB; SVIDEO; COMPOSITE; RF; }   // RF: composite through the aerial socket
Crt_Mask :: enum s32 { NONE; GRILLE; SLOT; DOT; }

// A look: one TV, its connection and its tube.
Crt_Look :: struct {
    signal:        Crt_Signal;
    luma_us:       float;      // the signal's bandwidth: Gaussian sigmas in microseconds
    chroma_us:     float;
    spot:          float;      // the beam spot's horizontal sigma, console pixels
    beam_dark:     float;      // the scanline beam's sigma in lines, for black and for white
    beam_bright:   float;
    energy:        float;
    glow_px:       float;      // the glass's glow: sigma (console pixels), before and after the mask
    halation:      float;
    bloom:         float;
    persistence:   float;      // the phosphors' light left after a frame
    mask:          Crt_Mask;
    mask_strength: float;
    mask_comp:     float;      // how much of the mask's darkening is made up
    coarse_mask:   bool;       // a coarse pitch: the 3-pixel mask from 900 px high
    curvature:     [2] float;
    flat:          bool;       // no curvature, whatever `curvature` says
    overscan:      float;      // the part of the picture the TV's bezel hides
    corner:        float;
    vignette:      float;
    whole_lines:   bool;       // the picture's height a whole number of output pixels per line
    white_k:       s32;        // the set's white point (kelvin)
    phosphor:      [3] float;  // R G B phosphor output (worn tubes lose blue first); 0 = 1
    converge_r:    [2] float;  // where the red beam lands against the green one (console pixels, lines)
    converge_b:    [2] float;
    ghost_px:      float;      // RF: the reflection's delay (console pixels) and strength, and snow
    ghost:         float;
    snow:          float;
}

CRT_LOOKS :: Crt_Look.[
    .{},   // off
    // A Sony Trinitron (Kirara Basso) on S-Video (S端子): aperture grille,
    // curved horizontally only.
    .{signal = .SVIDEO, luma_us = 0.05, chroma_us = 0.18, spot = 0.45, beam_dark = 0.22, beam_bright = 0.36, energy = 1,
      glow_px = 1.6, halation = 0.05, bloom = 0.10, persistence = 0.04, mask = .GRILLE, mask_strength = 0.45, mask_comp = 0.75,
      curvature = .[0, 0.035], overscan = 0.04, corner = 0.02, vignette = 0.12, white_k = 9300},
    // A living-room set on composite: slot mask, a curved tube, dot crawl.
    .{signal = .COMPOSITE, luma_us = 0.06, chroma_us = 0.25, spot = 0.5, beam_dark = 0.24, beam_bright = 0.40, energy = 1,
      glow_px = 2, halation = 0.08, bloom = 0.12, persistence = 0.06, mask = .SLOT, mask_strength = 0.45, mask_comp = 0.75,
      curvature = .[0.03, 0.045], overscan = 0.05, corner = 0.03, vignette = 0.2, white_k = 9300},
    // A Sony PVM on RGB: sharp, flat, the strongest scanlines.
    .{signal = .RGB, luma_us = 0.03, chroma_us = 0.03, spot = 0.38, beam_dark = 0.17, beam_bright = 0.30, energy = 1,
      glow_px = 1.2, halation = 0.02, bloom = 0.08, persistence = 0.02, mask = .GRILLE, mask_strength = 0.55, mask_comp = 0.8,
      flat = true, overscan = 0, corner = 0.005, vignette = 0, whole_lines = true, white_k = 9300},
    // A European living-room set (Philips, Grundig) on RGB SCART: clean
    // colour, a white near 6500K, a coarse slot mask, gentle scanlines.
    .{signal = .RGB, luma_us = 0.05, chroma_us = 0.05, spot = 0.52, beam_dark = 0.27, beam_bright = 0.47, energy = 1.2,
      glow_px = 1.8, halation = 0.06, bloom = 0.10, persistence = 0.05, mask = .SLOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.025, 0.035], overscan = 0.05, corner = 0.03, vignette = 0.10, white_k = 6500},
    // A 14-inch bedroom portable on composite: low sharpness, a coarse dot
    // mask, wide beams that hide the scanlines, a rounder tube.
    .{signal = .COMPOSITE, luma_us = 0.09, chroma_us = 0.32, spot = 0.62, beam_dark = 0.31, beam_bright = 0.53, energy = 1.25,
      glow_px = 2.4, halation = 0.10, bloom = 0.14, persistence = 0.06, mask = .DOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.045, 0.06], overscan = 0.06, corner = 0.04, vignette = 0.15, white_k = 6500},
    // The same portable through the aerial socket (the PlayStation's RF
    // adapter): less detail still, a faint ghost and a little snow.
    .{signal = .RF, luma_us = 0.12, chroma_us = 0.40, spot = 0.66, beam_dark = 0.32, beam_bright = 0.55, energy = 1.25,
      glow_px = 2.6, halation = 0.11, bloom = 0.14, persistence = 0.06, mask = .DOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.045, 0.06], overscan = 0.06, corner = 0.04, vignette = 0.16, white_k = 6500,
      ghost_px = 2.5, ghost = 0.10, snow = 0.025},
    // A mid-80s family set still in use in 1995: the blue phosphor worn
    // (warmer, yellower white), soft worn beams, red and blue beams a little
    // off (colour fringes), more glow and afterglow.
    .{signal = .COMPOSITE, luma_us = 0.08, chroma_us = 0.30, spot = 0.64, beam_dark = 0.31, beam_bright = 0.56, energy = 1.25,
      glow_px = 2.6, halation = 0.12, bloom = 0.16, persistence = 0.12, mask = .SLOT, mask_strength = 0.35, mask_comp = 1,
      coarse_mask = true, curvature = .[0.04, 0.055], overscan = 0.06, corner = 0.04, vignette = 0.20, white_k = 6500,
      phosphor = .[1, 0.95, 0.80], converge_r = .[0.35, 0.10], converge_b = .[-0.30, -0.10]},
    // A Commodore 1084S monitor on S-Video (luma/chroma): between a TV and
    // a PVM, a coarse dot mask, mild scanlines.
    .{signal = .SVIDEO, luma_us = 0.045, chroma_us = 0.16, spot = 0.50, beam_dark = 0.24, beam_bright = 0.42, energy = 1.2,
      glow_px = 1.8, halation = 0.06, bloom = 0.10, persistence = 0.04, mask = .DOT, mask_strength = 0.40, mask_comp = 1,
      coarse_mask = true, curvature = .[0.02, 0.03], overscan = 0.03, corner = 0.02, vignette = 0.08, white_k = 7000},
    // The patch author's own setting (2026-12-05), the launcher's default:
    // the 1084S as the author adjusted it in Control Panel ▸ Game ▸ TV:
    // flat, the whole picture with square corners, a narrower beam, thick
    // dark lines and thin bright ones, brighter.
    .{signal = .SVIDEO, luma_us = 0.045, chroma_us = 0.16, spot = 0.43, beam_dark = 0.5, beam_bright = 0.33, energy = 1.45,
      glow_px = 1.8, halation = 0.06, bloom = 0.10, persistence = 0.04, mask = .DOT, mask_strength = 0.40, mask_comp = 1,
      coarse_mask = true, curvature = .[0.02, 0.03], flat = true, overscan = 0, corner = 0, vignette = 0.10, white_k = 7000},
];

// The TV settings (the settings page, Esc; F4 cycles the TV, Shift+F4 the
// curvature, F5 the colour temperature; tkn play --crt NAME).
Crt_Preset :: enum s32 { OFF; TRINITRON; TV; PVM; PAL; PORTABLE; RF; AGED; C1084; AUTHOR; }
CRT_PRESET_NAMES :: string.["off", "trinitron", "tv", "pvm", "pal", "portable", "rf", "aged", "1084s", "author"];
CRT_PRESET_TITLES :: string.["Off", "Trinitron, S-Video", "Japanese TV, composite", "Sony PVM, RGB",
                             "European TV, RGB SCART", "Bedroom portable, composite", "Bedroom portable, RF",
                             "Old family TV, composite", "Commodore 1084S, S-Video",
                             "Author's pick: 1084S, S-Video"];
CRT_PRESET_ABOUT :: string.[
    "The game's picture as it is, pixel for pixel.",
    "A Sony Trinitron on S-Video: aperture grille, sharp and bright.",
    "A Japanese living-room set on composite: slot mask, dot crawl.",
    "A Sony PVM studio monitor on RGB: flat, with the strongest scanlines.",
    "A European set on RGB SCART: clean colour, a warm white, gentle scanlines.",
    "A 14-inch bedroom portable: soft, a coarse dot mask, a rounder tube.",
    "The portable through the aerial socket: the softest, a faint ghost and snow.",
    "A mid-80s family set: worn phosphors, warm and soft, colour fringes.",
    "A Commodore 1084S monitor: between a TV and a PVM, a coarse dot mask.",
    "The patch author's own setting: the 1084S flat and whole, with bold scanlines.",
];
// The launcher's TV until the player picks one (tkn play has none unless
// given --crt).
CRT_DEFAULT_PRESET :: Crt_Preset.AUTHOR;
crt_preset: Crt_Preset;
crt_curvature := true;     // Shift+F4

// The colour temperature: the TV's own white, or one chosen for every TV
// (Japanese sets had a cool/medium/warm setting too). F5 cycles it.
Crt_White :: enum s32 { TV; K9300; K7500; K6500; }
CRT_WHITE_NAMES :: string.["tv", "9300", "7500", "6500"];
crt_white: Crt_White;

crt_settings_serial: u64;   // changes with any setting the signal passes use

crt_white_kelvin :: () -> s32 { return crt_white_kelvin_for(crt_white, *crt_looks[cast(s64) crt_preset]); }

// A colour temperature setting's white on a TV (the launcher's Live
// Preview passes the panel's, before Apply).
crt_white_kelvin_for :: (w: Crt_White, look: *Crt_Look) -> s32 {
    if w == {
      case .K9300; return 9300;
      case .K7500; return 7500;
      case .K6500; return 6500;
    }
    return crt_white_kelvin_of(look);
}

crt_white_kelvin_of :: (look: *Crt_Look) -> s32 { return ifx look.white_k then look.white_k else 9300; }

crt_white_title :: (w: Crt_White) -> string {
    if w == {
      case .K9300; return "9300K, cool";
      case .K7500; return "7500K";
      case .K6500; return "6500K, warm";
    }
    return tprint("The TV's own (%K)", ifx crt_preset == .OFF then 9300 else crt_white_kelvin_of(*crt_looks[cast(s64) crt_preset]));
}

// The looks in use: CRT_LOOKS with the player's adjustments (the launcher's
// Control Panel ▸ Game ▸ CRT settings, kept in its settings.ini and passed
// to the game as --crt-tweaks). Each TV's adjustments are its own.
crt_looks: [CRT_LOOKS.count] Crt_Look = CRT_LOOKS;

// What a player can adjust in a look: one field (or one element of an
// array field) each. `key` names it in settings.ini and --crt-tweaks.
Crt_Knob_Kind :: enum u8 {
    NUMBER;   // a float, lo..hi in steps
    ON;       // a bool
    CURVED;   // the `flat` bool, shown the other way round
    SIGNAL;   // Crt_Signal
    MASK;     // Crt_Mask
    KELVIN;   // white_k, 0 meaning 9300
    GAIN;     // a phosphor's output, 0 meaning 1
}
Crt_Knob :: struct {
    key:   string;
    title: string;
    field: string;
    index: s64;          // into an array field
    kind:  Crt_Knob_Kind;
    lo, hi, step: float;
    group: string;       // a heading before it
}
CRT_KNOBS :: Crt_Knob.[
    .{group = "SCREEN", key = "curved", title = "Curved screen", field = "flat", kind = .CURVED},
    .{key = "bend_x", title = "Bend, sideways", field = "curvature", index = 0, lo = 0, hi = 0.1, step = 0.005},
    .{key = "bend_y", title = "Bend, up and down", field = "curvature", index = 1, lo = 0, hi = 0.1, step = 0.005},
    .{key = "overscan", title = "Hidden edges", field = "overscan", lo = 0, hi = 0.1, step = 0.005},
    .{key = "corner", title = "Rounded corners", field = "corner", lo = 0, hi = 0.08, step = 0.005},
    .{key = "vignette", title = "Darker edges", field = "vignette", lo = 0, hi = 0.4, step = 0.01},
    .{group = "SIGNAL", key = "signal", title = "Connection", field = "signal", kind = .SIGNAL, lo = 0, hi = 3, step = 1},
    .{key = "luma", title = "Softness", field = "luma_us", lo = 0.02, hi = 0.15, step = 0.005},
    .{key = "chroma", title = "Colour bleed", field = "chroma_us", lo = 0.02, hi = 0.5, step = 0.01},
    .{key = "ghost", title = "Ghost (RF)", field = "ghost", lo = 0, hi = 0.3, step = 0.01},
    .{key = "ghost_px", title = "Ghost distance (RF)", field = "ghost_px", lo = 0, hi = 6, step = 0.1},
    .{key = "snow", title = "Snow (RF)", field = "snow", lo = 0, hi = 0.1, step = 0.005},
    .{group = "SCANLINES", key = "spot", title = "Beam width", field = "spot", lo = 0.3, hi = 0.8, step = 0.01},
    .{key = "beam_dark", title = "Line height, dark", field = "beam_dark", lo = 0.12, hi = 0.5, step = 0.01},
    .{key = "beam_bright", title = "Line height, bright", field = "beam_bright", lo = 0.2, hi = 0.7, step = 0.01},
    .{key = "energy", title = "Brightness", field = "energy", lo = 0.8, hi = 1.6, step = 0.05},
    .{key = "whole_lines", title = "Even scanlines (whole pixels per line)", field = "whole_lines", kind = .ON},
    .{group = "MASK", key = "mask", title = "Mask", field = "mask", kind = .MASK, lo = 0, hi = 3, step = 1},
    .{key = "mask_strength", title = "Strength", field = "mask_strength", lo = 0, hi = 1, step = 0.05},
    .{key = "mask_comp", title = "Brightness made up", field = "mask_comp", lo = 0, hi = 1, step = 0.05},
    .{key = "coarse_mask", title = "Coarse pitch", field = "coarse_mask", kind = .ON},
    .{group = "GLOW", key = "glow_px", title = "Glow size", field = "glow_px", lo = 0.5, hi = 4, step = 0.1},
    .{key = "halation", title = "Halation", field = "halation", lo = 0, hi = 0.3, step = 0.01},
    .{key = "bloom", title = "Bloom", field = "bloom", lo = 0, hi = 0.3, step = 0.01},
    .{key = "persistence", title = "Afterglow", field = "persistence", lo = 0, hi = 0.3, step = 0.01},
    .{group = "COLOUR", key = "white", title = "White point", field = "white_k", kind = .KELVIN, lo = 5500, hi = 9300, step = 100},
    .{key = "phosphor_r", title = "Red phosphor", field = "phosphor", index = 0, kind = .GAIN, lo = 0.5, hi = 1, step = 0.01},
    .{key = "phosphor_g", title = "Green phosphor", field = "phosphor", index = 1, kind = .GAIN, lo = 0.5, hi = 1, step = 0.01},
    .{key = "phosphor_b", title = "Blue phosphor", field = "phosphor", index = 2, kind = .GAIN, lo = 0.5, hi = 1, step = 0.01},
    .{key = "converge_rx", title = "Red beam, sideways", field = "converge_r", index = 0, lo = -1, hi = 1, step = 0.05},
    .{key = "converge_ry", title = "Red beam, up and down", field = "converge_r", index = 1, lo = -0.5, hi = 0.5, step = 0.05},
    .{key = "converge_bx", title = "Blue beam, sideways", field = "converge_b", index = 0, lo = -1, hi = 1, step = 0.05},
    .{key = "converge_by", title = "Blue beam, up and down", field = "converge_b", index = 1, lo = -0.5, hi = 0.5, step = 0.05},
];
CRT_SIGNAL_TITLES :: string.["RGB", "S-Video", "Composite", "RF (aerial)"];
CRT_MASK_TITLES   :: string.["None", "Aperture grille", "Slot mask", "Dot mask"];

crt_knob_field :: (look: *Crt_Look, k: Crt_Knob) -> *void {
    for type_info(Crt_Look).members  if it.name == k.field  return cast(*u8) look + it.offset_in_bytes + k.index * size_of(float);
    assert(false, "Crt_Look has no field %", k.field);
    return null;
}

crt_knob_get :: (look: *Crt_Look, k: Crt_Knob) -> float {
    p := crt_knob_field(look, k);
    if k.kind == {
      case .ON;     return ifx (cast(*bool) p).* then 1.0 else 0.0;
      case .CURVED; return ifx (cast(*bool) p).* then 0.0 else 1.0;
      case .SIGNAL; return cast(float) (cast(*s32) p).*;
      case .MASK;   return cast(float) (cast(*s32) p).*;
      case .KELVIN; return cast(float) crt_white_kelvin_of(look);
      case .GAIN;   v := (cast(*float) p).*; return ifx v > 0 then v else 1.0;
    }
    return (cast(*float) p).*;
}

// Clamped to the knob's range and snapped to its steps.
crt_knob_set :: (look: *Crt_Look, k: Crt_Knob, value: float) {
    p := crt_knob_field(look, k);
    v := value;
    if k.step > 0 {   // (no Math here: tkn doesn't import it)
        v = clamp(v, k.lo, k.hi);
        v = clamp(cast(float) (cast(s64) ((v - k.lo) / k.step + 0.5)) * k.step + k.lo, k.lo, k.hi);
    }
    if k.kind == {
      case .ON;     (cast(*bool) p).* = value != 0;
      case .CURVED; (cast(*bool) p).* = value == 0;
      case .SIGNAL; #through;
      case .MASK;   #through;
      case .KELVIN; (cast(*s32) p).* = cast(s32) v;
      case;         (cast(*float) p).* = v;
    }
}

crt_knob_same :: (a: float, b: float) -> bool { return a - b < 0.0001 && b - a < 0.0001; }

crt_look_differs :: (a: *Crt_Look, b: *Crt_Look) -> bool {
    for CRT_KNOBS  if !crt_knob_same(crt_knob_get(a, it), crt_knob_get(b, it))  return true;
    return false;
}

// A preset's look as it comes (CRT_LOOKS is a constant: a copy).
crt_default_look :: (p: s64) -> Crt_Look { return CRT_LOOKS[p]; }

// "trinitron.spot=0.5": one adjustment, as settings.ini and --crt-tweaks
// hold it. False for anything else (an unknown TV or knob is skipped).
crt_apply_tweak :: (looks: [] Crt_Look, text: string) -> bool {
    dot := find_index_from_left(text, #char ".");
    eq := find_index_from_left(text, #char "=");
    if dot <= 0 || eq < dot  return false;
    preset, found := crt_preset_from_name(slice(text, 0, dot));
    if !found || preset == .OFF || cast(s64) preset >= looks.count  return false;
    key := slice(text, dot + 1, eq - dot - 1);
    value, ok := string_to_float(trim(slice(text, eq + 1, text.count - eq - 1)));
    if !ok  return false;
    for CRT_KNOBS  if it.key == key {
        crt_knob_set(*looks[cast(s64) preset], it, value);
        crt_settings_serial += 1;
        return true;
    }
    return false;
}

// "trinitron.spot=0.5,pvm.curved=1": --crt-tweaks.
crt_apply_tweaks :: (looks: [] Crt_Look, text: string, log := true) {
    for split(text, ",",, temp) {
        t := trim(it);
        if !t.count  continue;
        ok := crt_apply_tweak(looks, t);
        if !log  continue;
        if ok  print("CRT adjustment: %\n", t);
        else    print("CRT adjustment skipped: %\n", t);
    }
}

// Every adjustment from the defaults, each after `prefix`, `separator`
// between (temporary storage).
crt_tweaks_text :: (looks: [] Crt_Look, prefix: string, separator: string) -> string {
    parts: [..] string;
    parts.allocator = temp;
    for p: 1..looks.count - 1 {
        def := crt_default_look(p);
        for k: CRT_KNOBS {
            v := crt_knob_get(*looks[p], k);
            if crt_knob_same(v, crt_knob_get(*def, k))  continue;
            array_add(*parts, tprint("%1%2.%3=%4", prefix, CRT_PRESET_NAMES[p], k.key, crt_number_text(v)));
        }
    }
    return join(..parts, separator,, temp);
}

// 0.045, 9300, -0.3: four decimals at most, no trailing zeros.
crt_number_text :: (v: float) -> string {
    s := tprint("%", formatFloat(v, trailing_width = 4, zero_removal = .NO));
    while s.count && s[s.count - 1] == #char "0"  s.count -= 1;
    if s.count && s[s.count - 1] == #char "."  s.count -= 1;
    if s == "-0" || !s.count  return "0";
    return s;
}

crt_preset_from_name :: (name: string) -> Crt_Preset, bool {
    for CRT_PRESET_NAMES  if it == name  return cast(Crt_Preset) it_index, true;
    return .OFF, false;
}

crt_white_from_name :: (name: string) -> Crt_White, bool {
    for CRT_WHITE_NAMES  if it == name  return cast(Crt_White) it_index, true;
    return .TV, false;
}

// Changing the settings (the settings page and the function keys).
crt_set_preset :: (p: Crt_Preset) {
    crt_preset = p;
    crt_settings_serial += 1;
    print("CRT: %\n", CRT_PRESET_TITLES[cast(s64) p]);
}

crt_set_white :: (w: Crt_White) {
    crt_white = w;
    crt_settings_serial += 1;
    print("Colour temperature: %\n", crt_white_title(w));
}

crt_set_curvature :: (on: bool) {
    crt_curvature = on;
    crt_settings_serial += 1;
    print("CRT curvature: %\n", ifx on then "on" else "off");
}

// --- What both CRT backends compute the same (crt_d3d11.jai, crt_metal.jai) ---

Crt_Constants :: struct {   // crt.hlsl's cbuffer Crt, crt.metal's struct Crt
    src, grid, signal, beam, glow, mask, geom, view, color_r, color_g, color_b, misc, conv, rf: [4] float32;
}

// The video mode's width as the TV sees it (capture_display's rule).
mode_width :: (w: s64) -> s64 {
    return ifx w <= 280 then 256 else ifx w <= 352 then 320 else ifx w <= 400 then 368 else ifx w <= 560 then 512 else 640;
}

// The 4:3 picture's size in a dest_w x dest_h target, letterboxed; for
// whole_lines a whole number of output pixels per line (even scanlines).
crt_picture_size :: (look: *Crt_Look, dest_w: s64, dest_h: s64, h: s64) -> vw: float, vh: float {
    ww := cast(float) dest_w; wh := cast(float) dest_h;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    if look.whole_lines && vh >= cast(float) (2 * h) { vh = cast(float) ((cast(s64) vh / h) * h); vw = vh * 4 / 3; }
    return vw, vh;
}

// The shaders' constants for a frame: a w x h console picture (sig_w
// signal texels wide) shown vw x vh, in video mode mode_w.
crt_constants :: (look: *Crt_Look, w: s64, h: s64, sig_w: s64, mode_w: s64, vw: float, vh: float,
                  parity: u32, frames: u32, key: u64, curvature: bool, color: [9] float) -> Crt_Constants {
    div := cast(float) ifx mode_w <= 256 then 10 else ifx mode_w <= 320 then 8 else ifx mode_w <= 368 then 7 else ifx mode_w <= 512 then 5 else 4;
    mhz := 53.693175 / div;    // the GPU's dot clock (psx-spx "GPU Video Clock")
    lines: float = ifx h > 256 then 2.0 else 1.0;   // 480 lines are interlaced fields of 240-line beams
    mask_kind: float = 0;
    if look.mask != .NONE && vh >= 900 {        // no mask below that: it would alias
        fine := vh < 1700 && !look.coarse_mask; // two-pixel triads below 4K
        if look.mask == .GRILLE     mask_kind = ifx fine then 2.0 else 1.0;
        else if look.mask == .SLOT  mask_kind = ifx fine then 4.0 else 3.0;
        else                        mask_kind = ifx fine then 6.0 else 5.0;
    }
    curv_x, curv_y: float;
    if curvature && !look.flat { curv_x = look.curvature[0]; curv_y = look.curvature[1]; }

    k: Crt_Constants;
    k.src     = f4(0, 0, 0, xx parity);
    k.grid    = f4(xx w, xx h, xx sig_w, xx (sig_w / w));
    k.signal  = f4(15 / div, look.luma_us * mhz, look.chroma_us * mhz, 0);   // the subcarrier is 53.693175 MHz / 15
    k.beam    = f4(look.beam_dark * lines, look.beam_bright * lines, look.spot, look.energy);
    k.glow    = f4(look.glow_px, look.halation, look.bloom, look.persistence);
    k.mask    = f4(mask_kind, look.mask_strength, look.mask_comp, 0);
    k.geom    = f4(curv_x, curv_y, look.overscan, look.corner);
    k.view    = f4(vw, vh, look.vignette, 2.4);
    k.color_r = f4(color[0], color[1], color[2], 0);
    k.color_g = f4(color[3], color[4], color[5], 0);
    k.color_b = f4(color[6], color[7], color[8], 0);
    k.misc    = f4(xx (frames % 4096), 0, 0, 0);
    k.conv    = f4(look.converge_r[0], look.converge_r[1], look.converge_b[0], look.converge_b[1]);
    k.rf      = f4(look.ghost_px, look.ghost, look.snow, xx (key % 4096));
    return k;
}

#scope_file
// A white point (kelvin) as CIE xy: 9300K is NTSC-J's (x 0.2831, y 0.2971),
// the others on the daylight locus (CIE 15).
white_xy :: (kelvin: s32) -> float, float {
    if kelvin == 9300  return 0.2831, 0.2971;
    t := cast(float) kelvin;
    x: float;
    if t <= 7000  x = -4.6070e9 / (t * t * t) + 2.9678e6 / (t * t) + 0.09911e3 / t + 0.244063;
    else          x = -2.0064e9 / (t * t * t) + 1.9018e6 / (t * t) + 0.24748e3 / t + 0.237040;
    return x, -3 * x * x + 2.870 * x - 0.275;
}

#scope_export
// The tube's phosphors (SMPTE C, close to the P22 of Japanese sets) balanced
// to the set's white, as linear sRGB, white shown as the set showed it (not
// adapted to the screen's 6500K); `phosphor` scales each gun's output (a
// worn tube). The brightest channel of white is 1.
crt_color_matrix :: (kelvin: s32, phosphor: [3] float) -> [9] float {
    XY :: float.[0.630, 0.340, 0.310, 0.595, 0.155, 0.070];
    WHITE_X, WHITE_Y := white_xy(kelvin);
    XYZ_TO_SRGB :: float.[3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252];
    p: [9] float;   // columns: each primary's XYZ with Y = 1
    for i: 0..2 {
        x := XY[i * 2]; y := XY[i * 2 + 1];
        p[i] = x / y; p[3 + i] = 1; p[6 + i] = (1 - x - y) / y;
    }
    w := float.[WHITE_X / WHITE_Y, 1, (1 - WHITE_X - WHITE_Y) / WHITE_Y];
    inv := invert3(p);
    for col: 0..2 {
        s := inv[col * 3] * w[0] + inv[col * 3 + 1] * w[1] + inv[col * 3 + 2] * w[2];
        g := ifx phosphor[col] > 0 then phosphor[col] else 1;
        for row: 0..2  p[row * 3 + col] *= s * g;
    }
    m: [9] float;
    for row: 0..2 {
        for col: 0..2 {
            v: float;
            for k: 0..2  v += XYZ_TO_SRGB[row * 3 + k] * p[k * 3 + col];
            m[row * 3 + col] = v;
        }
    }
    top: float = 0;
    for row: 0..2  top = max(top, m[row * 3] + m[row * 3 + 1] + m[row * 3 + 2]);
    for * m  it.* /= top;
    return m;
}

#scope_file
invert3 :: (a: [9] float) -> [9] float {
    det := a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6]);
    r: [9] float;
    r[0] = (a[4] * a[8] - a[5] * a[7]) / det; r[1] = (a[2] * a[7] - a[1] * a[8]) / det; r[2] = (a[1] * a[5] - a[2] * a[4]) / det;
    r[3] = (a[5] * a[6] - a[3] * a[8]) / det; r[4] = (a[0] * a[8] - a[2] * a[6]) / det; r[5] = (a[2] * a[3] - a[0] * a[5]) / det;
    r[6] = (a[3] * a[7] - a[4] * a[6]) / det; r[7] = (a[1] * a[6] - a[0] * a[7]) / det; r[8] = (a[0] * a[4] - a[1] * a[3]) / det;
    return r;
}

f4 :: (a: float, b: float, c: float, d: float) -> [4] float32 {
    r: [4] float32 = ---;
    r[0] = a; r[1] = b; r[2] = c; r[3] = d;
    return r;
}

