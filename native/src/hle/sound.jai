// libsnd and libspu, the hardware side, natively (docs/native-port.md
// "Sound"). The game's sequencer and voice allocator (libsnd) stay
// recompiled: they keep per-voice register shadows in RAM and, once a tick
// (a VSync callback, 60 Hz), _SsVmFlush pushes the changed ones to the
// sound chip. The 20 functions that touched the chip are replaced here by
// native code that does their RAM bookkeeping exactly as the original
// (read from its MIPS, 2026-11-30; hooks.txt has each one's evidence) and
// drives the native voices (audio/spu.jai) by meaning: a voice's volume,
// pitch, addresses and ADSR, key on/off, the main, reverb and CD volumes,
// the reverb settings, sound RAM transfers.

#scope_file

// Guest memory.
r8  :: (a: u32) -> u8  { p := guest_ptr(a, 1); return ifx p then p.* else 0; }
r16 :: (a: u32) -> u16 { p := guest_ptr(a, 2); return ifx p then (cast(*u16) p).* else 0; }
r32 :: (a: u32) -> u32 { p := guest_ptr(a, 4); return ifx p then (cast(*u32) p).* else 0; }
w8  :: (a: u32, v: u8)  { p := guest_ptr(a, 1); if p  p.* = v; }
w16 :: (a: u32, v: u16) { p := guest_ptr(a, 2); if p { (cast(*u16) p).* = v; } }
w32 :: (a: u32, v: u32) { p := guest_ptr(a, 4); if p { (cast(*u32) p).* = v; } }
s8_at  :: (a: u32) -> s32 { return cast(s32) (cast,no_check(s8) r8(a)); }
s16_at :: (a: u32) -> s32 { return cast(s32) (cast,no_check(s16) r16(a)); }

// libsnd's voice manager (addresses from _SsVmFlush / _SsVmInit).
VM_VOICES     :: 0x8012_9580;   // s8: voices in use (24)
VM_RECORDS    :: 0x800E_5B50;   // 0x18 per voice: +0 VAG, +2 age, +4 pitch, +6 envelope copy, ..., +0x17 keyed
VM_SHADOWS    :: 0x800E_5E98;   // 0x10 per voice: +0 volL, +2 volR, +4 pitch, +6 start, +8 ADSR1, +0xA ADSR2
VM_DIRTY      :: 0x800E_6018;   // a byte per voice: 1 volume, 4 pitch, 8 start, 0x10 ADSR
VM_HIST       :: 0x800E_6030;   // u32 x16: voices silent at each of the last 16 ticks
VM_HIST_INDEX :: 0x800E_60F8;
VM_AUTO_OFF   :: 0x8012_9618;   // s8: auto key-off mode (the game sets 1: off)
KON_LO :: 0x8012_95C8; KON_HI :: 0x8012_95D0;
KOFF_LO :: 0x8012_95D8; KOFF_HI :: 0x8012_95E0;
EON_LO :: 0x8012_95B8; EON_HI :: 0x8012_95C0;

// libspu's globals.
SPU_XFER_ADDR  :: 0x800D_CBD4;  // u16: transfer address, 8-byte units
SPU_XFER_MODE  :: 0x800D_CBD8;
SPU_ADDR_BYTES :: 0x800D_CBDC;
SPU_ROUND      :: 0x800D_CBE0;  // 2: round addresses up to the unit
SPU_SHIFT      :: 0x800D_CBE4;  // 3
SPU_UNIT       :: 0x800D_CBE8;  // 8
SPU_MASK       :: 0x800D_CBEC;  // 7
SPU_IDLE       :: 0x800D_CBF0;  // 1 idle, 0 a transfer is running
SPU_XFER_CALLBACK :: 0x800D_CBF4;
SPU_DIRECTION  :: 0x800D_CC8C;  // 0 write to sound RAM, 1 read
SPU_DMA_BUF    :: 0x800D_CC90;
SPU_DMA_BLOCKS :: 0x800D_CC94;
REV_ON         :: 0x800D_CFA4;
REV_RESERVE    :: 0x800D_CFA8;
REV_MODE       :: 0x800D_CFB0;
REV_DEPTH_L    :: 0x800D_CFB4;
REV_DEPTH_R    :: 0x800D_CFB6;
REV_DELAY      :: 0x800D_CFB8;
REV_FEEDBACK   :: 0x800D_CFBC;
REV_WORK       :: 0x800D_CFC4;  // work area start, 8-byte units
REV_WORK_TABLE :: 0x800D_CCA0;  // u32 per mode
REV_PRESETS    :: 0x800D_CCF0;  // 0x44 bytes per mode: mask, 32 reverb parameters

