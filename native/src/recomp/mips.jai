// R3000 instruction decoding for the recompiler. The Python reference is
// tools/native/mipsinfo.py; keep the two in step.

REG_NAMES :: string.[
    "zero", "at", "v0", "v1", "a0", "a1", "a2", "a3",
    "t0", "t1", "t2", "t3", "t4", "t5", "t6", "t7",
    "s0", "s1", "s2", "s3", "s4", "s5", "s6", "s7",
    "t8", "t9", "k0", "k1", "gp", "sp", "fp", "ra",
];
REG_RA :: 31;
REG_HI :: 32;   // bit numbers in read/write masks
REG_LO :: 33;

Op :: enum u8 {
    INVALID;
    NOP;
    SLL; SRL; SRA; SLLV; SRLV; SRAV;
    JR; JALR; SYSCALL; BREAK;
    MFHI; MTHI; MFLO; MTLO; MULT; MULTU; DIV; DIVU;
    ADD; ADDU; SUB; SUBU; AND; OR; XOR; NOR; SLT; SLTU;
    BLTZ; BGEZ; BLTZAL; BGEZAL;
    J; JAL; BEQ; BNE; BLEZ; BGTZ;
    ADDI; ADDIU; SLTI; SLTIU; ANDI; ORI; XORI; LUI;
    MFC0; MTC0; RFE; COP0_OTHER;
    MFC2; CFC2; MTC2; CTC2; COP2;
    LB; LH; LWL; LW; LBU; LHU; LWR;
    SB; SH; SWL; SW; SWR;
    LWC2; SWC2;
}

Kind :: enum u8 {
    INVALID; ALU; LOAD; STORE;
    BRANCH;   // conditional (or beq x,x), PC-relative, stays in the function
    JUMP;     // j
    JUMPR;    // jr
    CALL;     // jal, bltzal, bgezal
    CALLR;    // jalr
    COP0; COP2; SYS;
}

Insn :: struct {
    addr:   u32;
    word:   u32;
    op:     Op;
    kind:   Kind;
    rs, rt, rd, sa: u8;
    imm:    s32;     // sign- or zero-extended as the instruction uses it (LUI: already shifted)
    target: u32;     // branch/jump/call target (has_target)
    has_target: bool;
    conditional: bool;  // a branch or call with a fall-through
    size:   u8;      // memory access size
    reads:  u64;     // register bits (REG_HI/REG_LO for hi/lo)
    writes: u64;
}

is_cti :: (i: Insn) -> bool {
    return i.kind == .BRANCH || i.kind == .JUMP || i.kind == .JUMPR || i.kind == .CALL || i.kind == .CALLR;
}

reg_bit :: inline (r: u8) -> u64 { return ifx r == 0 then 0 else (cast(u64) 1) << r; }

sx16 :: inline (v: u32) -> s32 { return cast(s32) cast,no_check(s16) (v & 0xFFFF); }

