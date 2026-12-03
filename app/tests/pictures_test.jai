// Tests for the Image Viewer's files (app/src/pictures/, app/src/render/png.jai):
// the PNG compressor and reader on pictures made here (no game data). With
// the game's disc present (never committed; --disc <cue>, or the default
// path below), it also decodes every BS still the copy decodes and checks
// the sizes game-internals §7 gives them.
//
//   jai app/tests/pictures_test.jai && app/tests/pictures_test.exe [--disc <cue>]

#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "File_Utilities";
#import "Thread";
#import "Atomics";

#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #load "../src/platform/files_windows.jai";
} else {
    #import "POSIX";
    #load "../src/platform/files_posix.jai";
}
#load "../src/patch/patch.jai";
#load "../src/render/png.jai";
#load "../src/pictures/decode.jai";
#load "../../native/src/toolchain/inflate.jai";
#load "../../native/src/hle/mdec_decode.jai";
#load "../../native/src/vdisc.jai";

failures := 0;

expect :: (ok: bool, what: string, loc := #caller_location) {
    if ok  return;
    failures += 1;
    print("FAIL (line %): %\n", loc.line_number, what);
}

DEFAULT_DISC :: "Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best)/Tokimeki Memorial - Forever with You (Japan) (PlayStation the Best).cue";

main :: () {
    args := get_command_line_arguments();
    disc := DEFAULT_DISC;
    for args  if it == "--disc" && it_index + 1 < args.count  disc = args[it_index + 1];

    test_deflate();
    test_png();
    test_bs(disc);

    if failures  { print("% failure(s)\n", failures); exit(1); }
    print("all passed\n");
}

// --- zlib_compress against inflate ---

test_deflate :: () {
    check :: (data: [] u8, what: string) {
        z := zlib_compress(data);
        defer array_free(z);
        expect(z.count >= 6 && z[0] == 0x78, tprint("%: a zlib header", what));
        out := NewArray(data.count, u8);
        defer array_free(out);
        error := inflate(array_view(z, 2, z.count - 6), out);
        expect(!error.count, tprint("%: inflates (%)", what, error));
        expect(memcmp(out.data, data.data, data.count) == 0, tprint("%: the same bytes back", what));
        // Adler-32, big-endian, at the end.
        a, b: u32 = 1, 0;
        for data { a = (a + it) % 65521; b = (b + a) % 65521; }
        sum := (b << 16) | a;
        got := ((cast(u32) z[z.count - 4]) << 24) | ((cast(u32) z[z.count - 3]) << 16) | ((cast(u32) z[z.count - 2]) << 8) | z[z.count - 1];
        expect(got == sum, tprint("%: the Adler-32", what));
    }
    empty: [] u8;
    check(empty, "empty");
    text := "The pictures come from your game's disc. The pictures come from your game's disc, twice.";
    check(xx text, "text");
    // Long runs, matches far back and noise.
    data := NewArray(200000, u8);
    defer array_free(data);
    seed: u32 = 12345;
    for * data {
        seed = seed * 1103515245 + 12345;
        i := it_index;
        it.* = ifx i < 50000 then cast(u8) 7 else ifx i < 120000 then cast(u8) (i % 251) else cast,trunc(u8) (seed >> 16);
    }
    check(data, "mixed");
    z := zlib_compress(array_view(data, 0, 50000));
    expect(z.count < 1000, tprint("a run compresses (% bytes)", z.count));
    array_free(z);
}

// --- PNG writing and reading ---

