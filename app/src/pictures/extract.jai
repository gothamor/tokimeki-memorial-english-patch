// Decoding the pictures off the disc (pictures/library.jai has the layout).
// Runs on a Task after the launcher patched the disc or built the PC
// version, or from the Image Viewer's button; never in the patch engine or
// the CLI. The disc is opened read-only through the virtual disc
// (native/src/vdisc.jai), which applies the English patch as it reads: the
// translated pictures come out in English.

Pictures_Task :: struct {
    #as using task: Task;
    disc_path: string;   // heap
    bundle:    *Bundle;
    folder:    string;   // heap
    done:      s64;      // pictures handled so far (progress)
    total:     s64;
    written:   s64;
    skipped:   s64;      // pictures that didn't decode (problems says why)
    problems:  [..] string;   // heap
    cancel:    bool;
    ok:        bool;
    error:     string;   // heap
}

start_pictures_extract :: (disc_path: string, bundle: *Bundle) -> *Pictures_Task {
    t := New(Pictures_Task);
    t.disc_path = copy_string(disc_path);
    t.bundle = bundle;
    t.folder = copy_string(pictures_folder());
    task_start(t, pictures_extract_work);
    return t;
}

free_pictures_task :: (t: *Pictures_Task) {
    free(t.disc_path);
    free(t.folder);
    free(t.error);
    for t.problems  free(it);
    array_free(t.problems);
    free(t);
}

pictures_extract_fraction :: (t: *Pictures_Task) -> float {
    if t.total <= 0  return 0;
    return clamp(cast(float) t.done / cast(float) t.total, 0, 1);
}

// The category of a BS still, by its folder and name (game-internals §7:
// the sizes each prefix is drawn at).
bs_category :: (path: string) -> string {
    name := path_name(path);
    if begins_with(path, "CDROM/PROLODIR/")  return "Prologue";
    if begins_with(path, "CDROM/BS/") {
        if begins_with(name, "C_")  return "Main screen";   // 320x88, the main screen's scene strip
        if begins_with(name, "D_")  return "Dates";
        if begins_with(name, "I_")  return "Events";
        if begins_with(name, "P_")  return "Prologue";
        if begins_with(name, "X_")  return "Specials";      // 320x240
    }
    if begins_with(path, "CDROM/TACO/")  return "Specials";   // the shooter's attract pictures (BS version 3)
    if begins_with(path, "CDROM/NAME_ENT/") || begins_with(path, "CDROM/FUKUTEST/")  return "Menus";
    return "Other";
}

#scope_file