// --- Applying what the library meant --------------------------------

voice_set :: (k: s64, field: s64, value: u16) {
    if k < 0 || k >= VOICES  return;
    v := *spu.voices[k];
    if field == {
      case 0; spu_set_volume(*v.vol_l, value);
      case 1; spu_set_volume(*v.vol_r, value);
      case 2; v.pitch = value;
      case 3; v.start = (cast(u32) value) * 8;
      case 4; v.adsr1 = value;
      case 5; v.adsr2 = value;
      case 7; spu_set_repeat(v, (cast(u32) value) * 8);
    }
}

set_cnt :: (value: u16) {
    spu.cnt = value;
    spu.enabled = (value & 0x8000) != 0;
    spu.unmuted = (value & 0x4000) != 0;
    spu.noise_clock = cast(u8) ((value >> 8) & 0x3F);
    spu.reverb_on = (value & 0x80) != 0;
    spu.cd_reverb = (value & 4) != 0;
    spu.cd_on = (value & 1) != 0;
}

set_reverb_base :: (units: u16) {
    spu.reverb.base = (cast(u32) units) * 8;
    spu.reverb.current = spu.reverb.base;
}

// One of the main registers 0x1D80-0x1D9E by index 0-15 (as _SsInit's table lists them).
main_set :: (index: s64, value: u16) {
    if index == {
      case 0; spu_set_volume(*spu.main_l, value);
      case 1; spu_set_volume(*spu.main_r, value);
      case 2; spu.reverb_vol_l = cast,no_check(s16) value;
      case 3; spu.reverb_vol_r = cast,no_check(s16) value;
      case 4; spu_key_on(value);
      case 5; spu_key_on((cast(u32) value & 0xFF) << 16);
      case 6; spu_key_off(value);
      case 7; spu_key_off((cast(u32) value & 0xFF) << 16);
      case 8; spu.pmon = (spu.pmon & 0xFF_0000) | value;
      case 9; spu.pmon = (spu.pmon & 0xFFFF) | ((cast(u32) value & 0xFF) << 16);
      case 10; spu.non = (spu.non & 0xFF_0000) | value;
      case 11; spu.non = (spu.non & 0xFFFF) | ((cast(u32) value & 0xFF) << 16);
      case 12; spu.eon = (spu.eon & 0xFF_0000) | value;
      case 13; spu.eon = (spu.eon & 0xFFFF) | ((cast(u32) value & 0xFF) << 16);
      case 14; spu.endx = (spu.endx & 0xFF_0000) | value;
      case 15; spu.endx = (spu.endx & 0xFFFF) | ((cast(u32) value & 0xFF) << 16);
    }
}

// Reset a voice as _SsVmInit and SsUtAllKeyOff do, with `ff` at record +0xA.
vm_reset_voice :: (k: s64, a_field: u16) {
    rec := VM_RECORDS + cast(u32) (k * 0x18);
    w16(rec + 2, 0x18); w16(rec + 0, 0xFF); w8(rec + 0x17, 0);
    w16(rec + 4, 0); w16(rec + 6, 0); w16(rec + 0xA, a_field);
    w16(rec + 0xC, 0); w16(rec + 0xE, 0); w16(rec + 0x10, 0xFF);
    voice_set(k, 0, 0); voice_set(k, 1, 0);
    voice_set(k, 4, 0x80FF); voice_set(k, 3, 0x200);
    voice_set(k, 5, 0x4000); voice_set(k, 2, 0x1000);
    w16(0x8012_95AA, cast(u16) k);
    call_guest(0x8008_CE50, 1);   // vm key-off of *0x801295AA: its KOFF shadow bit
}