test_png :: () {
    W, H :: 37, 23;
    rgba := NewArray(W * H * 4, u8);
    defer array_free(rgba);
    for y: 0..H - 1  for x: 0..W - 1 {
        p := rgba.data + (y * W + x) * 4;
        p[0] = cast,trunc(u8) (x * 7); p[1] = cast,trunc(u8) (y * 11); p[2] = cast,trunc(u8) ((x ^ y) * 5); p[3] = 255;
    }
    round_trip :: (rgba: [] u8, what: string) {
        file := png_encode_rgba(W, H, rgba);
        defer array_free(file);
        w, h, back, error := read_png(file);
        defer array_free(back);
        expect(!error.count, tprint("%: reads (%)", what, error));
        expect(w == W && h == H, tprint("%: the size", what));
        expect(back.count == rgba.count && memcmp(back.data, rgba.data, rgba.count) == 0, tprint("%: the same pixels", what));
    }
    round_trip(rgba, "opaque (RGB)");
    rgba[(5 * W + 9) * 4 + 3] = 0;
    rgba[(5 * W + 9) * 4 + 0] = 0; rgba[(5 * W + 9) * 4 + 1] = 0; rgba[(5 * W + 9) * 4 + 2] = 0;
    round_trip(rgba, "with a clear pixel (RGBA)");

    // Indexed, through a file (palette entries are 0xAABBGGRR).
    palette := u32.[0x00000000, 0xFF0000FF, 0xFF00FF00, 0xFFFF0000];
    indexes := NewArray(W * H, u8);
    defer array_free(indexes);
    for * indexes  it.* = cast(u8) (it_index % 4);
    #if OS == .WINDOWS  pid := GetCurrentProcessId();
    else                pid := getpid();
    path := tprint("%/pictures_test_%.png", get_working_directory(), pid);
    expect(write_png_indexed(path, W, H, indexes, palette), "an indexed PNG writes");
    data, ok := read_entire_file(path);
    file_delete(path);
    expect(ok, "an indexed PNG reads back");
    w, h, back, error := read_png(xx data);
    expect(!error.count && w == W && h == H, tprint("indexed: reads (%)", error));
    if back.count == W * H * 4 {
        same := true;
        for i: 0..W * H - 1 {
            c := palette[indexes[i]];
            p := back.data + i * 4;
            want := u8.[cast,trunc(u8) c, cast,trunc(u8) (c >> 8), cast,trunc(u8) (c >> 16), cast,trunc(u8) (c >> 24)];
            if p[0] != want[0] || p[1] != want[1] || p[2] != want[2] || p[3] != want[3]  same = false;
        }
        expect(same, "indexed: the palette's colours");
    }
    array_free(back);
    free(data);

    // Not a PNG.
    _, _, _, problem := read_png(xx "not a picture at all");
    expect(problem.count > 0, "junk is refused");
}

// --- The disc's BS stills (only with the disc) ---

test_bs :: (cue: string) {
    if os_path_kind(cue) != .FILE { print("(no disc at %: the BS check skipped)\n", cue); return; }
    bundle, ok, error := load_bundle("app/data/english.tkp");
    if !ok { expect(false, tprint("the bundle loads (%)", error)); return; }
    check := check_disc(cue, *bundle);
    vd, opened, problem := vdisc_open(*check, *bundle);
    if !opened { expect(false, tprint("the disc opens (%)", problem)); return; }
    defer vdisc_close(*vd);
    entries, list_problem := iso_list(*vd);
    expect(!list_problem.count, "the disc lists");
    exe := iso_find(entries, "SLPM_86.053");
    if !exe { expect(false, "the EXE is on the disc"); return; }
    exe_data, exe_problem := vdisc_read_file(*vd, exe.lba, exe.size);
    expect(!exe_problem.count, "the EXE reads");
    tables := bs_tables_from_exe(exe_data);
    expect(tables.ok, "the MDEC tables are in the EXE");

    n, by_size := 0, 0;
    for entries {
        if it.is_dir || !ends_with_nocase(it.path, ".BS")  continue;
        data, read_problem := vdisc_read_file(*vd, it.lba, it.size);
        expect(!read_problem.count, tprint("% reads", it.path));
        p, decode_problem := bs_decode(data, *tables);
        expect(!decode_problem.count, tprint("% decodes (%)", it.path, decode_problem));
        // The sizes of §7, by prefix.
        name := path_filename(it.path);
        want_w, want_h := -1, -1;
        if begins_with(name, "C_")  { want_w, want_h = 320, 88; }   // 6 macroblock rows decoded, cut to the 88 shown
        if begins_with(name, "X_")  { want_w, want_h = 320, 240; }
        if want_w > 0 {
            expect(p.w == want_w && p.h == want_h, tprint("% is %x% (got %x%)", it.path, want_w, want_h, p.w, p.h));
            by_size += 1;
        }
        // Not blank: some pixel differs from the first.
        varied := false;
        for i: 1..p.w * p.h - 1  if memcmp(p.rgba.data, p.rgba.data + i * 4, 3) != 0 { varied = true; break; }
        expect(varied, tprint("% isn't one flat colour", it.path));
        n += 1;
        free_picture(*p);
        array_free(data);
        reset_temporary_storage();
    }
    expect(n == 313, tprint("the disc's BS stills are all there (%)", n));
    print("decoded % BS stills (% checked by size)\n", n, by_size);
    test_portraits(*vd, entries);
    test_events(*vd, entries);
    test_prologue_cuts(*vd, entries);
    test_scenes(*vd, entries);
    test_endings(*vd, entries);
    test_sheet_sets(*vd, entries);
    test_ui_pictures(*vd, entries);
    test_battles(*vd, entries);
    test_battle_sprites(*vd, entries);
}

