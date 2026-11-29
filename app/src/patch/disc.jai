// Finding the game's files from whatever the user picked (a .cue, a .bin or
// a folder), and identifying the disc in a few milliseconds by checking only
// the sectors the patch changes.

EXPECTED_BOOT :: "cdrom:SLPM_86.053";   // as tokipatch/patcher.py EXPECTED_BOOT

Disc :: struct {
    cue_path:    string;         // "" when only a Track 1 .bin was given
    folder:      string;
    files:       [..] string;    // full paths to copy: the cue first, then every FILE it names
    track1_path: string;
    track1_size: s64;
}

Disc_Status :: enum u8 {
    OK;                  // the right disc, untouched in every patched sector
    ALREADY_ENGLISH;     // every patched sector already holds the English bytes
    NOT_FOUND;
    UNSUPPORTED_FORMAT;  // .chd, .pbp, .iso ...
    NO_CUE_IN_FOLDER;
    NOT_A_CUE;           // a .cue without a MODE2/2352 track
    MISSING_FILE;        // a file the cue names isn't there
    WRONG_GAME;          // SYSTEM.CNF boots something else
    DIFFERENT_DUMP;      // the game, but a different release, format or a modified copy
    READ_ERROR;
}

Disc_Check :: struct {
    status:       Disc_Status;
    disc:         Disc;
    detail:       string;   // extra fact for the message: a file name, a serial, an OS error
    mismatched:   s64;      // patched sectors that don't match the original
    checked:      s64;      // patched sectors looked at
    bare_bin:     bool;     // only Track 1 will be copied (no .cue found next to it)
}

// --- .cue parsing (same rules as tokipatch/__main__.parse_cue) ---

Cue_Info :: struct {
    files:     [..] string;   // as written in the cue
    data_file: string;        // the FILE holding the first MODE2/2352 track, "" if none
}

parse_cue_text :: (text: string) -> Cue_Info {
    info: Cue_Info;
    info.files.allocator = temp;
    t := text;
    if begins_with(t, "\xEF\xBB\xBF")  advance(*t, 3);
    while t.count {
        line: string;
        found: bool;
        line, t = next_line(t);
        line = trim(line);
        if starts_with_word(line, "FILE") {
            rest := trim_left(slice(line, 4, line.count - 4));
            name: string;
            if rest.count && rest[0] == #char "\"" {
                // FILE "name with spaces" TYPE: the name runs to the last quote.
                close := find_index_from_right(rest, #char "\"");
                if close <= 0  continue;
                name = slice(rest, 1, close - 1);
            } else {
                end := 0;
                while end < rest.count && rest[end] != #char " " && rest[end] != #char "\t"  end += 1;
                name = slice(rest, 0, end);
            }
            if name.count  array_add(*info.files, name);
        } else if starts_with_word(line, "TRACK") && !info.data_file.count {
            upper := to_upper_copy(line,, allocator = temp);
            if contains(upper, "MODE2/2352") && info.files.count  info.data_file = info.files[info.files.count - 1];
        }
    }
    return info;
}

#scope_file
next_line :: (t: string) -> line: string, rest: string {
    i := 0;
    while i < t.count && t[i] != #char "\n"  i += 1;
    line := slice(t, 0, i);
    rest := ifx i < t.count then slice(t, i + 1, t.count - i - 1) else "";
    if line.count && line[line.count - 1] == #char "\r"  line.count -= 1;
    return line, rest;
}

starts_with_word :: (line: string, word: string) -> bool {
    if line.count <= word.count  return false;
    if !equal_nocase(slice(line, 0, word.count), word)  return false;
    c := line[word.count];
    return c == #char " " || c == #char "\t";
}

