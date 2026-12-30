// Pulling the music off the disc (music/library.jai has the layout). Runs
// on a Task after the launcher patched the disc or built the PC version,
// or from the Music Player's button; never in the patch engine or the CLI.
// The disc is opened read-only, through the same virtual disc the PC
// version reads (native/src/vdisc.jai).

Music_Task :: struct {
    #as using task: Task;
    disc_path: string;   // heap
    bundle:    *Bundle;
    folder:    string;   // heap
    done:      s64;      // bytes written so far (progress)
    total:     s64;
    cancel:    bool;
    ok:        bool;
    error:     string;   // heap
}

XA_MUSIC_FILE :: "CDROM/XA_G/BGM378.XA";
SEQ_DIR       :: "CDROM/VAB_SEQ/";
GAME_EXE      :: "SLPM_86.053";
REVERB_MODE   :: 3;             // SsUtSetReverbType(3) in the sound set-up (0x8007B880)
REVERB_PRESETS_ADDR :: 0x800D_CCF0;   // 0x44 bytes a mode (hle/sound.jai REV_PRESETS)
REVERB_WORK_ADDR    :: 0x800D_CCA0;   // u32 a mode, 8-byte units
XA_MIN_SECONDS :: 5.0;          // shorter streams are sound effects
CD_SILENCE     :: 48;           // a CD-DA sector under this peak is silent

start_music_extract :: (disc_path: string, bundle: *Bundle) -> *Music_Task {
    t := New(Music_Task);
    t.disc_path = copy_string(disc_path);
    t.bundle = bundle;
    t.folder = copy_string(music_folder());
    task_start(t, music_extract_work);
    return t;
}

free_music_task :: (t: *Music_Task) {
    free(t.disc_path);
    free(t.folder);
    free(t.error);
    free(t);
}

music_extract_fraction :: (t: *Music_Task) -> float {
    if t.total <= 0  return 0;
    return clamp(cast(float) t.done / cast(float) t.total, 0, 1);
}

#scope_file