decode :: (w: u32, addr: u32) -> Insn {
    i: Insn;
    i.addr = addr;
    i.word = w;
    op := w >> 26;
    i.rs = cast(u8) ((w >> 21) & 31);
    i.rt = cast(u8) ((w >> 16) & 31);
    i.rd = cast(u8) ((w >> 11) & 31);
    i.sa = cast(u8) ((w >> 6) & 31);
    fn  := w & 63;
    imm := w & 0xFFFF;
    rs, rt, rd := reg_bit(i.rs), reg_bit(i.rt), reg_bit(i.rd);
    HILO :: (cast(u64) 1 << REG_HI) | (cast(u64) 1 << REG_LO);

    alu :: (o: Op) #expand { i.op = o; i.kind = .ALU; }

    if op == 0 {
        if fn == {
          case 0x00; #through;
          case 0x02; #through;
          case 0x03;
            if w == 0 { alu(.NOP); return i; }
            alu(ifx fn == 0 then .SLL else ifx fn == 2 then .SRL else .SRA);
            i.imm = i.sa; i.reads = rt; i.writes = rd;
          case 0x04; alu(.SLLV); i.reads = rt | rs; i.writes = rd;
          case 0x06; alu(.SRLV); i.reads = rt | rs; i.writes = rd;
          case 0x07; alu(.SRAV); i.reads = rt | rs; i.writes = rd;
          case 0x08; i.op = .JR; i.kind = .JUMPR; i.reads = rs;
          case 0x09; i.op = .JALR; i.kind = .CALLR; i.reads = rs; i.writes = rd;
          case 0x0C; i.op = .SYSCALL; i.kind = .SYS; i.imm = cast(s32) ((w >> 6) & 0xFFFFF);
          case 0x0D; i.op = .BREAK; i.kind = .SYS; i.imm = cast(s32) ((w >> 6) & 0xFFFFF);
          case 0x10; alu(.MFHI); i.reads = (cast(u64) 1) << REG_HI; i.writes = rd;
          case 0x11; alu(.MTHI); i.reads = rs; i.writes = (cast(u64) 1) << REG_HI;
          case 0x12; alu(.MFLO); i.reads = (cast(u64) 1) << REG_LO; i.writes = rd;
          case 0x13; alu(.MTLO); i.reads = rs; i.writes = (cast(u64) 1) << REG_LO;
          case 0x18; alu(.MULT);  i.reads = rs | rt; i.writes = HILO;
          case 0x19; alu(.MULTU); i.reads = rs | rt; i.writes = HILO;
          case 0x1A; alu(.DIV);   i.reads = rs | rt; i.writes = HILO;
          case 0x1B; alu(.DIVU);  i.reads = rs | rt; i.writes = HILO;
          case 0x20; alu(.ADD);  i.reads = rs | rt; i.writes = rd;
          case 0x21; alu(.ADDU); i.reads = rs | rt; i.writes = rd;
          case 0x22; alu(.SUB);  i.reads = rs | rt; i.writes = rd;
          case 0x23; alu(.SUBU); i.reads = rs | rt; i.writes = rd;
          case 0x24; alu(.AND);  i.reads = rs | rt; i.writes = rd;
          case 0x25; alu(.OR);   i.reads = rs | rt; i.writes = rd;
          case 0x26; alu(.XOR);  i.reads = rs | rt; i.writes = rd;
          case 0x27; alu(.NOR);  i.reads = rs | rt; i.writes = rd;
          case 0x2A; alu(.SLT);  i.reads = rs | rt; i.writes = rd;
          case 0x2B; alu(.SLTU); i.reads = rs | rt; i.writes = rd;
          case; i.op = .INVALID; i.kind = .INVALID;
        }
        return i;
    }

    if op == 1 {
        i.target = addr + 4 + cast,no_check(u32) (sx16(imm) << 2);
        i.has_target = true;
        i.conditional = true;
        i.reads = rs;
        i.imm = sx16(imm);
        if i.rt == {
          case 0x00; i.op = .BLTZ; i.kind = .BRANCH;
          case 0x01; i.op = .BGEZ; i.kind = .BRANCH;
          case 0x10; i.op = .BLTZAL; i.kind = .CALL; i.writes = reg_bit(REG_RA);
          case 0x11; i.op = .BGEZAL; i.kind = .CALL; i.writes = reg_bit(REG_RA);
          case; i.op = .INVALID; i.kind = .INVALID;
        }
        return i;
    }

    if op == 2 || op == 3 {
        i.target = ((addr + 4) & 0xF000_0000) | ((w & 0x03FF_FFFF) << 2);
        i.has_target = true;
        if op == 2 { i.op = .J; i.kind = .JUMP; }
        else       { i.op = .JAL; i.kind = .CALL; i.writes = reg_bit(REG_RA); }
        return i;
    }

    if op >= 4 && op <= 7 {
        i.target = addr + 4 + cast,no_check(u32) (sx16(imm) << 2);
        i.has_target = true;
        i.kind = .BRANCH;
        i.imm = sx16(imm);
        if op == {
          case 4; i.op = .BEQ;  i.reads = rs | rt; i.conditional = i.rs != i.rt;
          case 5; i.op = .BNE;  i.reads = rs | rt; i.conditional = true;
          case 6; i.op = .BLEZ; i.reads = rs; i.conditional = true;
          case 7; i.op = .BGTZ; i.reads = rs; i.conditional = true;
        }
        return i;
    }

    if op >= 0x08 && op <= 0x0E {
        ops :: Op.[.ADDI, .ADDIU, .SLTI, .SLTIU, .ANDI, .ORI, .XORI];
        alu(ops[op - 8]);
        i.imm = ifx op >= 0x0C then cast(s32) imm else sx16(imm);
        i.reads = rs; i.writes = rt;
        return i;
    }

    if op == 0x0F { alu(.LUI); i.imm = cast,no_check(s32) (imm << 16); i.writes = rt; return i; }

    if op == 0x10 {
        i.kind = .COP0;
        if i.rs == 0x00      { i.op = .MFC0; i.writes = rt; }
        else if i.rs == 0x04 { i.op = .MTC0; i.reads = rt; }
        else if i.rs == 0x10 && fn == 0x10  i.op = .RFE;
        else i.op = .COP0_OTHER;
        return i;
    }

    if op == 0x12 {
        i.kind = .COP2;
        if i.rs & 0x10 { i.op = .COP2; i.imm = cast(s32) (w & 0x1FF_FFFF); return i; }
        if i.rs == {
          case 0x00; i.op = .MFC2; i.writes = rt;
          case 0x02; i.op = .CFC2; i.writes = rt;
          case 0x04; i.op = .MTC2; i.reads = rt;
          case 0x06; i.op = .CTC2; i.reads = rt;
          case; i.op = .INVALID; i.kind = .INVALID;
        }
        return i;
    }

    load :: (o: Op, size: u8) #expand {
        i.op = o; i.kind = .LOAD; i.size = size; i.imm = sx16(imm);
        i.reads = rs; i.writes = rt;
        if o == .LWL || o == .LWR  i.reads |= rt;
    }
    store :: (o: Op, size: u8) #expand {
        i.op = o; i.kind = .STORE; i.size = size; i.imm = sx16(imm);
        i.reads = rs | rt;
    }
    if op == {
      case 0x20; load(.LB, 1);
      case 0x21; load(.LH, 2);
      case 0x22; load(.LWL, 4);
      case 0x23; load(.LW, 4);
      case 0x24; load(.LBU, 1);
      case 0x25; load(.LHU, 2);
      case 0x26; load(.LWR, 4);
      case 0x28; store(.SB, 1);
      case 0x29; store(.SH, 2);
      case 0x2A; store(.SWL, 4);
      case 0x2B; store(.SW, 4);
      case 0x2E; store(.SWR, 4);
      case 0x32; i.op = .LWC2; i.kind = .LOAD; i.size = 4; i.imm = sx16(imm); i.reads = rs;
      case 0x3A; i.op = .SWC2; i.kind = .STORE; i.size = 4; i.imm = sx16(imm); i.reads = rs;
      case; i.op = .INVALID; i.kind = .INVALID;
    }
    return i;
}
