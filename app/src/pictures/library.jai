// The launcher's picture library: the game's pictures, decoded off the
// player's disc by pictures/extract.jai into PNG files, browsed by the
// desktop's Image Viewer (ui/desk/apps/pictures.jai). A launcher feature
// only, like the music: the Python patcher, the bundle and the patched
// output never see it.
//
//   %LOCALAPPDATA%\TokimekiPatcher\Pictures\
//     <Category>\NAME.png   one picture (plain PNG: Windows opens them too)
//     pictures.ini          what's there; written last
//
// pictures.ini: `format=N`, then one line a picture:
//   pic=Category|Category\NAME.png|title|width|height|disc file|offset
//
// docs/native-app.md "Image Viewer", docs/game-internals.md §7.

PICTURES_FORMAT :: 20;   // pictures.ini's `format`: a library of another format is extracted again

Picture_Entry :: struct {
    category: string;   // heap
    file:     string;   // heap, relative to the library's folder
    title:    string;   // heap
    w, h:     s64;
    source:   string;   // heap: the disc file it came from
    offset:   s64;      // where in that file
}

Picture_Library :: struct {
    folder:     string;   // heap: ...\Pictures, "" when nothing can be kept (the screenshot harness)
    loaded:     bool;     // pictures.ini read (or found missing)
    ok:         bool;     // a current library is there
    entries:    [..] Picture_Entry;
    categories: [..] string;   // in PICTURE_CATEGORIES' order; views of the entries' strings
}

// The categories, in the viewer's order.
PICTURE_CATEGORIES :: string.["Main screen", "Dates", "Events", "Portraits", "Animations", "Endings", "Sprite sheets", "Battles", "Minigames", "Prologue", "Specials", "Menus", "Sports day", "Save icons", "Other"];

pictures_dir_override: string;   // --pictures (development): another folder

pictures_folder :: () -> string {
    if pictures_dir_override.count  return pictures_dir_override;
    if !app.settings_path.count  return "";
    local := app_folder(.LOCAL);
    if !local.count  return "";
    return path_combine(path_combine(local, "TokimekiPatcher"), "Pictures");
}

picture_library_free :: (lib: *Picture_Library) {
    for lib.entries { free(it.category); free(it.file); free(it.title); free(it.source); }
    array_reset(*lib.entries);
    array_reset(*lib.categories);
    lib.ok = false;
}

// Reads pictures.ini (on the UI thread: a small local file, once).
picture_library_load :: (lib: *Picture_Library) {
    picture_library_free(lib);
    lib.loaded = true;
    free(lib.folder);
    lib.folder = copy_string(pictures_folder());
    if !lib.folder.count  return;
    text, ok := read_entire_file(path_combine(lib.folder, "pictures.ini"), log_errors = false);
    if !ok  return;
    defer free(text);
    format := -1;
    for line: split(text, "\n",, allocator = temp) {
        l := trim(line);
        eq := find_index_from_left(l, #char "=");
        if eq < 0  continue;
        key := slice(l, 0, eq);
        value := slice(l, eq + 1, l.count - eq - 1);
        if key == "format"  format = string_to_int(value);
        if key != "pic"  continue;
        f := split(value, "|",, allocator = temp);
        if f.count < 7  continue;
        e: Picture_Entry;
        e.category = copy_string(f[0]);
        e.file = copy_string(f[1]);
        e.title = copy_string(f[2]);
        e.w = string_to_int(f[3]);
        e.h = string_to_int(f[4]);
        e.source = copy_string(f[5]);
        e.offset = string_to_int(f[6]);
        array_add(*lib.entries, e);
    }
    lib.ok = format == PICTURES_FORMAT && lib.entries.count > 0;
    if !lib.ok { picture_library_free(lib); return; }
    quick_sort(lib.entries, picture_order);
    for c: PICTURE_CATEGORIES  for lib.entries  if it.category == c { array_add(*lib.categories, c); break; }
}

picture_category_rank :: (category: string) -> s64 {
    for PICTURE_CATEGORIES  if it == category  return it_index;
    return PICTURE_CATEGORIES.count;
}

picture_order :: (a: Picture_Entry, b: Picture_Entry) -> s64 {
    ra, rb := picture_category_rank(a.category), picture_category_rank(b.category);
    if ra != rb  return ra - rb;
    return compare_nocase(a.file, b.file);   // by file: a portrait's faces in order (HU02_01, HU02_02, ...)
}

picture_path :: (lib: *Picture_Library, e: *Picture_Entry) -> string {
    return path_combine(lib.folder, e.file);
}

// Development: TokimekiPatcher.exe --pictures extract <disc> <dir>
//                                  --pictures list <dir>
//                                  --pictures decode <SLPM_86.053> <file.BS|.TIM> <out.png>
// The same code as the Image Viewer, without a window.
pictures_dev_mode :: (args: [] string) -> s32 {
    if args.count < 4 { print("usage: --pictures extract <disc> <dir> | list <dir> | decode <exe> <file> <out.png>\n"); return 2; }
    what := args[2];
    if what == "extract" {
        if args.count < 5  return 2;
        pictures_dir_override = copy_string(path_absolute(args[4]));
        bundle, ok, error := load_bundle();
        if !ok { print("bundle: %\n", error); return 1; }
        started := seconds_since_init();
        t := start_pictures_extract(args[3], *bundle);
        while !task_finished(t)  sleep_milliseconds(50);
        if !t.ok { print("Failed: %\n", t.error); return 1; }
        print("Extracted % pictures to % in % s (% skipped)\n", t.written, t.folder, seconds_since_init() - started, t.skipped);
        for t.problems  print("  %\n", it);
        return 0;
    }
    if what == "list" {
        pictures_dir_override = copy_string(path_absolute(args[3]));
        lib: Picture_Library;
        picture_library_load(*lib);
        if !lib.ok { print("No library in %\n", pictures_dir_override); return 1; }
        for lib.entries  print("[%] % %x% (% +0x%)\n", it.category, it.title, it.w, it.h, it.source, formatInt(it.offset, base = 16));
        return 0;
    }
    if what == "decode" && args.count >= 6 {
        exe, exe_ok := read_entire_file(args[3]);
        data, ok := read_entire_file(args[4]);
        if !exe_ok || !ok { print("Couldn't read the files.\n"); return 1; }
        tables := bs_tables_from_exe(xx exe);
        p: Picture;
        problem: string;
        if ends_with_nocase(args[4], ".TIM")  p, problem = tim_decode(xx data);
        else                                  p, problem = bs_decode(xx data, *tables);
        if problem { print("%\n", problem); return 1; }
        if !write_png_rgba(args[5], p.w, p.h, p.rgba) { print("Couldn't write %\n", args[5]); return 1; }
        print("% %x%\n", args[5], p.w, p.h);
        return 0;
    }
    return 2;
}
