// Writing the English copy.
//
//   1. Copy every file (cue, Track 1, Track 2) in parallel with the OS's
//      copy, to "<name>.part" in the output folder.
//   2. In the Track 1 copy, rewrite each patched sector: check its original
//      CRC again, apply the bundle's runs, regenerate EDC/ECC.
//   3. Read the patched sectors back and check their English CRCs.
//   4. Rename the .part files to their real names.
// Cancel or any failure deletes the .part files, so the output folder never
// holds a half-written game. See docs/native-app.md.

Patch_Stage :: enum s32 {
    STARTING;
    COPYING;
    PATCHING;
    VERIFYING;
    FINISHING;
    DONE;
    FAILED;
    CANCELLED;
}

Patch_Job :: struct {
    // Inputs (set before starting, not changed while it runs)
    bundle:    *Bundle;
    disc:      Disc;
    output:    string;

    // Shared with the UI thread; the job writes, the UI reads.
    stage:          Patch_Stage;
    copies:         [MAX_FILES] Copy_Status;
    copy_count:     s64;
    total_bytes:    s64;
    sectors_done:   s64;
    cancel:         s32;     // the UI sets 1 to cancel
    error:          string;  // set when FAILED; allocated by the job thread
    seconds:        float64;
    written_files:  [..] string;

    thread: Thread;
}

MAX_FILES :: 8;

// 0..1, for the progress bar. Copying is most of the time; patching the
// sectors is quick but gets a visible slice so the bar never stalls.
patch_progress :: (job: *Patch_Job) -> float64 {
    if job.stage == .DONE  return 1;
    copied: s64 = 0;
    for i: 0..job.copy_count - 1  copied += job.copies[i].copied;
    copy_part := ifx job.total_bytes > 0 then cast(float64) copied / job.total_bytes else 0;
    patch_part := ifx job.bundle && job.bundle.sectors.count
        then cast(float64) job.sectors_done / job.bundle.sectors.count else 0;
    if job.stage <= .COPYING  return 0.9 * copy_part;
    return 0.9 + 0.08 * patch_part + (ifx job.stage >= .FINISHING then 0.02 else 0.0);
}

start_patch_job :: (job: *Patch_Job) {
    job.stage = .STARTING;
    job.cancel = 0;
    thread_init(*job.thread, patch_thread_proc);
    job.thread.data = job;
    thread_start(*job.thread);
}

// True once the worker has finished (DONE, FAILED or CANCELLED).
patch_job_finished :: (job: *Patch_Job) -> bool {
    if !thread_is_done(*job.thread, 0)  return false;
    thread_deinit(*job.thread);
    return true;
}

#scope_file
patch_thread_proc :: (thread: *Thread) -> s64 {
    job := cast(*Patch_Job) thread.data;
    run_patch(job);
    return 0;
}

Copy_Thread_Data :: struct {
    from, to: string;
    status:   *Copy_Status;
    ok:       bool;
    error:    string;
}