music_extract_work :: (task: *Task) {
    t := cast(*Music_Task) task;
    defer reset_temporary_storage();
    fail :: (message: string) #expand { t.error = copy_string(message); return,invoker; }

    if !t.folder.count  fail("There's no folder to keep the music in.");
    check := check_disc(t.disc_path, t.bundle);   // in temporary storage: nothing to free
    vd, ok, error := vdisc_open(*check, t.bundle);
    if !ok  fail(error);
    defer vdisc_close(*vd);
    entries, problem := iso_list(*vd);
    if problem  fail(problem);

    // A library without music.ini is never played, so it goes first.
    ini_path := path_combine(t.folder, "music.ini");
    for string.["seq", "xa", "cdda"]  os_make_directory(path_combine(t.folder, it));
    if os_path_kind(ini_path) == .FILE && !os_delete_file(ini_path)  fail(tprint("Couldn't replace %: %", ini_path, os_error_string()));

    ini: String_Builder;
    ini.allocator = temp;
    print_to_builder(*ini, "format=%\n", MUSIC_FORMAT);

    // How much there is, for the progress bar.
    xa := iso_find(entries, XA_MUSIC_FILE);
    xa_sectors := ifx xa then xa.size / DATA_SIZE else 0;
    t.total = xa_sectors * SECTOR_SIZE;
    if vd.has_audio  t.total += vd.audio_sectors * SECTOR_SIZE;
    for entries  if begins_with(it.path, SEQ_DIR)  t.total += it.size;

    // --- The sequenced music: SEQ containers and their VAB banks, as they are.
    for * e: entries {
        if !begins_with(e.path, SEQ_DIR) || !ends_with(e.path, ".SEQ")  continue;
        name := slice(e.path, SEQ_DIR.count, e.path.count - SEQ_DIR.count - 4);
        vh := iso_find(entries, tprint("%1%2.VH", SEQ_DIR, name));
        vb := iso_find(entries, tprint("%1%2.VB", SEQ_DIR, name));
        if !vh || !vb  continue;
        seq_bytes: [] u8;
        for f: (*Iso_Entry).[e, vh, vb] {
            if t.cancel  return;
            data, read_problem := vdisc_read_file(*vd, f.lba, f.size);
            if read_problem  fail(read_problem);
            out := path_combine(path_combine(t.folder, "seq"), path_name(f.path));
            if !write_entire_file(out, data.data, data.count)  { array_free(data); fail(tprint("Couldn't write %.", out)); }
            t.done += f.size;
            if f == e  seq_bytes = data;
            else       array_free(data);
        }
        // The container: up to 16 offsets, a sequence at each offset + 0x10,
        // and its volume (SsSeqSetVol) in the 16 bytes at 0x40.
        if seq_bytes.count >= 0x50 {
            for slot: 0..15 {
                offset := cast(s64) (cast(*u32) (seq_bytes.data + slot * 4)).*;
                if !offset || offset + 0x10 + 15 > seq_bytes.count  continue;
                if memcmp(seq_bytes.data + offset + 0x10, "pQES".data, 4) != 0  continue;
                print_to_builder(*ini, "seq=%,%,%\n", name, slot, seq_bytes[0x40 + slot]);
            }
        }
        array_free(seq_bytes);
    }

    // --- The reverb the game sets, from its EXE (libspu's preset table).
    exe := iso_find(entries, GAME_EXE);
    if exe {
        data, read_problem := vdisc_read_file(*vd, exe.lba, exe.size);
        if !read_problem && data.count > 0x800 {
            load := (cast(*u32) (data.data + 0x18)).*;   // PS-X EXE header: where the text goes
            at :: (addr: u32) -> s64 #expand { return cast(s64) (addr - load) + 0x800; }
            preset := at(REVERB_PRESETS_ADDR + REVERB_MODE * 0x44);
            work := at(REVERB_WORK_ADDR + REVERB_MODE * 4);
            if preset >= 0x800 && preset + 0x44 <= data.count && work + 4 <= data.count {
                write_entire_file(path_combine(t.folder, "reverb.bin"), data.data + preset, 0x44);
                print_to_builder(*ini, "reverb_work=%\n", (cast(*u32) (data.data + work)).*);
            }
        }
        array_free(data);
    }

    // --- The streamed music: BGM378.XA's raw sectors, and where each stream is.
    if xa {
        out := path_combine(path_combine(t.folder, "xa"), "BGM378.xa");
        file, opened := file_open(out, for_writing = true, keep_existing_content = false);
        if !opened  fail(tprint("Couldn't write %.", out));
        Stream :: struct { first, last, count: s64; coding: u8; regular := true; }
        streams: Table(u16, Stream);
        defer deinit(*streams);
        order: [..] u16;
        order.allocator = temp;
        CHUNK :: 64;
        buffer := NewArray(CHUNK * SECTOR_SIZE, u8,, temp);
        k := 0;
        while k < xa_sectors {
            if t.cancel { file_close(*file); return; }
            n := min(CHUNK, xa_sectors - k);
            for i: 0..n - 1 {
                raw := buffer.data + i * SECTOR_SIZE;
                read_problem := vdisc_read_sector(*vd, xa.lba + k + i, raw);
                if read_problem { file_close(*file); fail(read_problem); }
                if raw[18] & 0x04 == 0  continue;   // not audio
                id := ((cast(u16) raw[16]) << 8) | raw[17];
                s := table_find_pointer(*streams, id);
                if !s {
                    s = table_add(*streams, id, .{first = k + i, last = k + i, coding = raw[19]});
                    array_add(*order, id);
                } else {
                    if (k + i) - s.last != 8  s.regular = false;   // a stream's sectors come every 8th
                    s.last = k + i;
                }
                s.count += 1;
            }
            if !file_write(*file, buffer.data, n * SECTOR_SIZE) { file_close(*file); fail(tprint("Couldn't write %.", out)); }
            k += n;
            t.done += n * SECTOR_SIZE;
        }
        file_close(*file);
        for id: order {
            s := table_find_pointer(*streams, id);
            if !s.regular || xa_seconds(s.first, s.last, s.coding) < XA_MIN_SECONDS  continue;
            print_to_builder(*ini, "xa=%,%,%,%,%\n", id >> 8, id & 0xFF, s.first, s.last, s.coding);
        }
    }

    // --- Track 2 (CD audio) and the pieces on it (silence between them).
    if vd.has_audio {
        out := path_combine(path_combine(t.folder, "cdda"), "track02.pcm");
        file, opened := file_open(out, for_writing = true, keep_existing_content = false);
        if !opened  fail(tprint("Couldn't write %.", out));
        CHUNK :: 75;
        buffer := NewArray(CHUNK * SECTOR_SIZE, u8,, temp);
        piece_first := -1;
        last_loud := -1;
        pieces: [..] [2] s64;
        pieces.allocator = temp;
        close_piece :: () #expand {
            // A piece of at least 3 seconds; gaps under 2 seconds stay inside one.
            if piece_first >= 0 && last_loud - piece_first >= 3 * 75  array_add(*pieces, .[piece_first, last_loud]);
            piece_first = -1;
        }
        k := 0;
        while k < vd.audio_sectors {
            if t.cancel { file_close(*file); return; }
            n := min(CHUNK, vd.audio_sectors - k);
            for i: 0..n - 1 {
                raw := buffer.data + i * SECTOR_SIZE;
                if !vdisc_read_audio(*vd, AUDIO_TRACK_LBA + k + i, raw) { file_close(*file); fail("Couldn't read the CD audio track."); }
                pcm := cast(*s16) raw;
                peak: s32;
                for j: 0..SECTOR_SIZE / 2 - 1  peak = max(peak, abs(cast(s32) pcm[j]));
                if peak >= CD_SILENCE {
                    if piece_first >= 0 && (k + i) - last_loud > 2 * 75  close_piece();
                    if piece_first < 0  piece_first = k + i;
                    last_loud = k + i;
                }
            }
            if !file_write(*file, buffer.data, n * SECTOR_SIZE) { file_close(*file); fail(tprint("Couldn't write %.", out)); }
            k += n;
            t.done += n * SECTOR_SIZE;
        }
        close_piece();
        file_close(*file);
        for pieces  print_to_builder(*ini, "cd=%,%\n", it[0], it[1]);
    }

    // Last: the list, so a library is only ever played whole.
    part := tprint("%.part", ini_path);
    if !write_entire_file(part, builder_to_string(*ini,, temp))  fail(tprint("Couldn't write %.", part));
    if !os_move_replace(part, ini_path)  fail(tprint("Couldn't write %: %", ini_path, os_error_string()));
    t.ok = true;
}
