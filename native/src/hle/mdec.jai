// libpress's MDEC layer, natively (docs/native-port.md "MDEC"). The game
// decodes BS stills (and, in P5, movies) through libpress: DecDCTvlc
// (0x80086870) runs on the CPU and stays recompiled; what it produces is a
// run-length stream that the MDEC chip turned into pixels. The six
// functions that drove the chip are replaced here (the decoding itself
// is mdec_decode.jai):
//
//   MDEC_rest(mode)   0x800869EC  mode 0: MDEC_in(0x800CA380, 32), the
//                                 quantization tables, and MDEC_in(0x800CA404,
//                                 32), the IDCT table (as the original does)
//   MDEC_in(buf, n)   0x80086AE0  buf[0] is the command, n words follow
//   MDEC_out(buf, n)  0x80086B74  the next n words of decoded pixels into buf
//   MDEC_in_sync / MDEC_out_sync  0x80086C00 / 0x80086C94: 0, done

#load "mdec_decode.jai";

#scope_file

mdec_in :: (buf: u32, words: s64) {
    m := *runtime.mdec;
    cmd := guest_u32(buf);
    data := guest_ptr(buf + 4, words * 4);
    if !data  return;
    if cmd >> 29 == {
      case 1;   // decode
        mdec_decode(m, cmd, cast(*u16) data, words * 2);
      case 2;   // quantization tables: luminance, then chrominance when bit 0 is set
        memcpy(m.quant_y.data, data, 64);
        if cmd & 1  memcpy(m.quant_c.data, data + 64, 64);
      case 3;   // the IDCT table
        memcpy(m.scale.data, data, 128);
    }
}

#scope_export

hle_mdec_reset :: (t: *Tk) {
    if hle_arg(t, 0) == 0 {
        mdec_in(0x800C_A380, 32);   // as MDEC_rest(0): command 0x40000001 and the two tables
        mdec_in(0x800C_A404, 32);   // command 0x60000000 and the IDCT table
    }
    array_reset_keeping_memory(*runtime.mdec.out);
    runtime.mdec.out_pos = 0;
}

hle_mdec_in :: (t: *Tk) {
    mdec_in(hle_arg(t, 0), cast(s64) hle_arg(t, 1));
    dma_complete(0);   // DMA0 (to the MDEC) done: DecDCTinCallback
}

hle_mdec_out :: (t: *Tk) {
    m := *runtime.mdec;
    words := (cast(s64) hle_arg(t, 1) >> 5) << 5;    // the DMA moves 32-word blocks
    dest := guest_ptr(hle_arg(t, 0), words * 4);
    if !dest  return;
    available := min(words * 4, m.out.count - m.out_pos);
    if available > 0  memcpy(dest, m.out.data + m.out_pos, available);
    if available < words * 4  memset(dest + max(available, 0), 0, words * 4 - max(available, 0));
    m.out_pos += max(available, 0);
    dma_complete(1);   // DMA1 (from the MDEC) done: DecDCToutCallback
}

hle_mdec_sync :: (t: *Tk) { hle_ret(t, 0); }