#scope_export
run_patch :: (job: *Patch_Job) {
    started := seconds_since_init();
    defer job.seconds = seconds_since_init() - started;

    fail :: (message: string) #expand {
        `job.error = copy_string(message);
        `job.stage = ifx `job.cancel then .CANCELLED else .FAILED;
        cleanup_parts(`job);
        `return;
    }

    if !os_make_directory(job.output)  fail(tprint("Couldn't create the folder %: %", job.output, os_error_string()));

    // 1. Copy everything in parallel.
    job.stage = .COPYING;
    job.copy_count = min(job.disc.files.count, MAX_FILES);
    job.total_bytes = 0;
    for i: 0..job.copy_count - 1 {
        kind, size := os_path_kind(job.disc.files[i]);
        job.total_bytes += size;
        job.copies[i] = .{copied = 0, cancel = *job.cancel};
    }
    threads: [MAX_FILES] Thread;
    datas:   [MAX_FILES] Copy_Thread_Data;
    for i: 0..job.copy_count - 1 {
        d := *datas[i];
        d.from = job.disc.files[i];
        d.to = part_name(job, i);
        d.status = *job.copies[i];
        array_add(*job.written_files, copy_string(d.to));
        thread_init(*threads[i], copy_thread_proc);
        threads[i].data = d;
        thread_start(*threads[i]);
    }
    for i: 0..job.copy_count - 1 {
        thread_is_done(*threads[i], -1);
        thread_deinit(*threads[i]);
    }
    for i: 0..job.copy_count - 1  if !datas[i].ok {
        if job.cancel  fail("Cancelled.");
        fail(tprint("Copying % failed: %", path_name(datas[i].from), datas[i].error));
    }
    if job.cancel  fail("Cancelled.");

    // 2. Patch the sectors of the Track 1 copy.
    job.stage = .PATCHING;
    track_index := -1;
    for i: 0..job.copy_count - 1  if job.disc.files[i] == job.disc.track1_path  track_index = i;
    if track_index < 0  fail("Internal error: the data track isn't among the copied files.");
    track_part := part_name(job, track_index);

    track, ok := os_open_read_write(track_part);
    if !ok  fail(tprint("Couldn't open the copy for writing: %", os_error_string()));
    defer os_close(*track);

    error := patch_sectors(job, track);
    if error.count  fail(error);

    // 3. Read back and check.
    job.stage = .VERIFYING;
    error = verify_sectors(job.bundle, track);
    if error.count  fail(error);
    os_close(*track);

    // 4. Give the files their real names.
    job.stage = .FINISHING;
    for i: 0..job.copy_count - 1 {
        final := path_combine(job.output, path_name(job.disc.files[i]));
        if !os_move_replace(part_name(job, i), final)
            fail(tprint("Couldn't rename % into place: %", path_name(final), os_error_string()));
    }
    array_reset(*job.written_files);
    job.stage = .DONE;
}

// Problems with the chosen output folder, "" if it's fine.
check_output_folder :: (disc: *Disc, output: string, overwrite: bool) -> problem: string, not_empty: bool {
    out := trim_right(path_absolute(output), "\\/");
    if equal_nocase(out, trim_right(path_absolute(disc.folder), "\\/"))
        return "The English copy has to go in a different folder from the original.", false;
    kind := os_path_kind(out);
    if kind == .FILE  return "There's a file with that name where the folder would go.", false;
    if kind == .DIRECTORY && !os_directory_is_empty(out) && !overwrite
        return "That folder already has files in it.", true;
    return "", false;
}

#scope_file
part_name :: (job: *Patch_Job, index: s64) -> string {
    return path_combine(job.output, tprint("%.part", path_name(job.disc.files[index])));
}

cleanup_parts :: (job: *Patch_Job) {
    for job.written_files  os_delete_file(it);
    array_reset(*job.written_files);
    // Only removes the folder if nothing else is in it (e.g. it was made just now).
    os_remove_directory_if_empty(job.output);
}

copy_thread_proc :: (thread: *Thread) -> s64 {
    d := cast(*Copy_Thread_Data) thread.data;
    d.ok, d.error = os_copy_file(d.from, d.to, d.status);
    if !d.ok  d.error = copy_string(d.error);
    return 0;
}

// Patch groups of nearby sectors with one read and one write each.
patch_sectors :: (job: *Patch_Job, track: OS_File) -> string {
    bundle := job.bundle;
    MAX_SPAN :: 256;
    buffer := cast(*u8) alloc(MAX_SPAN * SECTOR_SIZE);
    defer free(buffer);
    source: [SECTOR_SIZE] u8;
    i := 0;
    while i < bundle.sectors.count {
        if job.cancel  return "Cancelled.";
        first := cast(s64) bundle.sectors[i].lba;
        j := i + 1;
        while j < bundle.sectors.count && cast(s64) bundle.sectors[j].lba - first < MAX_SPAN  j += 1;
        span := cast(s64) bundle.sectors[j - 1].lba - first + 1;
        bytes := span * SECTOR_SIZE;
        if os_read_at(track, first * SECTOR_SIZE, buffer, bytes) != bytes
            return tprint("Couldn't read the copy: %", os_error_string());
        for k: i..j - 1 {
            s := bundle.sectors[k];
            sector := buffer + (cast(s64) s.lba - first) * SECTOR_SIZE;
            if !is_form1(sector)  return tprint("Sector % isn't a Mode 2 Form 1 sector.", s.lba);
            if crc32_update(0, sector + DATA_OFFSET, DATA_SIZE) != s.original_crc
                return tprint("Sector % changed since the disc was checked. Nothing was kept.", s.lba);
            if s.flags & SECTOR_COPY {
                // A grown file's new sector starts as its old one (never patched itself).
                if os_read_at(track, cast(s64) s.source * SECTOR_SIZE, source.data, SECTOR_SIZE) != SECTOR_SIZE
                    return tprint("Couldn't read the copy: %", os_error_string());
                if crc32_update(0, source.data + DATA_OFFSET, DATA_SIZE) != s.source_crc
                    return tprint("Sector % changed since the disc was checked. Nothing was kept.", s.source);
                memcpy(sector + DATA_OFFSET, source.data + DATA_OFFSET, DATA_SIZE);
            }
            if s.flags & SECTOR_SUBHEADER {
                memcpy(sector + 0x10, s.subheader.data, 4);
                memcpy(sector + 0x14, s.subheader.data, 4);
            }
            apply_runs(bundle, s, sector + DATA_OFFSET);
            regenerate_form1(sector);
        }
        if !os_write_at(track, first * SECTOR_SIZE, buffer, bytes)
            return tprint("Couldn't write the copy: %", os_error_string());
        job.sectors_done += j - i;
        i = j;
    }
    return "";
}

verify_sectors :: (bundle: *Bundle, track: OS_File) -> string {
    sector: [SECTOR_SIZE] u8;
    for s: bundle.sectors {
        if os_read_at(track, cast(s64) s.lba * SECTOR_SIZE, sector.data, SECTOR_SIZE) != SECTOR_SIZE
            return tprint("Couldn't read back sector %: %", s.lba, os_error_string());
        if crc32_update(0, sector.data + DATA_OFFSET, DATA_SIZE) != s.patched_crc
            return tprint("Sector % didn't read back as written.", s.lba);
    }
    return "";
}

#scope_export

// --- Whole-file CRC, in parallel pieces (for "matches the reference dump"
// and the CLI's --verify). `done` counts bytes hashed; `cancel` stops it.

Hash_Job :: struct {
    path:    string;
    done:    s64;
    cancel:  *s32;
    crc:     u32;
    ok:      bool;
    thread:  Thread;
}

hash_file :: (job: *Hash_Job, pieces := 8) {
    job.ok = false;
    f, opened := os_open_read(job.path, sequential = true);
    if !opened  return;
    size := os_file_size(f);
    os_close(*f);
    if size < 0  return;

    Piece :: struct {
        job: *Hash_Job;
        start, count: s64;
        crc: u32;
        ok: bool;
    }
    n := clamp(pieces, 1, 32);
    if size < 64 * 1024 * 1024  n = 1;
    parts: [32] Piece;
    threads: [32] Thread;
    piece_size := (size / n + 4095) & ~4095;
    for i: 0..n - 1 {
        start := i * piece_size;
        parts[i] = .{job = job, start = start, count = clamp(size - start, 0, piece_size)};
    }
    piece_proc :: (thread: *Thread) -> s64 {
        p := cast(*Piece) thread.data;
        f, ok := os_open_read(p.job.path, sequential = true);
        if !ok  return 0;
        defer os_close(*f);
        CHUNK :: 4 * 1024 * 1024;
        buffer := cast(*u8) alloc(CHUNK);
        defer free(buffer);
        crc: u32 = 0;
        at := p.start;
        end := p.start + p.count;
        while at < end {
            if p.job.cancel && p.job.cancel.*  return 0;
            want := min(CHUNK, end - at);
            got := os_read_at(f, at, buffer, want);
            if got != want  return 0;
            crc = crc32_update(crc, buffer, got);
            atomic_add(*p.job.done, got);
            at += got;
        }
        p.crc = crc;
        p.ok = true;
        return 0;
    }
    for i: 0..n - 1 {
        thread_init(*threads[i], piece_proc);
        threads[i].data = *parts[i];
        thread_start(*threads[i]);
    }
    for i: 0..n - 1 { thread_is_done(*threads[i], -1); thread_deinit(*threads[i]); }
    crc: u32 = 0;
    for i: 0..n - 1 {
        if !parts[i].ok  return;
        crc = crc32_combine(crc, parts[i].crc, parts[i].count);
    }
    job.crc = crc;
    job.ok = true;
}

start_hash_job :: (job: *Hash_Job) {
    proc :: (thread: *Thread) -> s64 { hash_file(cast(*Hash_Job) thread.data); return 0; }
    thread_init(*job.thread, proc);
    job.thread.data = job;
    thread_start(*job.thread);
}
