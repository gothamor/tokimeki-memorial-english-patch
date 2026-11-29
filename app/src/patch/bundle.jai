// Reader for the .tkp patch bundle written by tokipatch/bundle.py.
// Format v2 is documented there and in docs/native-app.md.

BUNDLE_MAGIC   :: "TKPB";
BUNDLE_VERSION :: 2;

SECTOR_COPY      :: 1;   // start from the source sector's user data
SECTOR_SUBHEADER :: 2;   // write `subheader` (both copies)

Bundle_Header :: struct {
    magic:          [4] u8;
    version:        u16;
    flags:          u16;
    track_size:     u64;
    original_crc:   u32;
    patched_crc:    u32;
    translation_id: [32] u8;
    sector_count:   u32;
    run_count:      u32;
    data_size:      u32;
}
BUNDLE_HEADER_SIZE :: 68;   // on disk; the struct has 4 bytes of tail padding
#assert size_of(Bundle_Header) == 72;

Bundle_Sector :: struct {
    lba:          u32;
    source:       u32;   // == lba unless flags has SECTOR_COPY (a grown file's new sector)
    original_crc: u32;   // this sector's user data before patching
    source_crc:   u32;   // the source's user data
    patched_crc:  u32;
    first_run:    u32;
    run_count:    u16;
    flags:        u16;
    subheader:    [4] u8;
}
#assert size_of(Bundle_Sector) == 32;

Bundle_Run :: struct {
    offset:   u16;   // in the sector's 2048 user bytes
    length:   u16;
    data_off: u32;   // in the data blob
}
#assert size_of(Bundle_Run) == 8;

Bundle :: struct {
    raw:     string;   // the whole file; the views below point into it
    header:  *Bundle_Header;
    sectors: [] Bundle_Sector;
    runs:    [] Bundle_Run;
    data:    *u8;
}

// Validates everything up front, so the patcher never indexes out of range.
parse_bundle :: (raw: string) -> Bundle, ok: bool, error: string {
    b: Bundle;
    b.raw = raw;
    if raw.count < BUNDLE_HEADER_SIZE + 4  return b, false, "the patch data is truncated";

    body_count := raw.count - 4;
    trailer := (cast(*u32) (raw.data + body_count)).*;
    if crc32_update(0, raw.data, body_count) != trailer  return b, false, "the patch data is corrupt (CRC mismatch)";

    h := cast(*Bundle_Header) raw.data;
    if memcmp(h.magic.data, BUNDLE_MAGIC.data, 4) != 0  return b, false, "not a .tkp patch file";
    if h.version != BUNDLE_VERSION  return b, false, tprint("unsupported patch file version %", h.version);

    sectors_at := BUNDLE_HEADER_SIZE;
    runs_at    := sectors_at + cast(s64) h.sector_count * size_of(Bundle_Sector);
    data_at    := runs_at    + cast(s64) h.run_count    * size_of(Bundle_Run);
    if data_at + h.data_size != body_count  return b, false, "the patch file's sizes don't add up";

    b.header = h;
    b.sectors.data  = cast(*Bundle_Sector) (raw.data + sectors_at);
    b.sectors.count = h.sector_count;
    b.runs.data     = cast(*Bundle_Run) (raw.data + runs_at);
    b.runs.count    = h.run_count;
    b.data          = raw.data + data_at;

    previous: s64 = -1;
    max_lba := cast(s64) (h.track_size / SECTOR_SIZE);
    for s: b.sectors {
        if s.lba <= previous || s.lba >= max_lba  return b, false, "the patch file's sector table is invalid";
        previous = s.lba;
        if cast(s64) s.first_run + s.run_count > h.run_count  return b, false, "the patch file's run table is invalid";
        copy := (s.flags & SECTOR_COPY) != 0;
        if (s.flags & ~cast(u16) (SECTOR_COPY | SECTOR_SUBHEADER)) || copy != (s.source != s.lba) || s.source >= max_lba
            return b, false, "the patch file's sector table is invalid";
    }
    // A copy's source must be an untouched sector, so it's read as on the original disc.
    for s: b.sectors {
        if !(s.flags & SECTOR_COPY)  continue;
        if find_sector(*b, s.source) >= 0  return b, false, "the patch file's sector table is invalid";
    }
    for r: b.runs {
        if cast(s64) r.offset + r.length > DATA_SIZE || cast(s64) r.data_off + r.length > h.data_size
            return b, false, "the patch file's run table is invalid";
    }
    return b, true, "";
}

// Index of the sector entry for `lba`, or -1 (the table is sorted).
find_sector :: (b: *Bundle, lba: u32) -> s64 {
    lo, hi := 0, b.sectors.count - 1;
    while lo <= hi {
        mid := (lo + hi) / 2;
        v := b.sectors[mid].lba;
        if v == lba  return mid;
        if v < lba  lo = mid + 1;
        else        hi = mid - 1;
    }
    return -1;
}

// Apply one sector's runs to its 2048 user bytes.
apply_runs :: (b: *Bundle, s: Bundle_Sector, user_data: *u8) {
    for i: 0..cast(s64) s.run_count - 1 {
        r := b.runs[s.first_run + i];
        memcpy(user_data + r.offset, b.data + r.data_off, r.length);
    }
}

translation_id_short :: (b: *Bundle) -> string {
    hex :: "0123456789abcdef";
    s := talloc_string(12);
    for i: 0..5 {
        s[2 * i]     = hex[b.header.translation_id[i] >> 4];
        s[2 * i + 1] = hex[b.header.translation_id[i] & 0xF];
    }
    return s;
}