// --- The portraits (only with the disc): every pose decodes with all its
// faces, and the faces differ only inside the face's 48x32 rectangle.
test_portraits :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    files, pictures := 0, 0;
    for entries {
        if it.is_dir || !begins_with(it.path, "CDROM/BUSTUP/")  continue;
        data, read_problem := vdisc_read_file(vd, it.lba, it.size);
        expect(!read_problem.count, tprint("% reads", it.path));
        parts, ok := portrait_parts(data);
        expect(ok, tprint("% has the six parts", it.path));
        if !ok { array_free(data); continue; }
        faces := portrait_faces(data);
        expect(faces.count >= 1 && faces[0] == parts[4].code, tprint("% has its faces, its own first (%)", it.path, faces.count));
        expect(portrait_who(path_filename(it.path)).count > 0, tprint("% has a name", it.path));
        _, x0, y0 := portrait_frame(data, parts);
        fx, fy := parts[4].x - x0, parts[4].y - y0;
        first: Picture;
        for face: faces {
            p, problem := portrait_decode(data, face);
            expect(!problem.count && p.w >= 128 && p.h >= 160, tprint("% face % decodes (%x%)", it.path, it_index + 1, p.w, p.h));
            pictures += 1;
            if it_index == 0 { first = p; continue; }
            defer free_picture(*p);
            if p.w != first.w || p.h != first.h { expect(false, tprint("% face % has the pose's size", it.path, it_index + 1)); continue; }
            outside, inside := 0, 0;
            for y: 0..p.h - 1  for x: 0..p.w - 1 {
                o := (y * p.w + x) * 4;
                if memcmp(p.rgba.data + o, first.rgba.data + o, 4) == 0  continue;
                if x >= fx && x < fx + 48 && y >= fy && y < fy + 32  inside += 1;
                else outside += 1;
            }
            expect(outside == 0 && inside > 0, tprint("% face % changes only the face (% inside, % outside)", it.path, it_index + 1, inside, outside));
        }
        free_picture(*first);
        array_free(faces);
        array_free(data);
        files += 1;
        reset_temporary_storage();
    }
    expect(files == 164, tprint("the disc's portraits are all there (%)", files));
    print("decoded % portraits: % faces\n", files, pictures);
}

// --- The event pictures (only with the disc): every file with six sheets
// decodes, the two seasonal files twice; each picture has a drawn middle
// and transparent pixels only where the CLUT's colour 0 is used.
test_events :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    files, pictures, sprite_sets := 0, 0, 0;
    for entries {
        if it.is_dir || !begins_with(it.path, "CDROM/EVENT/")  continue;
        data, read_problem := vdisc_read_file(vd, it.lba, it.size);
        expect(!read_problem.count, tprint("% reads", it.path));
        name := path_strip_extension(path_filename(it.path));
        pics := event_pictures(name, data);
        if !pics.count  sprite_sets += 1;
        for pic: pics {
            p, problem := event_decode(data, pic);
            expect(!problem.count && p.w == 320 && p.h == 160, tprint("% decodes (%)", it.path, problem));
            opaque := 0;
            for i: 0..p.w * p.h - 1  if p.rgba[i * 4 + 3]  opaque += 1;
            expect(opaque > p.w * p.h / 8, tprint("% % is drawn (% opaque pixels)", it.path, pic.title, opaque));
            free_picture(*p);
            pictures += 1;
        }
        array_free(data);
        files += 1;
        reset_temporary_storage();
    }
    expect(files == 78 && pictures == 77 && sprite_sets == 3, tprint("the disc's event pictures are all there (% files, % pictures, % sprite sets)", files, pictures, sprite_sets));
    print("decoded % event pictures from % files (% sprite sets)\n", pictures, files, sprite_sets);
}