lower_extension :: (path: string) -> string {
    name := path_name(path);
    dot := find_index_from_right(name, #char ".");
    if dot < 0  return "";
    return to_lower_copy(slice(name, dot, name.count - dot),, allocator = temp);
}

#scope_export

// --- Identification ---

check_disc :: (picked: string, bundle: *Bundle) -> Disc_Check {
    c: Disc_Check;
    path := path_absolute(trim(picked));
    kind := os_path_kind(path);
    if kind == .NONE { c.status = .NOT_FOUND; c.detail = path; return c; }

    if kind == .DIRECTORY {
        cue := find_cue_in_folder(path, bundle);
        if !cue.count { c.status = .NO_CUE_IN_FOLDER; c.detail = path; return c; }
        path = cue;
    }

    ext := lower_extension(path);
    if ext == {
      case ".cue";
        if !load_cue(path, *c)  return c;
      case ".bin"; #through;
      case ".img";
        // Prefer the .cue that names this .bin, so Track 2 is copied too.
        cue := find_cue_naming(path);
        if cue.count {
            if !load_cue(cue, *c)  return c;
        } else {
            c.bare_bin = true;
            c.disc.folder = path_parent(path);
            c.disc.track1_path = path;
            array_add(*c.disc.files, path);
        }
      case;
        c.status = ifx ext == ".chd" || ext == ".pbp" || ext == ".iso" || ext == ".ecm" || ext == ".ccd" ||
                       ext == ".mds" || ext == ".mdf" || ext == ".cdi" || ext == ".nrg" || ext == ".7z" ||
                       ext == ".zip" || ext == ".rar" || ext == ".m3u"
                   then .UNSUPPORTED_FORMAT else .NOT_A_CUE;
        c.detail = ext;
        return c;
    }

    check_track(*c, bundle);
    return c;
}

#scope_file
load_cue :: (cue_path: string, c: *Disc_Check) -> bool {
    text, ok := read_small_file(cue_path, 64 * 1024);
    if !ok { c.status = .READ_ERROR; c.detail = os_error_string(); return false; }
    info := parse_cue_text(text);
    if !info.data_file.count { c.status = .NOT_A_CUE; c.detail = path_name(cue_path); return false; }

    folder := path_parent(cue_path);
    c.disc.cue_path = cue_path;
    c.disc.folder = folder;
    array_add(*c.disc.files, cue_path);
    for info.files {
        full := path_combine(folder, it);
        array_add(*c.disc.files, full);
        if it == info.data_file  c.disc.track1_path = full;
        if os_path_kind(full) != .FILE {
            c.status = .MISSING_FILE;
            c.detail = path_name(it);
            return false;
        }
    }
    return true;
}

read_small_file :: (path: string, limit: s64) -> string, bool {
    f, ok := os_open_read(path);
    if !ok  return "", false;
    defer os_close(*f);
    size := os_file_size(f);
    if size < 0 || size > limit  return "", false;
    buffer := talloc_string(size);
    got := os_read_at(f, 0, buffer.data, size);
    if got != size  return "", false;
    return text_to_utf8(buffer), true;
}

// A .cue written by an old Japanese tool may be Shift-JIS, not UTF-8.
text_to_utf8 :: (s: string) -> string {
    if is_valid_utf8(s)  return s;
    return os_ansi_to_utf8(s);
}

is_valid_utf8 :: (s: string) -> bool {
    i := 0;
    while i < s.count {
        c := s[i];
        n := 0;
        if      c < 0x80           n = 0;
        else if (c & 0xE0) == 0xC0 n = 1;
        else if (c & 0xF0) == 0xE0 n = 2;
        else if (c & 0xF8) == 0xF0 n = 3;
        else return false;
        if i + n >= s.count && n > 0  return false;
        for k: 1..n  if (s[i + k] & 0xC0) != 0x80  return false;
        i += n + 1;
    }
    return true;
}

// The cue in the same folder that names this .bin as one of its files.
find_cue_naming :: (bin_path: string) -> string {
    folder := path_parent(bin_path);
    name := path_name(bin_path);
    names := os_list_directory(folder, files_only = true);
    for names {
        if lower_extension(it) != ".cue"  continue;
        cue := path_combine(folder, it);
        text, ok := read_small_file(cue, 64 * 1024);
        if !ok  continue;
        info := parse_cue_text(text);
        for f: info.files  if equal_nocase(path_name(f), name)  return cue;
    }
    return "";
}

// A folder may hold the original next to other things: prefer a cue whose
// data track has the expected size, else any cue.
find_cue_in_folder :: (folder: string, bundle: *Bundle) -> string {
    names := os_list_directory(folder, files_only = true);
    fallback: string;
    for names {
        if lower_extension(it) != ".cue"  continue;
        cue := path_combine(folder, it);
        if !fallback.count  fallback = cue;
        text, ok := read_small_file(cue, 64 * 1024);
        if !ok  continue;
        info := parse_cue_text(text);
        if !info.data_file.count  continue;
        kind, size := os_path_kind(path_combine(folder, info.data_file));
        if kind == .FILE && size == cast(s64) bundle.header.track_size  return cue;
    }
    return fallback;
}

check_track :: (c: *Disc_Check, bundle: *Bundle) {
    f, ok := os_open_read(c.disc.track1_path);
    if !ok { c.status = .READ_ERROR; c.detail = os_error_string(); return; }
    defer os_close(*f);
    c.disc.track1_size = os_file_size(f);

    boot, boot_ok := read_boot_line(f);
    if !boot_ok || !contains(boot, EXPECTED_BOOT) {
        c.status = .WRONG_GAME;
        c.detail = boot;
        return;
    }
    if c.disc.track1_size != cast(s64) bundle.header.track_size {
        c.status = .DIFFERENT_DUMP;
        c.detail = "size";
        return;
    }

    original, english, other := count_sector_matches(f, bundle);
    c.checked = bundle.sectors.count;
    if other < 0 { c.status = .READ_ERROR; c.detail = os_error_string(); return; }
    if original == bundle.sectors.count { c.status = .OK; return; }
    if english  == bundle.sectors.count { c.status = .ALREADY_ENGLISH; return; }
    c.status = .DIFFERENT_DUMP;
    c.mismatched = bundle.sectors.count - original;
    c.detail = "sectors";
}

// Reads the batch of patched sectors with as few reads as possible.
count_sector_matches :: (f: OS_File, bundle: *Bundle) -> original: s64, english: s64, other: s64 {
    MAX_SPAN :: 256;
    buffer := cast(*u8) alloc(MAX_SPAN * SECTOR_SIZE);
    defer free(buffer);
    original, english, other: s64;
    i := 0;
    while i < bundle.sectors.count {
        first := cast(s64) bundle.sectors[i].lba;
        j := i + 1;
        while j < bundle.sectors.count && cast(s64) bundle.sectors[j].lba - first < MAX_SPAN  j += 1;
        span := cast(s64) bundle.sectors[j - 1].lba - first + 1;
        if os_read_at(f, first * SECTOR_SIZE, buffer, span * SECTOR_SIZE) != span * SECTOR_SIZE  return 0, 0, -1;
        for k: i..j - 1 {
            s := bundle.sectors[k];
            sector := buffer + (cast(s64) s.lba - first) * SECTOR_SIZE;
            crc := crc32_update(0, sector + DATA_OFFSET, DATA_SIZE);
            if      crc == s.original_crc && is_form1(sector)  original += 1;
            else if crc == s.patched_crc                       english += 1;
            else                                               other += 1;
        }
        i = j;
    }
    // A grown file's new sectors start from its old ones (still original in
    // an English copy too): a different dump counts as not original.
    for s: bundle.sectors {
        if !(s.flags & SECTOR_COPY)  continue;
        if os_read_at(f, cast(s64) s.source * SECTOR_SIZE, buffer, SECTOR_SIZE) != SECTOR_SIZE  return 0, 0, -1;
        if crc32_update(0, buffer + DATA_OFFSET, DATA_SIZE) != s.source_crc {
            if original == bundle.sectors.count  original -= 1;
            if english == bundle.sectors.count   english -= 1;
            other += 1;
            break;
        }
    }
    return original, english, other;
}

// The BOOT line of SYSTEM.CNF, found through the ISO 9660 root directory.
read_boot_line :: (f: OS_File) -> string, bool {
    sector: [SECTOR_SIZE] u8;
    read_user :: (f: OS_File, lba: s64, sector: *u8) -> *u8 {
        if os_read_at(f, lba * SECTOR_SIZE, sector, SECTOR_SIZE) != SECTOR_SIZE  return null;
        return sector + DATA_OFFSET;
    }
    pvd := read_user(f, 16, sector.data);
    if !pvd || memcmp(pvd + 1, "CD001".data, 5) != 0  return "not a PlayStation data track", false;
    root_lba  := cast(s64) (cast(*u32) (pvd + 158)).*;
    root_size := cast(s64) (cast(*u32) (pvd + 166)).*;
    if root_size <= 0 || root_size > 64 * DATA_SIZE  return "", false;

    for n: 0..(root_size + DATA_SIZE - 1) / DATA_SIZE - 1 {
        dir := read_user(f, root_lba + n, sector.data);
        if !dir  return "", false;
        i := 0;
        while i + 34 <= DATA_SIZE {
            length := cast(s64) dir[i];
            if length == 0  break;
            name_len := cast(s64) dir[i + 32];
            if i + 33 + name_len <= DATA_SIZE {
                name := string.{name_len, dir + i + 33};
                if begins_with(name, "SYSTEM.CNF") {
                    lba := cast(s64) (cast(*u32) (dir + i + 2)).*;
                    size := min(cast(s64) (cast(*u32) (dir + i + 10)).*, DATA_SIZE);
                    data := read_user(f, lba, sector.data);
                    if !data  return "", false;
                    text := string.{size, data};
                    // Keep just the BOOT line, for the error message.
                    at := find_index_from_left(text, "BOOT");
                    if at < 0  return copy_temporary_string(text), true;
                    line := slice(text, at, text.count - at);
                    end := 0;
                    while end < line.count && line[end] != #char "\r" && line[end] != #char "\n"  end += 1;
                    return copy_temporary_string(slice(line, 0, end)), true;
                }
            }
            i += length;
        }
    }
    return "no SYSTEM.CNF on the disc", false;
}

#scope_export

// The default output folder: "<input folder> [English]" next to it (as the Python CLI).
default_output_folder :: (disc: *Disc) -> string {
    return tprint("% [English]", trim_right(disc.folder, "\\/"));
}

// Explanation of a check result, shared by the GUI and the CLI.
describe :: (c: *Disc_Check) -> title: string, text: string {
    if c.status == {
      case .OK;
        if c.bare_bin  return "Tokimeki Memorial ~forever with you~",
            "Found the game's data track. There's no .cue next to it, so only this .bin will be copied; the music track won't be.";
        return "Tokimeki Memorial ~forever with you~", "PlayStation the Best · SLPM-86053. Ready to patch.";
      case .ALREADY_ENGLISH;
        return "This copy is already in English",
            "Every line the patch changes is already English here. Pick the original Japanese disc image instead.";
      case .NOT_FOUND;
        return "Can't find that file", tprint("Nothing exists at %.", c.detail);
      case .UNSUPPORTED_FORMAT;
        return tprint("% images aren't supported", to_upper_copy(slice(c.detail, 1, c.detail.count - 1),, allocator = temp)),
            "The patcher needs the redump-style BIN/CUE: a .cue file with its (Track 1).bin and (Track 2).bin. Convert the image to BIN/CUE first (for a .chd: chdman extractcd).";
      case .NO_CUE_IN_FOLDER;
        return "No .cue file in that folder", "Pick the folder that holds the game's .cue file and its .bin tracks.";
      case .NOT_A_CUE;
        return "That isn't the game's .cue", "Pick the .cue file that comes with the disc image (it lists a MODE2/2352 data track).";
      case .MISSING_FILE;
        return "A track is missing", tprint("The .cue names \"%\", but it isn't next to it. Keep all the .bin files in the same folder as the .cue.", c.detail);
      case .WRONG_GAME;
        if !begins_with(c.detail, "BOOT")  return "That isn't a PlayStation game disc",
            "The data track has no PlayStation file system. Pick the .cue of Tokimeki Memorial: forever with you (SLPM-86053).";
        boots := trim(slice(c.detail, 4, c.detail.count - 4), " 	=");
        return "That's a different game",
            tprint("This disc starts %. The patch is for Tokimeki Memorial: forever with you, PlayStation the Best (SLPM-86053).", boots);
      case .DIFFERENT_DUMP;
        if c.detail == "size"  return "A different release or dump of the game",
            "The data track isn't the size of the PlayStation the Best (SLPM-86053) redump. Other releases and image formats aren't supported.";
        return "This copy has been changed",
            tprint("% of the % sectors the patch rewrites don't match the original disc. Use an unmodified redump BIN/CUE.", c.mismatched, c.checked);
      case .READ_ERROR;
        return "Couldn't read the disc image", c.detail;
    }
    return "", "";
}

// check_disc() returns temporary strings; keep a result beyond this frame.
disc_check_to_heap :: (c: Disc_Check) -> Disc_Check {
    out := c;
    out.detail = copy_string(c.detail);
    out.disc.cue_path = copy_string(c.disc.cue_path);
    out.disc.folder = copy_string(c.disc.folder);
    out.disc.track1_path = copy_string(c.disc.track1_path);
    empty: [..] string;
    out.disc.files = empty;
    for c.disc.files  array_add(*out.disc.files, copy_string(it));
    return out;
}

disc_check_free :: (c: *Disc_Check) {
    free(c.detail);
    free(c.disc.cue_path);
    free(c.disc.folder);
    free(c.disc.track1_path);
    for c.disc.files  free(it);
    array_free(c.disc.files);
    c.* = .{};
}