pictures_extract_work :: (task: *Task) {
    t := cast(*Pictures_Task) task;
    defer reset_temporary_storage();
    fail :: (message: string) #expand { t.error = copy_string(message); return,invoker; }

    if !t.folder.count  fail("There's no folder to keep the pictures in.");
    check := check_disc(t.disc_path, t.bundle);   // in temporary storage: nothing to free
    vd, ok, error := vdisc_open(*check, t.bundle);
    if !ok  fail(error);
    defer vdisc_close(*vd);
    entries, problem := iso_list(*vd);
    if problem  fail(problem);

    // A library without pictures.ini is never shown, so it goes first.
    ini_path := path_combine(t.folder, "pictures.ini");
    os_make_directory(t.folder);
    if os_path_kind(ini_path) == .FILE && !os_delete_file(ini_path)  fail(tprint("Couldn't replace %: %", ini_path, os_error_string()));
    for PICTURE_CATEGORIES  os_make_directory(path_combine(t.folder, it));

    ini: String_Builder;   // on the heap: each picture's temporary memory is released after it
    defer free_buffers(*ini);
    print_to_builder(*ini, "format=%\n", PICTURES_FORMAT);

    exe_entry := iso_find(entries, GAME_EXE);
    if !exe_entry  fail("The game's program (SLPM_86.053) isn't on the disc.");
    exe, exe_problem := vdisc_read_file(*vd, exe_entry.lba, exe_entry.size);
    if exe_problem  fail(exe_problem);
    defer array_free(exe);
    tables := bs_tables_from_exe(exe);

    stills: [..] *Iso_Entry;
    stills.allocator = temp;
    for * entries  if !it.is_dir && ends_with(it.path, ".BS")  array_add(*stills, it);
    tims: [..] *Iso_Entry;
    tims.allocator = temp;
    for * entries  if !it.is_dir && ends_with(it.path, ".TIM")  array_add(*tims, it);
    portraits: [..] *Iso_Entry;
    portraits.allocator = temp;
    for * entries  if !it.is_dir && begins_with(it.path, "CDROM/BUSTUP/") && ends_with(it.path, ".BIN")  array_add(*portraits, it);
    events: [..] *Iso_Entry;
    events.allocator = temp;
    for * entries  if !it.is_dir && begins_with(it.path, "CDROM/EVENT/") && ends_with(it.path, ".BIN")  array_add(*events, it);
    cuts: [..] *Iso_Entry;   // the prologue's cut-ins: event pictures with the CLUT after the sheets
    cuts.allocator = temp;
    for * entries  if !it.is_dir && ((begins_with(it.path, "CDROM/PROLODIR/CUT_") && ends_with(it.path, ".NBN")) || it.path == "CDROM/FUKUTEST/NOZOKI.NBN")  array_add(*cuts, it);
    scenes: [..] *Iso_Entry;
    scenes.allocator = temp;
    for * entries  if !it.is_dir && ends_with(it.path, ".NBN") && (begins_with(it.path, "CDROM/MAIN_SD/") || begins_with(it.path, "CDROM/CLUB_SD/") || begins_with(it.path, "CDROM/HOLI_SD/") || begins_with(it.path, "CDROM/ETC_SD/"))  array_add(*scenes, it);
    etc: [] u8;
    etc_entry := iso_find(entries, "CDROM/EXEDIR/ETC.EXN");
    if etc_entry {
        etc_problem: string;
        etc, etc_problem = vdisc_read_file(*vd, etc_entry.lba, etc_entry.size);
        if etc_problem  fail(etc_problem);
    }
    defer array_free(etc);
    endings: [..] *Iso_Entry;
    endings.allocator = temp;
    for * entries  if !it.is_dir && ending_title(path_strip_extension(path_name(it.path))) && (begins_with(it.path, "CDROM/END_OBJ/") || begins_with(it.path, "CDROM/LASTPHOT/") || begins_with(it.path, "CDROM/STAFF2/"))  array_add(*endings, it);
    t.total = stills.count + tims.count + portraits.count + events.count + cuts.count + scenes.count + endings.count + SHEET_SETS.count + UI_PICTURES.count + BATTLE_BACKGROUNDS.count + BATTLE_SPRITES.count + SPORTS_CARDS.count + SAVE_ICON_COUNT;

    // One picture into the library (consumes p).
    save :: (p: *Picture, category: string, name: string, title: string, source: string, offset: s64) #expand {
        defer free_picture(p);
        file := path_combine(category, tprint("%.png", name));
        out := path_combine(t.folder, file);
        if !write_png_rgba(out, p.w, p.h, p.rgba)  fail(tprint("Couldn't write %.", out));
        print_to_builder(*ini, "pic=%|%|%|%|%|%|%\n", category, file, title, p.w, p.h, source, offset);
        t.written += 1;
    }
    skip :: (what: string, why: string) #expand {
        array_add(*t.problems, sprint("%: %", what, why));
        t.skipped += 1;
    }

    // --- The BS stills: the scenes behind the dialogue.
    for e: stills {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        p, decode_problem := bs_decode(data, *tables);
        array_free(data);
        if decode_problem { skip(e.path, decode_problem); continue; }
        name := path_strip_extension(path_name(e.path));
        save(*p, bs_category(e.path), name, name, e.path, 0);
    }

    // --- The portraits: each pose with every face it has.
    for e: portraits {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        faces := portrait_faces(data);
        defer array_free(faces);
        if !faces.count { skip(e.path, "not a portrait file"); continue; }
        name := path_strip_extension(path_name(e.path));
        who := portrait_who(name);
        pose := ifx who then slice(name, 2, name.count - 2) else name;
        for face: faces {
            p, decode_problem := portrait_decode(data, face);
            if decode_problem { skip(e.path, decode_problem); break; }
            title := ifx who then tprint("% %, face %", who, pose, it_index + 1) else tprint("%, face %", name, it_index + 1);
            save(*p, "Portraits", tprint("%_%", name, formatInt(it_index + 1, minimum_digits = 2)), title, e.path, portrait_offset(face));
        }
    }

    // --- The event pictures (a file with fewer than six sheets is a sprite set: none).
    for e: events {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        name := path_strip_extension(path_name(e.path));
        who := ifx begins_with(name, "EV_") then portrait_who(slice(name, 3, 2)) else "";
        for pic: event_pictures(name, data) {
            p, decode_problem := event_decode(data, pic);
            if decode_problem { skip(e.path, decode_problem); break; }
            title := ifx who then tprint("% event %", who, slice(name, 5, name.count - 5))
                     else ifx begins_with(name, "NOZOKI") then tprint("Camp bath %", slice(name, 6, name.count - 6))
                     else name;
            file := name;
            if pic.title.count {
                title = tprint("% (%)", title, pic.title);
                file = tprint("%_%", name, to_upper_copy(pic.title,, temp));
            }
            save(*p, "Events", file, title, e.path, pic.sheets);
        }
    }

    for e: cuts {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        p, decode_problem := event_decode(data, PROLOGUE_CUT);
        if decode_problem { skip(e.path, decode_problem); continue; }
        name := path_strip_extension(path_name(e.path));
        if name == "NOZOKI"  save(*p, "Events", "NOZOKI", "Camp bath (FUKUTEST)", e.path, 0);
        else  save(*p, "Prologue", name, tprint("Prologue cut-in %", slice(name, 4, name.count - 4)), e.path, 0);
    }

    // --- The scene animations: each outcome as a storyboard. A file with a
    // W twin is the summer uniform, the W file the winter one.
    for e: scenes {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        found, group, offsets := sd_lookup(exe, etc, e.lba);
        if !found { skip(e.path, "not in the game's tables"); continue; }
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        anim, ok := sd_parse(data, group, offsets);
        if !ok { skip(e.path, "not a scene animation"); continue; }
        name := path_strip_extension(path_name(e.path));
        number := ifx name.count >= 6 then slice(name, 4, 2) else name;
        season := "";
        if ends_with(name, "W")  season = " (winter)";
        else if iso_find(entries, tprint("%W.NBN", path_strip_extension(e.path)))  season = " (summer)";
        takes := sd_takes(anim);
        for k: 0..takes - 1 {
            p, decode_problem := sd_board(data, anim, k);
            if decode_problem { skip(e.path, decode_problem); break; }
            title := ifx takes > 1 then tprint("% %, version %%", SD_GROUPS[group].title, number, k + 1, season)
                     else tprint("% %%", SD_GROUPS[group].title, number, season);
            file := ifx takes > 1 then tprint("%_%", name, k + 1) else name;
            save(*p, "Animations", file, title, e.path, anim.sheets[0]);
        }
    }

    // --- The ending pictures: the girl at the tree, the ending alone, the
    // last photos and the staff roll's pictures (END_TREE and RUNNING are
    // layers over other pictures: not drawn alone).
    staff_colors: [2] [] u8;   // STAFFCOL.BIN, STAF2COL.NBN
    for path, k: string.["CDROM/END_OBJ/STAFFCOL.BIN", "CDROM/STAFF2/STAF2COL.NBN"] {
        e := iso_find(entries, path);
        if !e  continue;
        problem: string;
        staff_colors[k], problem = vdisc_read_file(*vd, e.lba, e.size);
        if problem  fail(problem);
    }
    defer for staff_colors  array_free(it);
    for e: endings {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        name := path_strip_extension(path_name(e.path));
        p: Picture;
        decode_problem: string;
        offset := 0;
        if begins_with(name, "STAFTX")      p, decode_problem = staff_decode(data, staff_colors[0], 0x20);
        else if begins_with(name, "STAF2")  p, decode_problem = staff_decode(data, staff_colors[1], 0);
        else {
            grid := ifx begins_with(name, "LASTP_") then LAST_PHOTO else ifx name == "ALL_C" then ALL_CLEAR
                    else ifx name == "END_AL" then ENDING_ALONE else ENDING_GIRL;
            p, decode_problem = grid_decode(data, grid);
            offset = grid.sheets;
        }
        if decode_problem { skip(e.path, decode_problem); continue; }
        save(*p, "Endings", name, ending_title(name), e.path, offset);
    }

    // --- Sprite sheets: the stage shows', the scenes' props, the prologue's
    // pictures and some menus, each file's sheets side by side.
    for s: SHEET_SETS {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        e := iso_find(entries, s.path);
        if !e { skip(s.path, "not on this disc"); continue; }
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        p, decode_problem := sheet_set_decode(data, s);
        if decode_problem { skip(s.path, decode_problem); continue; }
        save(*p, s.category, path_strip_extension(path_name(s.path)), s.title, s.path, s.first);
    }

    // --- Menu and minigame sheets whose sprites pick their own colours (some from the EXE).
    for u: UI_PICTURES {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        e := iso_find(entries, u.path);
        if !e { skip(u.path, "not on this disc"); continue; }
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        sources: [..] Clut_File;
        sources.allocator = temp;
        missing := "";
        for ui_clut_paths(u) {
            if it == GAME_EXE { array_add(*sources, .{it, exe}); continue; }
            c := iso_find(entries, it);
            if !c { missing = it; break; }
            colors, colors_problem := vdisc_read_file(*vd, c.lba, c.size,, temp);
            if colors_problem  fail(colors_problem);
            array_add(*sources, .{it, colors});
        }
        if missing { skip(u.path, tprint("% is not on this disc", missing)); continue; }
        p, decode_problem := ui_picture_decode(data, sources, u);
        if decode_problem { skip(u.path, decode_problem); continue; }
        save(*p, u.category, u.name, u.title, u.path, UI_SHEETS[u.first].base);
    }

    // --- The school trip's battle backgrounds.
    for b: BATTLE_BACKGROUNDS {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        e := iso_find(entries, b.path);
        c := iso_find(entries, b.clut_path);
        if !e || !c { skip(b.path, "not on this disc"); continue; }
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        colors := data;
        if c != e {
            colors, read_problem = vdisc_read_file(*vd, c.lba, c.size);
            if read_problem  fail(read_problem);
        }
        defer if c != e  array_free(colors);
        p, decode_problem := battle_decode(data, colors, b);
        if decode_problem { skip(b.path, decode_problem); continue; }
        save(*p, "Battles", path_strip_extension(path_name(b.path)), b.title, b.path, b.frames);
    }
    for s: BATTLE_SPRITES {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        e := iso_find(entries, s.path);
        c := ifx s.clut_path.count then iso_find(entries, s.clut_path) else e;
        if !e || !c { skip(s.path, "not on this disc"); continue; }
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        defer array_free(data);
        colors := data;
        if c != e {
            colors, read_problem = vdisc_read_file(*vd, c.lba, c.size);
            if read_problem  fail(read_problem);
        }
        defer if c != e  array_free(colors);
        p, decode_problem := battle_sprites_decode(data, colors, s);
        if decode_problem { skip(s.path, decode_problem); continue; }
        save(*p, "Battles", s.name, s.title, s.path, s.frames);
    }

    // --- TIM files.
    for e: tims {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        p, decode_problem := tim_decode(data);
        array_free(data);
        if decode_problem { skip(e.path, decode_problem); continue; }
        name := path_strip_extension(path_name(e.path));
        save(*p, "Other", name, name, e.path, 0);
    }

    // --- The sports day's instruction cards.
    for card, k: SPORTS_CARDS {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        e := iso_find(entries, card.file);
        if !e { skip(card.file, "not on the disc"); continue; }
        data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
        if read_problem  fail(read_problem);
        p, decode_problem := tile_card_decode(data, card);
        array_free(data);
        if decode_problem { skip(card.file, decode_problem); continue; }
        name := tprint("%_%", path_strip_extension(path_name(card.file)), k + 1);
        save(*p, "Sports day", name, card.title, card.file, card.tiles);
    }

    // --- The memory card icons.
    for k: 0..SAVE_ICON_COUNT - 1 {
        if t.cancel  return;
        defer t.done += 1;
        auto_release_temp();
        p, decode_problem := save_icon_decode(exe, k);
        if decode_problem { skip(tprint("icon %", k + 1), decode_problem); continue; }
        name := tprint("ICON_%", formatInt(k + 1, minimum_digits = 2));
        save(*p, "Save icons", name, tprint("Save icon %", k + 1), GAME_EXE, SAVE_ICON_TABLE + 4 * k);
    }

    // Last: the list, so a library is only ever shown whole.
    part := tprint("%.part", ini_path);
    if !write_entire_file(part, builder_to_string(*ini,, temp))  fail(tprint("Couldn't write %.", part));
    if !os_move_replace(part, ini_path)  fail(tprint("Couldn't write %: %", ini_path, os_error_string()));
    t.ok = true;
}
