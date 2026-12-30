// The Image Viewer's shared state: the library, the copy off the disc, the
// thumbnails, and loading one picture (each on a Task: files are never
// read on the UI thread, ui/tasks.jai). The window is
// ui/desk/apps/pictures.jai.

pictures: struct {
    lib:      Picture_Library;
    extract:  *Pictures_Task;
    thumbs:   Thumb_Cache;
}

// --- The copy off the disc ---

// After the launcher patched the disc or built the PC version: decode the
// pictures, unless they're there already. `disc_path` is what check_disc takes.
pictures_extract_after :: (disc_path: string) {
    if !pictures.lib.loaded  picture_library_load(*pictures.lib);
    if pictures.lib.ok || pictures.extract || !disc_path.count || !pictures_folder().count  return;
    pictures.extract = start_pictures_extract(disc_path, *app.bundle);
}

// Each frame: the copy's end.
pictures_poll :: () {
    if pictures.extract && task_finished(pictures.extract) {
        t := pictures.extract;
        pictures.extract = null;
        if t.ok {
            thumbs_reset(*pictures.thumbs);
            picture_library_load(*pictures.lib);
            for desk.wins  if it.kind == .IMAGE_VIEWER && it.pics  pictures_view_reset(it.pics);
            n := pictures.lib.entries.count;
            if n  nat_say(tprint("I extracted the game's pictures from your disc: % of them. Open the Image Viewer on the desktop to look ♥", n), important = true);
        } else if !t.cancel {
            desk_message(.ERROR, "Image Viewer", tprint("Couldn't extract the pictures from the disc.\n%", t.error));
        }
        free_pictures_task(t);
    }
    thumbs_poll(*pictures.thumbs);
}

pictures_shutdown :: () {
    if pictures.extract {
        pictures.extract.cancel = true;
        while !task_finished(pictures.extract)  sleep_milliseconds(5);
        free_pictures_task(pictures.extract);
        pictures.extract = null;
    }
    thumbs_reset(*pictures.thumbs);
}

// --- Thumbnails ---
// Each picture of the library shrunk (or, a tiny one, enlarged) to fit
// THUMB_W x THUMB_H, made in order on one Task and packed by the UI into
// pages of THUMB_COLS x THUMB_ROWS cells: one texture a page.

THUMB_W    :: 160;
THUMB_H    :: 120;
THUMB_COLS :: 8;
THUMB_ROWS :: 8;
PAGE_W     :: THUMB_W * THUMB_COLS;
PAGE_H     :: THUMB_H * THUMB_ROWS;

Thumb :: struct {
    page:  s32;     // its page's image id (0: not made yet)
    x, y:  s64;     // its cell's corner on the page
    w, h:  s64;     // its size there
    failed: bool;   // the file couldn't be read
}

Thumb_Result :: struct { w, h: s64; rgba: [] u8; failed: bool; }

Thumb_Task :: struct {
    #as using task: Task;
    paths:   [..] string;   // heap
    results: [] Thumb_Result;
    done:    s64;           // results made so far (atomic_add)
    cancel:  bool;
}

Thumb_Cache :: struct {
    task:     *Thumb_Task;
    for_lib:  bool;          // started for the library as it is
    thumbs:   [..] Thumb;    // parallel to pictures.lib.entries
    pages:    [..] s32;
    uploaded: s64;
}

// The library's thumbnails, started when first asked for.
thumbs_want :: (c: *Thumb_Cache) {
    if c.for_lib || !pictures.lib.ok  return;
    c.for_lib = true;
    t := New(Thumb_Task);
    for * pictures.lib.entries  array_add(*t.paths, copy_string(picture_path(*pictures.lib, it)));
    t.results = NewArray(t.paths.count, Thumb_Result);
    array_resize(*c.thumbs, t.paths.count);
    c.uploaded = 0;
    c.task = t;
    task_start(t, thumbs_work);
}

thumbs_reset :: (c: *Thumb_Cache) {
    if c.task {
        c.task.cancel = true;
        while !task_finished(c.task)  sleep_milliseconds(2);
        thumb_task_free(c.task);
        c.task = null;
    }
    for c.pages  renderer_free_image(it);
    array_reset(*c.pages);
    array_reset(*c.thumbs);
    c.uploaded = 0;
    c.for_lib = false;
}

thumbs_poll :: (c: *Thumb_Cache) {
    t := c.task;
    if !t  return;
    done := t.done;
    while c.uploaded < done {
        i := c.uploaded;
        r := *t.results[i];
        th := *c.thumbs[i];
        if r.failed || !r.rgba.count { th.failed = true; }
        else {
            page := i / (THUMB_COLS * THUMB_ROWS);
            while c.pages.count <= page {
                blank := NewArray(PAGE_W * PAGE_H * 4, u8,, temp);
                array_add(*c.pages, renderer_create_image(PAGE_W, PAGE_H, blank.data));
            }
            cell := i % (THUMB_COLS * THUMB_ROWS);
            th.page = c.pages[page];
            th.x = (cell % THUMB_COLS) * THUMB_W;
            th.y = (cell / THUMB_COLS) * THUMB_H;
            th.w = r.w;
            th.h = r.h;
            renderer_update_image(th.page, th.x, th.y, r.w, r.h, r.rgba.data, r.w * 4);
            array_free(r.rgba);
            r.rgba = .[];
        }
        c.uploaded += 1;
    }
    if c.uploaded == t.results.count && task_finished(t) {
        thumb_task_free(t);
        c.task = null;
    }
}