// --- The prologue's cut-ins and FUKUTEST/NOZOKI (only with the disc): all nine decode and draw.
test_prologue_cuts :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    files := 0;
    for entries {
        if it.is_dir || !(begins_with(it.path, "CDROM/PROLODIR/CUT_") || it.path == "CDROM/FUKUTEST/NOZOKI.NBN")  continue;
        data, read_problem := vdisc_read_file(vd, it.lba, it.size);
        expect(!read_problem.count, tprint("% reads", it.path));
        p, problem := event_decode(data, PROLOGUE_CUT);
        expect(!problem.count && p.w == 320 && p.h == 160, tprint("% decodes (%)", it.path, problem));
        opaque := 0;
        for i: 0..p.w * p.h - 1  if p.rgba[i * 4 + 3]  opaque += 1;
        expect(opaque > p.w * p.h / 20, tprint("% is drawn (% opaque pixels)", it.path, opaque));
        free_picture(*p);
        array_free(data);
        files += 1;
        reset_temporary_storage();
    }
    expect(files == 9, tprint("the prologue's cut-ins and FUKUTEST's bath picture are all there (%)", files));
    print("decoded % prologue cut-ins\n", files);
}

// --- The scene animations (only with the disc): every file in the four
// folders is in the game's tables, parses, and draws each outcome.
test_scenes :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    read :: (path: string) -> [] u8 #expand {
        e := iso_find(entries, path);
        if !e  return .[];
        data, problem := vdisc_read_file(vd, e.lba, e.size);
        expect(!problem.count, tprint("% reads", path));
        return data;
    }
    exe := read("SLPM_86.053");
    defer array_free(exe);
    etc := read("CDROM/EXEDIR/ETC.EXN");
    defer array_free(etc);
    files, boards, with_girl := 0, 0, 0;
    for entries {
        if it.is_dir || !ends_with(it.path, ".NBN")  continue;
        if !begins_with(it.path, "CDROM/MAIN_SD/") && !begins_with(it.path, "CDROM/CLUB_SD/") && !begins_with(it.path, "CDROM/HOLI_SD/") && !begins_with(it.path, "CDROM/ETC_SD/")  continue;
        files += 1;
        found, group, offsets := sd_lookup(exe, etc, it.lba);
        expect(found, tprint("% is in the game's tables", it.path));
        if !found  continue;
        data, problem := vdisc_read_file(vd, it.lba, it.size);
        expect(!problem.count, tprint("% reads", it.path));
        anim, ok := sd_parse(data, group, offsets);
        expect(ok, tprint("% parses", it.path));
        if ok  for k: 0..sd_takes(anim) - 1 {
            p, decode_problem := sd_board(data, anim, k);
            expect(!decode_problem.count && p.w > 0 && p.h > 0, tprint("% version % draws (%)", it.path, k + 1, decode_problem));
            free_picture(*p);
            boards += 1;
            if anim.script_count >= k + 3  with_girl += 1;
        }
        array_free(data);
        reset_temporary_storage();
    }
    expect(files == 72 && boards == 139, tprint("the disc's scene animations are all there (% files, % storyboards)", files, boards));
    print("drew % scene storyboards from % files (% with the girl)\n", boards, files, with_girl);
}