round_addr :: (addr: u32) -> u32 {
    a := addr;
    unit := r32(SPU_UNIT);
    if r32(SPU_ROUND) && unit && (a % unit)  a = (a + unit) & ~r32(SPU_MASK);
    return a;
}

// --- libsnd ----------------------------------------------------------

ss_vm_flush :: () {
    n := (r32(VM_HIST_INDEX) + 1) & 15;
    w32(VM_HIST_INDEX, n);
    hist := VM_HIST + n * 4;
    w32(hist, 0);
    count := s8_at(VM_VOICES);
    for k: 0..cast(s64) count - 1 {
        level := ifx k < VOICES then spu_voice_level(k) else 0;
        w16(VM_RECORDS + 6 + cast(u32) (k * 0x18), level);
        if !level  w32(hist, r32(hist) | (cast(u32) 1 << k));
    }
    if s8_at(VM_AUTO_OFF) == 0 {
        silent: u32 = 0xFFFF_FFFF;
        for i: 0..14  silent &= r32(VM_HIST + cast(u32) (i * 4));
        for k: 0..cast(s64) s8_at(VM_VOICES) - 1  if silent & (cast(u32) 1 << k)  w8(VM_RECORDS + 0x17 + cast(u32) (k * 0x18), 0);
    }
    w16(KON_LO, r16(KON_LO) & ~r16(KOFF_LO));
    w16(KON_HI, r16(KON_HI) & ~r16(KOFF_HI));
    for k: 0..23 {
        d := r8(VM_DIRTY + cast(u32) k);
        sh := VM_SHADOWS + cast(u32) (k * 0x10);
        if d & 1    { voice_set(k, 0, r16(sh)); voice_set(k, 1, r16(sh + 2)); }
        if d & 4    voice_set(k, 2, r16(sh + 4));
        if d & 8    voice_set(k, 3, r16(sh + 6));
        if d & 0x10 { voice_set(k, 4, r16(sh + 8)); voice_set(k, 5, r16(sh + 0xA)); }
        w8(VM_DIRTY + cast(u32) k, 0);
    }
    koff_lo := r16(KOFF_LO); w16(KOFF_LO, 0);
    koff_hi := r16(KOFF_HI); w16(KOFF_HI, 0);
    kon_lo := r16(KON_LO); w16(KON_LO, 0);
    kon_hi := r16(KON_HI); w16(KON_HI, 0);
    main_set(5, kon_hi); main_set(4, kon_lo);
    main_set(7, koff_hi); main_set(6, koff_lo);
    main_set(13, r16(EON_HI)); main_set(12, r16(EON_LO));
}

ss_vm_init :: (voices: s32) {
    call_guest(0x8009_5730, 0);              // the transfer-idle flag
    w16(0x8012_95F0, 0); w16(0x8012_95E8, 0);
    call_guest(0x8009_5BC0, 0x20, 0x800E_6070);   // SpuInitMalloc(32, table)
    for i: 0..0xBF  w16(VM_SHADOWS + cast(u32) (i * 2), 0);
    for i: 0..23  w8(VM_DIRTY + cast(u32) i, 0);
    w16(0x8012_93C0, 0);
    for i: 0..15  w8(0x8012_93B0 + cast(u32) i, 0);
    n := cast(s32) (cast,no_check(s8) voices);
    w8(VM_VOICES, cast,no_check(u8) (ifx (cast(u32) n & 0xFFFF) < 24 then n else 24));
    for k: 0..cast(s64) s8_at(VM_VOICES) - 1  vm_reset_voice(k, 0xFFFF);
    for i: 0..32 {
        e := 0x800E_5D90 + cast(u32) (i * 8);
        w16(e, 0x7F); w16(e + 2, 0x7F); w16(e + 4, 0x7F); w16(e + 6, 0x40);
    }
    w16(KON_LO, 0); w16(KON_HI, 0); w16(KOFF_LO, 0); w16(EON_LO, 0); w16(EON_HI, 0);
    w32(0x8012_9600, 0); w16(0x8012_9608, 0x3FFF); w16(0x8012_960A, 0x3FFF);
    w32(0x8012_9604, 0); w8(VM_AUTO_OFF, 0); w16(0x8012_95B0, 0);
    w16(0x8012_9418, 0x80);
    ss_vm_flush();
}

