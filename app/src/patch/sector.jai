// Raw MODE2/2352 sectors: layout, and EDC/ECC regeneration for Form 1.
// A port of tokipatch/cd.py (same tables and algorithm, see docs/native-app.md).
//
//   0x000  12  sync          0x018 2048 user data
//   0x00C   4  header        0x818    4 EDC (over 0x010..0x817)
//   0x010   8  subheader     0x81C  276 ECC (P then Q)

SECTOR_SIZE   :: 2352;
DATA_OFFSET   :: 0x18;
DATA_SIZE     :: 2048;
SUBMODE_FORM2 :: 0x20;

#scope_file
Ecc_Tables :: struct {
    f: [256] u8;
    b: [256] u8;
    edc: [256] u32;
}

ecc :: #run -> Ecc_Tables {
    t: Ecc_Tables;
    for i: 0..255 {
        j := cast(u8) (((i << 1) ^ (ifx i & 0x80 then 0x11D else 0)) & 0xFF);
        t.f[i] = j;
        t.b[i ^ j] = cast(u8) i;
        crc := cast(u32) i;
        for 1..8  crc = ifx crc & 1 then (crc >> 1) ^ 0xD8018001 else crc >> 1;
        t.edc[i] = crc;
    }
    return t;
};

ecc_block :: (src: *u8, major_count: s32, minor_count: s32, major_mult: s32, minor_inc: s32, out: *u8) {
    size := major_count * minor_count;
    for major: 0..major_count - 1 {
        index := (major >> 1) * major_mult + (major & 1);
        a: u8 = 0;
        b: u8 = 0;
        for 1..minor_count {
            t := src[index];
            index += minor_inc;
            if index >= size  index -= size;
            a ^= t;
            b ^= t;
            a = ecc.f[a];
        }
        a = ecc.b[ecc.f[a] ^ b];
        out[major] = a;
        out[major + major_count] = a ^ b;
    }
}

#scope_export
compute_edc :: (data: *u8, count: s64) -> u32 {
    crc: u32 = 0;
    for i: 0..count - 1  crc = (crc >> 8) ^ ecc.edc[(crc ^ data[i]) & 0xFF];
    return crc;
}

// Recompute EDC and ECC in place for a Mode 2 Form 1 sector.
regenerate_form1 :: (sector: *u8) {
    edc := compute_edc(sector + 0x10, 0x818 - 0x10);
    for i: 0..3  sector[0x818 + i] = cast(u8) ((edc >> (8 * i)) & 0xFF);
    // Mode 2 ECC is calculated as if the 4-byte header were zero.
    header: [4] u8;
    memcpy(header.data, sector + 0x0C, 4);
    memset(sector + 0x0C, 0, 4);
    ecc_block(sector + 0x0C, 86, 24, 2, 86, sector + 0x81C);    // P parity
    ecc_block(sector + 0x0C, 52, 43, 86, 88, sector + 0x8C8);   // Q parity
    memcpy(sector + 0x0C, header.data, 4);
}

is_form1 :: (sector: *u8) -> bool {
    return sector[0x0F] == 2 && !(sector[0x12] & SUBMODE_FORM2);
}