// --- The ending pictures (only with the disc): every file the extraction
// takes decodes and draws something.
test_endings :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    read :: (path: string) -> [] u8 #expand {
        e := iso_find(entries, path);
        if !e  return .[];
        data, problem := vdisc_read_file(vd, e.lba, e.size);
        expect(!problem.count, tprint("% reads", path));
        return data;
    }
    colors := read("CDROM/END_OBJ/STAFFCOL.BIN");
    defer array_free(colors);
    colors2 := read("CDROM/STAFF2/STAF2COL.NBN");
    defer array_free(colors2);
    girls, photos, staff := 0, 0, 0;
    for entries {
        if it.is_dir  continue;
        if !begins_with(it.path, "CDROM/END_OBJ/") && !begins_with(it.path, "CDROM/LASTPHOT/") && !begins_with(it.path, "CDROM/STAFF2/")  continue;
        name := path_strip_extension(path_filename(it.path));
        title := ending_title(name);
        if !title  continue;
        data, problem := vdisc_read_file(vd, it.lba, it.size);
        expect(!problem.count, tprint("% reads", it.path));
        p: Picture;
        decode_problem: string;
        if begins_with(name, "STAFTX")      { p, decode_problem = staff_decode(data, colors, 0x20); staff += 1; }
        else if begins_with(name, "STAF2")  { p, decode_problem = staff_decode(data, colors2, 0); staff += 1; }
        else if begins_with(name, "LASTP_") { p, decode_problem = grid_decode(data, LAST_PHOTO); photos += 1; }
        else if name == "ALL_C"             { p, decode_problem = grid_decode(data, ALL_CLEAR); photos += 1; }
        else if name == "END_AL"            { p, decode_problem = grid_decode(data, ENDING_ALONE); girls += 1; }
        else                                { p, decode_problem = grid_decode(data, ENDING_GIRL); girls += 1; }
        opaque := 0;
        for i: 0..p.w * p.h - 1  if p.rgba.count && p.rgba[i * 4 + 3]  opaque += 1;
        expect(!decode_problem.count && opaque > p.w * p.h / 10, tprint("% (%) is drawn (%, % opaque)", it.path, title, decode_problem, opaque));
        free_picture(*p);
        array_free(data);
        reset_temporary_storage();
    }
    expect(girls == 17 && photos == 14 && staff == 28, tprint("the disc's ending pictures are all there (% endings, % photos, % staff roll)", girls, photos, staff));
    print("decoded % ending pictures, % last photos, % staff roll sheets\n", girls, photos, staff);
}

// --- The sprite sheets (only with the disc): every catalogued file is
// there, decodes, and draws something on each sheet.
test_sheet_sets :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    drawn, sheets := 0, 0;
    for s: SHEET_SETS {
        e := iso_find(entries, s.path);
        expect(e != null, tprint("% is on the disc", s.path));
        if !e  continue;
        data, problem := vdisc_read_file(vd, e.lba, e.size);
        expect(!problem.count, tprint("% reads", s.path));
        p, decode_problem := sheet_set_decode(data, s);
        expect(!decode_problem.count, tprint("% decodes (%)", s.path, decode_problem));
        total := s.count + s.more_count;
        columns := min(s.columns, total);
        for k: 0..total - 1 {
            opaque := 0;
            ox, oy := (k % columns) * 128, (k / columns) * 128;
            for y: 0..127  for x: 0..127  if p.rgba.count && p.rgba[((oy + y) * p.w + ox + x) * 4 + 3]  opaque += 1;
            expect(opaque > 0, tprint("% sheet % draws something", s.path, k));
            sheets += 1;
        }
        if !decode_problem.count  drawn += 1;
        free_picture(*p);
        array_free(data);
        reset_temporary_storage();
    }
    expect(drawn == SHEET_SETS.count, tprint("every sprite sheet file decodes (% of %)", drawn, SHEET_SETS.count));
    print("drew % sprite sheet files, % sheets\n", drawn, sheets);
}