#scope_export

// 0x8008B7B0 _SsInit(hot)
hle_ss_init :: (t: *Tk) {
    hot := hle_arg(t, 0);
    call_guest(0x800A_D280);                                   // ResetCallback
    call_guest(ifx hot then cast(u32) 0x8009_5690 else 0x8009_5670);   // SpuInitHot / SpuInit
    for k: 0..23  for f: 0..7  voice_set(k, f, r16(0x800D_C990 + cast(u32) (f * 2)));
    for i: 0..15  main_set(i, r16(0x800D_C9A0 + cast(u32) (i * 2)));
    ss_vm_init(24);
    for i: 0..32 * 16 - 1  w32(0x8012_8AF0 + cast(u32) (i * 4), 0);
    w32(0x8012_92F0, 60); w32(0x8012_92F8, 0); w32(0x8012_9300, 0);
}

hle_ss_vm_init  :: (t: *Tk) { ss_vm_init(cast(s32) hle_arg(t, 0)); }
hle_ss_vm_flush :: (t: *Tk) { ss_vm_flush(); }

// 0x8008FD68 SsUtAllKeyOff(mode): every voice reset and keyed off (mode unused).
hle_ss_ut_all_key_off :: (t: *Tk) {
    for k: 0..cast(s64) s8_at(VM_VOICES) - 1  vm_reset_voice(k, 0xFF);
}

// 0x8008D1DC vmNoiseOn(voice)
hle_vm_noise_on :: (t: *Tk) {
    voice := hle_arg(t, 0) & 0xFF;
    i := cast(u32) s16_at(0x8012_95A6);
    seq := 0x800E_5D90 + i * 8;
    progvol := s8_at(0x8012_959A);
    l := cast(u32) ((cast(s32) r16(seq + 2) * 129) * progvol) / 127;
    r := cast(u32) ((cast(s32) r16(seq + 4) * 129) * progvol) / 127;
    tonevol := s8_at(0x8012_959D);
    l = cast(u32) (cast(s32) l * tonevol) / 127;
    r = cast(u32) (cast(s32) r * tonevol) / 127;
    pan := cast(u32) s8_at(0x8012_959E);
    if pan < 0x40  r = (r * pan) >> 6; else l = (l * (127 - pan)) >> 6;
    pan = cast(u32) s8_at(0x8012_959B);
    if pan < 0x40  r = (r * pan) >> 6; else l = (l * pan) >> 6;     // (sic: p, not 127 - p)
    pan = cast(u32) s8_at(0x8012_9595);
    if pan < 0x40  r = (pan * r) >> 6; else l = (l * (127 - pan)) >> 6;
    if s16_at(0x8012_95B0) == 1 { if l < r  l = r; else r = l; }
    clock := cast(u16) ((((s8_at(0x8012_9592) - s8_at(0x8012_95A0)) & 0x3F)) << 8);
    set_cnt((spu.cnt & 0xC0FF) | clock);
    sh := VM_SHADOWS + voice * 0x10;
    w16(sh + 2, cast(u16) r); w16(sh, cast(u16) l);
    w8(VM_DIRTY + voice, r8(VM_DIRTY + voice) | 3);
    lo: u16 = ifx voice < 16 then cast(u16) (1 << voice) else 0;
    hi: u16 = ifx voice < 16 then 0 else cast(u16) (1 << (voice - 16));
    rec := VM_RECORDS + voice * 0x18;
    w8(rec + 0x17, 1); w16(rec + 4, 10);
    kon_lo := lo | r16(KON_LO); w16(KON_LO, kon_lo);
    kon_hi := hi | r16(KON_HI); w16(KON_HI, kon_hi);
    w16(KOFF_LO, r16(KOFF_LO) & ~kon_lo);
    w16(KOFF_HI, r16(KOFF_HI) & ~kon_hi);
    if r8(0x8012_95A4) & 4 { w16(EON_LO, lo | r16(EON_LO)); w16(EON_HI, hi | r16(EON_HI)); }
    else { w16(EON_LO, r16(EON_LO) & ~lo); w16(EON_HI, r16(EON_HI) & ~hi); }
    main_set(10, lo); main_set(11, hi);   // noise for this voice only
}

