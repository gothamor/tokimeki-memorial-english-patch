// Tests for the TVs' adjustments (native/src/render/crt_looks.jai): the
// knob table against Crt_Look, and the text the launcher keeps in
// settings.ini and hands the game as --crt-tweaks.
//
//   jai app/tests/crt_test.jai && app/tests/crt_test.exe

#import "Basic";
#import "String";
#import "Math";

#load "../../native/src/render/crt_looks.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

fresh :: () -> [CRT_LOOKS.count] Crt_Look { looks: [CRT_LOOKS.count] Crt_Look = CRT_LOOKS; return looks; }

any_differs :: (a: [] Crt_Look, b: [] Crt_Look) -> bool {
    for a  if crt_look_differs(*a[it_index], *b[it_index])  return true;
    return false;
}

TRINITRON :: cast(s64) Crt_Preset.TRINITRON;
PVM       :: cast(s64) Crt_Preset.PVM;
AGED      :: cast(s64) Crt_Preset.AGED;
C1084     :: cast(s64) Crt_Preset.C1084;

main :: () {
    // Every knob names a field, every TV's own value is within its range
    // (so the slider shows it), and the keys are unique.
    for k, i: CRT_KNOBS {
        for k2, j: CRT_KNOBS  if i != j  expect(k.key != k2.key, tprint("knob % twice", k.key));
        for p: 1..CRT_LOOKS.count - 1 {
            look := CRT_LOOKS[p];
            v := crt_knob_get(*look, k);
            if k.kind == .ON || k.kind == .CURVED  continue;
            expect(v >= k.lo - 0.0001 && v <= k.hi + 0.0001, tprint("%'s % (%) outside % .. %", CRT_PRESET_NAMES[p], k.key, v, k.lo, k.hi));
            // Setting the value it has changes nothing.
            copy := look;
            crt_knob_set(*copy, k, v);
            expect(!crt_look_differs(*copy, *look), tprint("%'s % moves when set to itself", CRT_PRESET_NAMES[p], k.key));
        }
    }

    // As they come: nothing to write.
    looks := fresh();
    expect(crt_tweaks_text(looks, "crt.", "\n") == "", "defaults write adjustments");

    // One TV's change stays on that TV.
    expect(crt_apply_tweak(looks, "trinitron.curved=0"), "trinitron.curved not taken");
    expect(looks[TRINITRON].flat, "trinitron not flat");
    for p: 0..CRT_LOOKS.count - 1  if p != TRINITRON {
        def := crt_default_look(p);
        expect(!crt_look_differs(*looks[p], *def), tprint("% changed too", CRT_PRESET_NAMES[p]));
    }
    expect(crt_tweaks_text(looks, "crt.", "\n") == "crt.trinitron.curved=0", tprint("got %", crt_tweaks_text(looks, "crt.", "\n")));

    // Values snap to the knob's steps and stay in its range.
    crt_apply_tweak(looks, "pvm.spot=0.4567");
    expect(abs(looks[PVM].spot - 0.46) < 0.0001, tprint("spot snapped to %", looks[PVM].spot));
    crt_apply_tweak(looks, "pvm.vignette=7");
    expect(abs(looks[PVM].vignette - 0.4) < 0.0001, "vignette not clamped");
    crt_apply_tweak(looks, "aged.mask=1");
    expect(looks[AGED].mask == .GRILLE, "mask not set");
    crt_apply_tweak(looks, "aged.white=7234");
    expect(looks[AGED].white_k == 7200, tprint("white %", looks[AGED].white_k));
    crt_apply_tweak(looks, "1084s.phosphor_b=0.8");
    expect(abs(looks[C1084].phosphor[2] - 0.8) < 0.0001 && looks[C1084].phosphor[0] == 0, "phosphor");

    // Anything else is skipped.
    before := looks;
    expect(!crt_apply_tweak(looks, "off.spot=0.5"), "off took a tweak");
    expect(!crt_apply_tweak(looks, "nosuch.spot=0.5"), "unknown TV taken");
    expect(!crt_apply_tweak(looks, "pvm.nosuch=0.5"), "unknown knob taken");
    expect(!crt_apply_tweak(looks, "pvm.spot=lots"), "bad number taken");
    expect(!crt_apply_tweak(looks, "pvm"), "no = taken");
    expect(!any_differs(looks, before), "a skipped tweak changed something");

    // Written and read back (settings.ini's lines and --crt-tweaks), the
    // same looks, with every knob at its top on every TV.
    for p: 1..CRT_LOOKS.count - 1  for k: CRT_KNOBS  crt_knob_set(*looks[p], k, k.hi);
    for form: string.["\n", ","] {
        text := crt_tweaks_text(looks, ifx form == "\n" then "crt." else "", form);
        back := fresh();
        if form == "\n" {
            for line: split(text, "\n")  expect(begins_with(line, "crt.") && crt_apply_tweak(back, slice(line, 4, line.count - 4)), tprint("line % not taken", line));
        } else {
            crt_apply_tweaks(back, text, log = false);
        }
        expect(!any_differs(back, looks), tprint("round trip through % lost something", ifx form == "\n" then "settings.ini" else "--crt-tweaks"));
    }

    if failures { print("% failed\n", failures); exit(1); }
    print("crt_test: all passed (% knobs, % TVs)\n", CRT_KNOBS.count, CRT_LOOKS.count - 1);
}