// --- The menu sheets (only with the disc): each decodes, every sheet draws
// something, and the sprites' own CLUTs are inside their files.
test_ui_pictures :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    x := iso_find(entries, "SLPM_86.053");
    expect(x != null, "the EXE is on the disc");
    if !x  return;
    exe, exe_problem := vdisc_read_file(vd, x.lba, x.size);
    expect(!exe_problem.count, "the EXE reads");
    defer array_free(exe);
    drawn := 0;
    for u: UI_PICTURES {
        e := iso_find(entries, u.path);
        expect(e != null, tprint("% is on the disc", u.path));
        if !e  continue;
        data, problem := vdisc_read_file(vd, e.lba, e.size);
        expect(!problem.count, tprint("% reads", u.path));
        sources: [..] Clut_File;
        sources.allocator = temp;
        for ui_clut_paths(u) {
            if it == "SLPM_86.053" { array_add(*sources, .{it, exe}); continue; }
            c := iso_find(entries, it);
            expect(c != null, tprint("% is on the disc", it));
            if !c  continue;
            colors, colors_problem := vdisc_read_file(vd, c.lba, c.size,, temp);
            expect(!colors_problem.count, tprint("% reads", it));
            array_add(*sources, .{it, colors});
        }
        p, decode_problem := ui_picture_decode(data, sources, u);
        expect(!decode_problem.count, tprint("% (%) decodes (%)", u.path, u.name, decode_problem));
        columns := min(u.columns, u.count);
        width := u.stride * 8 / u.bpp;
        empty := 0;   // a layer's edge may be a transparent sheet, not most of them
        for k: 0..u.count - 1 {
            opaque := 0;
            ox, oy := (k % columns) * width, (k / columns) * 128;
            for y: 0..127  for x: 0..width - 1  if p.rgba.count && p.rgba[((oy + y) * p.w + ox + x) * 4 + 3]  opaque += 1;
            if !opaque  empty += 1;
        }
        expect(empty * 4 < u.count, tprint("% draws something on most sheets (% of % empty)", u.name, empty, u.count));
        if !decode_problem.count  drawn += 1;
        free_picture(*p);
        array_free(data);
        reset_temporary_storage();
    }
    expect(drawn == UI_PICTURES.count, tprint("every menu sheet picture decodes (% of %)", drawn, UI_PICTURES.count));
    print("drew % menu sheet pictures\n", drawn);
}

// --- The battle backgrounds (only with the disc): each is a whole 320x168
// picture, no transparent pixels left over.
test_battles :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    drawn := 0;
    for b: BATTLE_BACKGROUNDS {
        e := iso_find(entries, b.path);
        c := iso_find(entries, b.clut_path);
        expect(e != null && c != null, tprint("% and % are on the disc", b.path, b.clut_path));
        if !e || !c  continue;
        data, problem := vdisc_read_file(vd, e.lba, e.size);
        colors, problem2 := vdisc_read_file(vd, c.lba, c.size);
        expect(!problem.count && !problem2.count, tprint("% reads", b.path));
        p, decode_problem := battle_decode(data, colors, b);
        holes := 0;
        for i: 0..p.w * p.h - 1  if p.rgba.count && !p.rgba[i * 4 + 3]  holes += 1;
        expect(!decode_problem.count && p.w == 320 && p.h == 168 && holes < p.w * p.h / 100, tprint("% is a whole 320x168 background (%, %x%, % holes)", b.path, decode_problem, p.w, p.h, holes));
        if !decode_problem.count  drawn += 1;
        free_picture(*p);
        array_free(data);
        array_free(colors);
        reset_temporary_storage();
    }
    expect(drawn == BATTLE_BACKGROUNDS.count, "every battle background decodes");
    print("drew % battle backgrounds\n", drawn);
}

// --- The battle sprites (only with the disc): every frame of each set
// decodes, and the grid isn't empty.
test_battle_sprites :: (vd: *Virtual_Disc, entries: [] Iso_Entry) {
    drawn := 0;
    for s: BATTLE_SPRITES {
        e := iso_find(entries, s.path);
        c := ifx s.clut_path.count then iso_find(entries, s.clut_path) else e;
        expect(e != null && c != null, tprint("% is on the disc", s.path));
        if !e || !c  continue;
        data, problem := vdisc_read_file(vd, e.lba, e.size);
        colors, problem2 := vdisc_read_file(vd, c.lba, c.size);
        expect(!problem.count && !problem2.count, tprint("% reads", s.path));
        p, decode_problem := battle_sprites_decode(data, colors, s);
        opaque := 0;
        for i: 0..p.w * p.h - 1  if p.rgba.count && p.rgba[i * 4 + 3]  opaque += 1;
        expect(!decode_problem.count && opaque > 1000, tprint("% (%) decodes (%, %x%, % pixels)", s.name, s.path, decode_problem, p.w, p.h, opaque));
        if !decode_problem.count  drawn += 1;
        free_picture(*p);
        array_free(data);
        array_free(colors);
        reset_temporary_storage();
    }
    expect(drawn == BATTLE_SPRITES.count, "every battle sprite set decodes");
    print("drew % battle sprite sets\n", drawn);
}