// 0x8008D690 vmNoiseOff(voice)
hle_vm_noise_off :: (t: *Tk) {
    voice := hle_arg(t, 0) & 0xFF;
    rec := VM_RECORDS + voice * 0x18;
    w8(rec + 0x17, 0); w16(rec + 4, 0);
    main_set(10, 0); main_set(11, 0);
}

// --- libspu ----------------------------------------------------------

// 0x80094FF0 SpuSetCommonAttr(attr), this libspu's own layout.
spu_set_common_attr :: (a: u32) {
    mask := r32(a);
    all := mask == 0;
    on :: (bit: u32) -> bool #expand { return all || (mask & bit) != 0; }
    if on(0x0001)  main_set(0, r16(a + 4));
    if on(0x0002)  main_set(1, r16(a + 6));
    if on(0x0004)  main_set(2, r16(a + 8));
    if on(0x0008)  main_set(3, r16(a + 0xA));
    if on(0x0010)  spu.cd_vol_l = cast,no_check(s16) r16(a + 0xC);
    if on(0x0020)  spu.cd_vol_r = cast,no_check(s16) r16(a + 0xE);
    cnt := spu.cnt;
    if on(0x0100)  cnt = ifx r32(a + 0x10) then cnt | 4 else cnt & ~cast(u16) 4;
    if on(0x0400)  cnt = ifx r32(a + 0x14) then cnt | 1 else cnt & ~cast(u16) 1;
    if on(0x0040)  spu.ext_vol_l = cast,no_check(s16) r16(a + 0x18);
    if on(0x0080)  spu.ext_vol_r = cast,no_check(s16) r16(a + 0x1A);
    if on(0x0200)  cnt = ifx r32(a + 0x1C) then cnt | 8 else cnt & ~cast(u16) 8;
    if on(0x0800)  cnt = ifx r32(a + 0x20) then cnt | 2 else cnt & ~cast(u16) 2;
    if on(0x1000)  cnt = (cnt & 0xC0FF) | ((r16(a + 0x24) & 0x3F) << 8);
    if on(0x2000)  cnt = (cnt & ~cast(u16) 0x80) | ((r16(a + 0x26) & 1) << 7);
    set_cnt(cnt);
}

hle_spu_set_common_attr :: (t: *Tk) { spu_set_common_attr(hle_arg(t, 0)); hle_ret(t, 0); }

// 0x80095410 SpuGetCommonAttr(attr) (unused by the game; kept complete).
hle_spu_get_common_attr :: (t: *Tk) {
    a := hle_arg(t, 0);
    w16(a + 4, spu.main_l.raw); w16(a + 6, spu.main_r.raw);
    w16(a + 8, cast,no_check(u16) spu.reverb_vol_l); w16(a + 0xA, cast,no_check(u16) spu.reverb_vol_r);
    w16(a + 0xC, cast,no_check(u16) spu.cd_vol_l); w16(a + 0xE, cast,no_check(u16) spu.cd_vol_r);
    w32(a + 0x10, cast(u32) ((spu.cnt >> 2) & 1)); w32(a + 0x14, cast(u32) (spu.cnt & 1));
    w32(a + 0x2C, spu.endx);
    hle_ret(t, 0);
}

// 0x80094CE0 libspu's control dispatcher (unused, id, value pointer).
hle_spu_control :: (t: *Tk) {
    id := hle_arg(t, 1); p := hle_arg(t, 2);
    shift := r32(SPU_SHIFT);
    if id == {
      case 0x13; spu.irq_addr = round_addr(r32(p));
      case 0x14; w32(p, spu.irq_addr);
      case 0x2B; w16(SPU_XFER_ADDR, cast(u16) ((round_addr(r32(p)) >> shift) & 0xFFFF));
      case 0x2D; w32(p, (cast(u32) r16(SPU_XFER_ADDR)) << shift);
      case 0x2E; w32(SPU_XFER_MODE, r32(p));
      case 0x2F; w32(p, r32(SPU_XFER_MODE));
      case 0x61; set_reverb_base(r16(p));
      case 0x68; set_reverb_base(cast(u16) ((round_addr(r32(p)) >> shift) & 0xFFFF));
      case 0x69; w32(p, spu.reverb.base);
      case 0x100; spu_set_common_attr(p);
      case 0x101; t.r[4] = p; hle_spu_get_common_attr(t);
    }
    hle_ret(t, 0);
}