thumb_task_free :: (t: *Thumb_Task) {
    for t.paths  free(it);
    array_free(t.paths);
    for t.results  array_free(it.rgba);
    array_free(t.results);
    free(t);
}

thumbs_work :: (task: *Task) {
    t := cast(*Thumb_Task) task;
    for path, i: t.paths {
        if t.cancel  break;
        r := *t.results[i];
        data, ok := read_entire_file(path, log_errors = false);
        if ok {
            w, h, rgba, problem := read_png(xx data);
            free(data);
            if !problem {
                r.w, r.h, r.rgba = shrink_to_fit(w, h, rgba, THUMB_W, THUMB_H);
                array_free(rgba);
            } else r.failed = true;
        } else r.failed = true;
        reset_temporary_storage();
        atomic_add(*t.done, 1);
    }
}

// A picture made to fit w_max x h_max: averaged down, or a tiny one
// enlarged by whole pixels (save icons stay sharp).
shrink_to_fit :: (w: s64, h: s64, rgba: [] u8, w_max: s64, h_max: s64) -> s64, s64, [] u8 {
    if w <= 0 || h <= 0  return 0, 0, .[];
    if w <= w_max && h <= h_max {
        k := max(1, min(w_max / w, h_max / h));
        out := NewArray(w * k * h * k * 4, u8);
        for y: 0..h * k - 1  for x: 0..w * k - 1
            memcpy(out.data + (y * w * k + x) * 4, rgba.data + ((y / k) * w + x / k) * 4, 4);
        return w * k, h * k, out;
    }
    scale := min(cast(float) w_max / w, cast(float) h_max / h);
    tw := max(1, cast(s64) (w * scale + 0.5));
    th := max(1, cast(s64) (h * scale + 0.5));
    out := NewArray(tw * th * 4, u8);
    for ty: 0..th - 1  for tx: 0..tw - 1 {
        x0 := tx * w / tw; x1 := max(x0 + 1, (tx + 1) * w / tw);
        y0 := ty * h / th; y1 := max(y0 + 1, (ty + 1) * h / th);
        sum: [4] s64;
        alpha_sum: s64;
        for y: y0..y1 - 1  for x: x0..x1 - 1 {
            p := rgba.data + (y * w + x) * 4;
            a := cast(s64) p[3];
            sum[0] += p[0] * a; sum[1] += p[1] * a; sum[2] += p[2] * a;
            alpha_sum += a;
        }
        n := (x1 - x0) * (y1 - y0);
        o := out.data + (ty * tw + tx) * 4;
        if alpha_sum {
            for c: 0..2  o[c] = cast(u8) (sum[c] / alpha_sum);
            o[3] = cast(u8) (alpha_sum / n);
        }
    }
    return tw, th, out;
}

// --- One picture, loaded on a Task ---
// From a PNG file (the library, or one on the desktop), or straight from a
// file on the disc (the Explorer's CD-ROM: BS and TIM pictures).

Picture_Load_Task :: struct {
    #as using task: Task;
    path:      string;   // heap: a PNG file, or the disc file's path on the disc
    disc_path: string;   // heap: "" for a file; else the disc (check_disc's)
    bundle:    *Bundle;
    w, h:      s64;
    rgba:      [] u8;    // heap
    error:     string;   // heap
}

start_picture_load :: (path: string, disc_path := "") -> *Picture_Load_Task {
    t := New(Picture_Load_Task);
    t.path = copy_string(path);
    t.disc_path = copy_string(disc_path);
    t.bundle = *app.bundle;
    task_start(t, picture_load_work);
    return t;
}

free_picture_load :: (t: *Picture_Load_Task) {
    free(t.path);
    free(t.disc_path);
    array_free(t.rgba);
    free(t.error);
    free(t);
}

picture_load_work :: (task: *Task) {
    t := cast(*Picture_Load_Task) task;
    defer reset_temporary_storage();
    fail :: (message: string) #expand { t.error = copy_string(message); return,invoker; }
    if !t.disc_path.count {
        data, ok := read_entire_file(t.path, log_errors = false);
        if !ok  fail("The picture's file couldn't be read.");
        defer free(data);
        w, h, rgba, problem := read_png(xx data);
        if problem  fail(problem);
        t.w, t.h, t.rgba = w, h, rgba;
        return;
    }
    check := check_disc(t.disc_path, t.bundle);   // in temporary storage: nothing to free
    vd, ok, error := vdisc_open(*check, t.bundle);
    if !ok  fail(error);
    defer vdisc_close(*vd);
    entries, problem := iso_list(*vd);
    defer { for entries  free(it.path); array_free(entries); }
    if problem  fail(problem);
    e := iso_find(entries, t.path);
    if !e  fail("The file isn't on the disc.");
    data, read_problem := vdisc_read_file(*vd, e.lba, e.size);
    if read_problem  fail(read_problem);
    defer array_free(data);
    p: Picture;
    decode_problem: string;
    if ends_with_nocase(t.path, ".TIM") {
        p, decode_problem = tim_decode(data);
    } else {
        exe := iso_find(entries, GAME_EXE);
        if !exe  fail("The game's program (SLPM_86.053) isn't on the disc.");
        exe_data, exe_problem := vdisc_read_file(*vd, exe.lba, exe.size);
        if exe_problem  fail(exe_problem);
        tables := bs_tables_from_exe(exe_data);
        array_free(exe_data);
        p, decode_problem = bs_decode(data, *tables);
    }
    if decode_problem  fail(decode_problem);
    t.w, t.h, t.rgba = p.w, p.h, p.rgba;
}
