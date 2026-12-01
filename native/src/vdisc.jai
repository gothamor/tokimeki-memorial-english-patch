// The virtual disc: the player's original Track 1, opened read-only, with
// the English bundle applied to each sector as it is read, through the same
// patch_one_sector the patcher uses (app/src/patch/bundle.jai). So the
// port sees exactly the bytes `python -m tokipatch` would write, without a
// patched copy on disk. An already-English track is read as it is.

Virtual_Disc :: struct {
    file:      OS_File;
    bundle:    *Bundle;
    patch:     bool;     // false for an already-English track
    sectors:   s64;
    audio:     OS_File;  // Track 2 (CD-DA), when the cue names it
    has_audio: bool;
    audio_sectors: s64;
}

AUDIO_TRACK_LBA :: 298500;   // Track 2's file starts here (its INDEX 01 two seconds later; game-internals §1)

vdisc_open :: (check: *Disc_Check, bundle: *Bundle) -> Virtual_Disc, ok: bool, error: string {
    vd: Virtual_Disc;
    if check.status != .OK && check.status != .ALREADY_ENGLISH {
        title, text := describe(check);
        return vd, false, tprint("% %", title, text);
    }
    f, ok := os_open_read(check.disc.track1_path);
    if !ok  return vd, false, tprint("Couldn't open %: %", check.disc.track1_path, os_error_string());
    vd.file = f;
    vd.bundle = bundle;
    vd.patch = check.status == .OK;
    vd.sectors = os_file_size(f) / SECTOR_SIZE;
    // The cue's second FILE is Track 2's audio (disc.files: the cue, then each FILE).
    for check.disc.files {
        if it_index == 0 || it == check.disc.track1_path  continue;
        a, a_ok := os_open_read(it);
        if a_ok { vd.audio = a; vd.has_audio = true; vd.audio_sectors = os_file_size(a) / SECTOR_SIZE; }
        break;
    }
    return vd, true, "";
}

// One 2352-byte CD-DA sector of Track 2 (588 stereo 16-bit frames), or false.
vdisc_read_audio :: (vd: *Virtual_Disc, lba: s64, out: *u8) -> bool {
    k := lba - AUDIO_TRACK_LBA;
    if !vd.has_audio || k < 0 || k >= vd.audio_sectors  return false;
    return os_read_at(vd.audio, k * SECTOR_SIZE, out, SECTOR_SIZE) == SECTOR_SIZE;
}

vdisc_close :: (vd: *Virtual_Disc) {
    os_close(*vd.file);
    if vd.has_audio { os_close(*vd.audio); vd.has_audio = false; }
}

// One raw 2352-byte sector, English. Returns "" or an error.
vdisc_read_sector :: (vd: *Virtual_Disc, lba: s64, out: *u8) -> string {
    if lba < 0 || lba >= vd.sectors  return tprint("LBA % is past the end of the track", lba);
    if os_read_at(vd.file, lba * SECTOR_SIZE, out, SECTOR_SIZE) != SECTOR_SIZE
        return tprint("Couldn't read sector %: %", lba, os_error_string());
    if !vd.patch  return "";
    k := find_sector(vd.bundle, cast(u32) lba);
    if k < 0  return "";
    s := vd.bundle.sectors[k];
    source: [SECTOR_SIZE] u8;
    source_sector: *u8;
    if s.flags & SECTOR_COPY {
        if os_read_at(vd.file, cast(s64) s.source * SECTOR_SIZE, source.data, SECTOR_SIZE) != SECTOR_SIZE
            return tprint("Couldn't read sector %: %", s.source, os_error_string());
        source_sector = source.data;
    }
    return patch_one_sector(vd.bundle, s, out, source_sector);
}

// A sector's 2048 user bytes. The first sector of /CDROM on this disc has a
// mangled subheader and its records start at 0x10 (game-internals §1);
// as tokipatch/cd.py read_data, fall back to 0x10 when the two subheader
// copies differ. The game never reads it; the directory walk does.
vdisc_read_user :: (vd: *Virtual_Disc, lba: s64, out: *u8) -> string {
    raw: [SECTOR_SIZE] u8;
    problem := vdisc_read_sector(vd, lba, raw.data);
    if problem  return problem;
    offset := ifx memcmp(raw.data + 0x10, raw.data + 0x14, 4) != 0 then 0x10 else DATA_OFFSET;
    memcpy(out, raw.data + offset, DATA_SIZE);
    return "";
}

// `size` bytes of a file starting at `lba`.
vdisc_read_file :: (vd: *Virtual_Disc, lba: s64, size: s64) -> [] u8, error: string {
    count := (size + DATA_SIZE - 1) / DATA_SIZE;
    out := NewArray(count * DATA_SIZE, u8, initialize = false);
    for n: 0..count - 1 {
        problem := vdisc_read_user(vd, lba + n, out.data + n * DATA_SIZE);
        if problem { array_free(out); return .[], problem; }
    }
    out.count = size;
    return out, "";
}

// --- ISO 9660 (as tokipatch/iso9660.py) ---

Iso_Entry :: struct {
    path:   string;   // upper case, no ";1", "/" separated: "CDROM/EXEDIR/GEKO.EXN"
    lba:    s64;
    size:   s64;
    is_dir: bool;
}

iso_list :: (vd: *Virtual_Disc) -> [..] Iso_Entry, error: string {
    entries: [..] Iso_Entry;
    pvd: [DATA_SIZE] u8;
    problem := vdisc_read_user(vd, 16, pvd.data);
    if problem  return entries, problem;
    if memcmp(pvd.data + 1, "CD001".data, 5) != 0  return entries, "No ISO 9660 volume on the track";
    root_lba  := cast(s64) (cast(*u32) (pvd.data + 158)).*;
    root_size := cast(s64) (cast(*u32) (pvd.data + 166)).*;

    walk :: (vd: *Virtual_Disc, lba: s64, size: s64, prefix: string, entries: *[..] Iso_Entry, depth: s64) -> string {
        if depth > 16 || size <= 0 || size > 1024 * DATA_SIZE  return "The disc's directory tree is damaged";
        buf, problem := vdisc_read_file(vd, lba, size);
        if problem  return problem;
        defer array_free(buf);
        i := 0;
        while i < buf.count {
            length := cast(s64) buf[i];
            if length == 0 { i = (i / DATA_SIZE + 1) * DATA_SIZE; continue; }   // records never cross sectors
            if i + length > buf.count  break;
            rec := buf.data + i;
            i += length;
            if length < 34  continue;
            name_len := cast(s64) rec[32];
            if 33 + name_len > length  continue;
            raw := string.{name_len, rec + 33};
            if raw == "\0" || raw == "\x01"  continue;
            name := raw;
            semi := find_index_from_left(name, #char ";");
            if semi >= 0  name = slice(name, 0, semi);
            e: Iso_Entry;
            e.path = to_upper_copy(tprint("%1%2", prefix, name));
            e.lba = cast(s64) (cast(*u32) (rec + 2)).*;
            e.size = cast(s64) (cast(*u32) (rec + 10)).*;
            e.is_dir = (rec[25] & 2) != 0;
            array_add(entries, e);
            if e.is_dir {
                problem := walk(vd, e.lba, e.size, tprint("%/", e.path), entries, depth + 1);
                if problem  return problem;
            }
        }
        return "";
    }
    problem = walk(vd, root_lba, root_size, "", *entries, 0);
    return entries, problem;
}

iso_find :: (entries: [] Iso_Entry, path: string) -> *Iso_Entry {
    for * entries  if it.path == path  return it;
    return null;
}