// 0x80095C20 SpuSetReverb(on)
hle_spu_set_reverb :: (t: *Tk) {
    on := hle_arg(t, 0);
    if on == 0 {
        w32(REV_ON, 0); set_cnt(spu.cnt & ~cast(u16) 0x80);
    } else if on == 1 {
        if r32(REV_RESERVE) == 1 || call_guest(0x8009_7948, r32(REV_WORK)) == 0 {
            w32(REV_ON, 1); set_cnt(spu.cnt | 0x80);
        } else {
            w32(REV_ON, 0); set_cnt(spu.cnt & ~cast(u16) 0x80);
        }
    }
    hle_ret(t, r32(REV_ON));
}

// The 32 reverb parameters from a block (u32 mask, 32 u16), mask 0 = all.
set_reverb_params :: (block: *u8) {
    mask := (cast(*u32) block).*;
    regs := cast(*u16) (block + 4);
    for i: 0..31  if mask == 0 || (mask & (cast(u32) 1 << i))  spu.reverb.regs[i] = regs[i];
}

hle_spu_set_reverb_attr :: (t: *Tk) {
    p := guest_ptr(hle_arg(t, 0), 0x44);
    if p  set_reverb_params(p);
}

// 0x80095D60 SpuSetReverbModeParam(attr)
hle_spu_set_reverb_mode_param :: (t: *Tk) {
    p := hle_arg(t, 0);
    mask := r32(p);
    all := mask == 0;
    local: [0x44] u8;
    local_mask :: () -> *u32 #expand { return cast(*u32) local.data; }
    reg :: (i: s64) -> *u16 #expand { return cast(*u16) (local.data + 4 + i * 2); }
    load_preset :: (mode: u32) #expand {
        src := guest_ptr(REV_PRESETS + mode * 0x44, 0x44);
        if src  memcpy(local.data, src, 0x44);
    }
    clear := false; mode_set := false; delay_set := false; feedback_set := false;
    if all || (mask & 1) {
        mode := r32(p + 4);
        if mode & 0x100 { clear = true; mode &= ~cast(u32) 0x100; }
        if cast(s32) mode >= 10 || cast(s32) mode < 0 { hle_ret(t, 0xFFFF_FFFF); return; }
        work := r32(REV_WORK_TABLE + mode * 4);
        if call_guest(0x8009_7948, work) != 0 { hle_ret(t, 0xFFFF_FFFF); return; }
        w32(REV_MODE, mode);
        w32(REV_WORK, work);
        mode_set = true;
        load_preset(mode);
        if mode == 7 { w32(REV_FEEDBACK, 0x7F); w32(REV_DELAY, 0x7F); }
        else if mode == 8 { w32(REV_FEEDBACK, 0); w32(REV_DELAY, 0x7F); }
        else { w32(REV_FEEDBACK, 0); w32(REV_DELAY, 0); }
    }
    current := r32(REV_MODE);
    if all || (mask & 8) {
        if current == 7 || current == 8 {
            delay_set = true;
            if !mode_set { load_preset(current); local_mask().* = 0x0C01_1C00; }
            w32(REV_DELAY, r32(p + 0xC));
            d := cast(s32) r32(REV_DELAY);
            x := (d << 12) / 127;
            reg(10).* = cast,no_check(u16) ((d << 13) / 127 - cast(s32) reg(0).*);
            reg(11).* = cast,no_check(u16) (x - cast(s32) reg(1).*);
            reg(12).* = cast,no_check(u16) (x + cast(s32) reg(13).*);
            reg(16).* = cast,no_check(u16) (x + cast(s32) reg(17).*);
            reg(26).* = cast,no_check(u16) (x + cast(s32) reg(28).*);
            reg(27).* = cast,no_check(u16) (x + cast(s32) reg(29).*);
        } else {
            w32(REV_DELAY, 0);
        }
    }
    if all || (mask & 0x10) {
        if current == 7 || current == 8 {
            feedback_set = true;
            if !mode_set {
                if !delay_set { load_preset(current); local_mask().* = 0x80; }
                else local_mask().* |= 0x80;
            }
            w32(REV_FEEDBACK, r32(p + 0x10));
            fb := cast(s32) r32(REV_FEEDBACK);
            reg(7).* = cast,no_check(u16) ((fb * 0x8100) / 127);
        } else {
            w32(REV_FEEDBACK, 0);
        }
    }
    was_on := false;
    if mode_set {
        was_on = (spu.cnt & 0x80) != 0;
        if was_on  set_cnt(spu.cnt & ~cast(u16) 0x80);
    }
    if !mode_set {
        if all || (mask & 2) { main_set(2, r16(p + 8)); w16(REV_DEPTH_L, r16(p + 8)); }
        if all || (mask & 4) { main_set(3, r16(p + 0xA)); w16(REV_DEPTH_R, r16(p + 0xA)); }
    } else {
        main_set(2, 0); main_set(3, 0); w16(REV_DEPTH_L, 0); w16(REV_DEPTH_R, 0);
    }
    if mode_set || delay_set || feedback_set  set_reverb_params(local.data);
    if clear  call_guest(0x8009_49B0, r32(REV_MODE));   // SpuClearReverbWorkArea (through the native transfer)
    if mode_set  set_reverb_base(cast(u16) r32(REV_WORK));
    if mode_set && was_on  set_cnt(spu.cnt | 0x80);
    hle_ret(t, 0);
}

// 0x8009694C _spu_init(hot)
hle_spu_init :: (t: *Tk) {
    hot := hle_arg(t, 0);
    w32(SPU_XFER_MODE, 0); w32(SPU_ADDR_BYTES, 0); w16(SPU_XFER_ADDR, 0);
    set_cnt(0);
    w32(0x800D_CC2C, 0);
    w32(SPU_ROUND, 2); w32(SPU_SHIFT, 3); w32(SPU_UNIT, 8); w32(SPU_MASK, 7);
    main_set(0, 0); main_set(1, 0); main_set(2, 0); main_set(3, 0);
    main_set(6, 0xFFFF); main_set(7, 0xFF);
    main_set(12, 0); main_set(13, 0);
    if !hot {
        main_set(8, 0); main_set(9, 0); main_set(10, 0); main_set(11, 0);
        spu.cd_vol_l = 0; spu.cd_vol_r = 0; spu.ext_vol_l = 0; spu.ext_vol_r = 0;
        w16(SPU_XFER_ADDR, 0x200);
        src := guest_ptr(0x800D_CC14, 16);
        if src  spu_write_ram(0x200 * 8, src, 16);   // a silent looping block at 0x1000
        for k: 0..VOICES - 1 {
            voice_set(k, 0, 0); voice_set(k, 1, 0); voice_set(k, 2, 0x3FFF);
            voice_set(k, 3, 0x200); voice_set(k, 4, 0); voice_set(k, 5, 0);
        }
        main_set(4, 0xFFFF); main_set(5, 0xFF);
        main_set(6, 0xFFFF); main_set(7, 0xFF);
    }
    set_cnt(0xC000);
    w32(SPU_IDLE, 1); w32(SPU_XFER_CALLBACK, 0); w32(0x800D_CBF8, 0);
    hle_ret(t, 0);
}

// 0x80096C60 _spu_setVoiceAttr(attr) (only _spu_init calls it; kept complete).
hle_spu_set_voice_attr :: (t: *Tk) {
    a := hle_arg(t, 0);
    voices := r32(a); mask := r32(a + 4);
    all := mask == 0;
    for k: 0..VOICES - 1  if voices & (cast(u32) 1 << k) {
        if all || (mask & 1)  voice_set(k, 0, r16(a + 8));
        if all || (mask & 2)  voice_set(k, 1, r16(a + 0xA));
        if all || (mask & 4)  voice_set(k, 2, r16(a + 0x10));
        if all || (mask & 8) {
            s := r32(a + 0x14);
            voice_set(k, 3, ifx r32(SPU_ADDR_BYTES) then cast(u16) ((round_addr(s) >> 3) & 0xFFFF) else cast(u16) s);
        }
        if all || (mask & 0x10) { adsr := r32(a + 0x1C); voice_set(k, 4, cast(u16) (adsr >> 16)); voice_set(k, 5, cast(u16) adsr); }
        if all || (mask & 0x100)  voice_set(k, 7, cast(u16) r32(a + 0x18));
    }
    hle_ret(t, 0);
}

// 0x80096ED8 _spu_writeByIO(buf, bytes): RAM to sound RAM at the transfer address.
hle_spu_write_by_io :: (t: *Tk) {
    buf := hle_arg(t, 0); bytes := cast(s64) hle_arg(t, 1);
    src := guest_ptr(buf, bytes);
    if src  spu_write_ram((cast(u32) r16(SPU_XFER_ADDR)) * 8, src, bytes);
}

// 0x800972B0 _spu_t(mode, ...): the steps of a DMA transfer.
hle_spu_t :: (t: *Tk) {
    mode := hle_arg(t, 0);
    if mode == {
      case 2; w16(SPU_XFER_ADDR, cast(u16) ((hle_arg(t, 1) >> 3) & 0xFFFF));
      case 1; w32(SPU_DIRECTION, 0);
      case 0; w32(SPU_DIRECTION, 1);
      case 3;
        buf := hle_arg(t, 1); bytes := cast(s64) hle_arg(t, 2);
        blocks := (bytes + 63) / 64;
        count := blocks * 64;
        addr := (cast(u32) r16(SPU_XFER_ADDR)) * 8;
        p := guest_ptr(buf, count);
        if p {
            if r32(SPU_DIRECTION) == 0  spu_write_ram(addr, p, count);
            else spu_read_ram(addr, p, count);
        }
        w32(SPU_DMA_BUF, buf); w32(SPU_DMA_BLOCKS, cast(u32) blocks);
        // Done at once: what the DMA4 interrupt handler 0x800970F8 does next.
        callback := r32(SPU_XFER_CALLBACK);
        if callback  call_guest(callback);
        else deliver_event(0xF000_0009, 0x20);
    }
    hle_ret(t, 0);
}

// 0x80097660 _spu_FsetRXX(index, value, is_addr): only the reverb work area (0xD1) is set this way.
hle_spu_fset_rxx :: (t: *Tk) {
    index := hle_arg(t, 0); value := hle_arg(t, 1);
    if hle_arg(t, 2)  value = (value >> r32(SPU_SHIFT)) & 0xFFFF;
    if index == 0xD1  set_reverb_base(cast(u16) value);
    else  print("sound: _spu_FsetRXX(0x%, 0x%) not handled\n", formatInt(index, base = 16), formatInt(value, base = 16));
}

// 0x800976AC _spu_FsetRXXa(index, addr): -2 the rounded address, -1 it in 8-byte units.
hle_spu_fset_rxxa :: (t: *Tk) {
    index := cast,no_check(s32) hle_arg(t, 0);   // -1 and -2 arrive as 0xFFFFFFFF and 0xFFFFFFFE
    addr := round_addr(hle_arg(t, 1));
    units := (addr >> r32(SPU_SHIFT)) & 0xFFFF;
    if index == -2 { hle_ret(t, addr); return; }
    if index == -1 { hle_ret(t, units); return; }
    if index == 0xD1  set_reverb_base(cast(u16) units);
    else  print("sound: _spu_FsetRXXa(0x%) not handled\n", formatInt(index, base = 16));
    hle_ret(t, addr);
}

// 0x80094B80 SpuIsTransferCompleted(flag): transfers finish at once; idle again.
hle_spu_is_transfer_completed :: (t: *Tk) {
    w32(SPU_IDLE, 1);
    hle_ret(t, 1);
}
