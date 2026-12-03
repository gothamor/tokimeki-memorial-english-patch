/* tk_runtime.h: what the generated game code needs (docs/native-port.md).
 *
 * Hand-written and committed; it holds no game code. Every generated C file
 * includes it. The layouts of Tk and Tk_Api must match
 * native/src/runtime/abi.jai exactly (tk_abi_check verifies the sizes and
 * offsets when game.dll or game.dylib is loaded).
 *
 * Compiled freestanding: no headers, no CRT, no imports. */

#ifndef TK_RUNTIME_H
#define TK_RUNTIME_H

typedef unsigned char      u8;
typedef signed char        s8;
typedef unsigned short     u16;
typedef signed short       s16;
typedef unsigned int       u32;
typedef signed int         s32;
typedef unsigned long long u64;
typedef signed long long   s64;

#define TK_ABI_VERSION 4

/* An entry point the runtime looks up (tk_run, tk_code_hash...): exported
 * from game.dll on Windows, visible in game.dylib on macOS (everything else
 * is hidden there, -fvisibility=hidden). */
#ifdef _WIN32
#define TK_EXPORT __declspec(dllexport)
#else
#define TK_EXPORT __attribute__((visibility("default")))
#endif

typedef struct Tk Tk;

/* Native services the generated code calls. Function pointers, filled by
 * the runtime; `pc` is the guest address of the instruction, for reports. */
typedef struct Tk_Api {
    u32  (*read)(Tk *t, u32 addr, u32 size, u32 pc);             /* outside RAM and scratchpad */
    void (*write)(Tk *t, u32 addr, u32 value, u32 size, u32 pc);
    void (*bios)(Tk *t, u32 vector, u32 pc);                      /* 0xA0/0xB0/0xC0; t1 = function */
    void (*syscall)(Tk *t, u32 code, u32 pc);
    void (*brk)(Tk *t, u32 code, u32 pc);
    u32  (*mfc0)(Tk *t, u32 reg, u32 pc);
    void (*mtc0)(Tk *t, u32 reg, u32 value, u32 pc);
    void (*rfe)(Tk *t, u32 pc);
    u32  (*gte_read)(Tk *t, u32 reg, u32 pc);                     /* 0-31 data, 32-63 control */
    void (*gte_write)(Tk *t, u32 reg, u32 value, u32 pc);
    void (*gte_cmd)(Tk *t, u32 cmd, u32 pc);
    void (*bad_call)(Tk *t, u32 target, u32 pc);                  /* indirect call to an unknown address */
    void (*bad_jump)(Tk *t, u32 target, u32 pc);                  /* jump table index out of range */
    void (*unsupported)(Tk *t, u32 what, u32 pc);
    void (*hook)(Tk *t, u32 index);                               /* a native replacement (native/data/hooks.txt order) */
    u32  (*debug)(Tk *t, u32 pc);                                 /* debug builds: a check before the instruction at pc; 1 = resume at t->resume_pc */
    void (*watch)(Tk *t, u32 addr, u32 size, u32 is_write, u32 pc);   /* debug builds, watchpoints set: a memory access */
} Tk_Api;

/* The guest machine state the recompiled code works on. */
struct Tk {
    u32 r[32];            /* r[0] is never written */
    u32 hi, lo;
    u8 *ram;              /* 2 MB, the PS1's main RAM */
    u8 *scratch;          /* 1 KB scratchpad (0x1F800000) */
    const Tk_Api *api;
    s32 overlay;          /* index of the overlay module now in 0x80132000-0x80161FFF, -1 if none */
    u32 dbg;              /* debugger attached (debug builds): 1 instruction checks, 2 memory watches */
    u32 resume_pc;        /* where TK_DBG resumes after the debugger changed pc */
    u32 enter_pc;         /* a save state's resume: the next function called starts at this return site */
    u32 reserved;
};

/* Debug builds (tkn --gdb) check before every instruction and on every
 * memory access while a debugger is attached; a stop can resume at another
 * instruction of the same function (L_dbg_resume, a switch over its labels). */
#ifdef TK_DEBUG
#define TK_DBG(pc) do { if (t->dbg && t->api->debug(t, (pc))) goto L_dbg_resume; } while (0)
#define TK_WATCH(a, size, wr) do { if (t->dbg & 2u) t->api->watch(t, (a), (size), (wr), pc); } while (0)
#else
#define TK_DBG(pc) ((void)0)
#define TK_WATCH(a, size, wr) ((void)0)
#endif

enum {
    TK_UNSUPPORTED_CTI_IN_DELAY_SLOT = 1,
    TK_UNSUPPORTED_INSTRUCTION       = 2,
};

/* ---- memory --------------------------------------------------------------
 * RAM is mirrored four times in the first 8 MB of each segment (KUSEG,
 * KSEG0, KSEG1). Everything else (hardware, BIOS, expansion) goes to the
 * runtime, which logs it: the native port answers hardware use by hooking
 * the function that makes it, not by emulating registers. */

#define TK_PHYS(a) ((a) & 0x1FFFFFFFu)

static inline int tk_is_ram(u32 p) { return p < 0x00800000u; }
static inline int tk_is_scratch(u32 p) { return (p & 0xFFFFFC00u) == 0x1F800000u; }

static inline u32 tk_lw(Tk *t, u32 a, u32 pc) {
    TK_WATCH(a, 4, 0);
    u32 p = TK_PHYS(a);
    if (tk_is_ram(p)) return *(u32 *)(t->ram + (p & 0x1FFFFC));
    if (tk_is_scratch(p)) return *(u32 *)(t->scratch + (p & 0x3FC));
    return t->api->read(t, a, 4, pc);
}
static inline u32 tk_lhu(Tk *t, u32 a, u32 pc) {
    TK_WATCH(a, 2, 0);
    u32 p = TK_PHYS(a);
    if (tk_is_ram(p)) return *(u16 *)(t->ram + (p & 0x1FFFFE));
    if (tk_is_scratch(p)) return *(u16 *)(t->scratch + (p & 0x3FE));
    return t->api->read(t, a, 2, pc) & 0xFFFF;
}
static inline u32 tk_lbu(Tk *t, u32 a, u32 pc) {
    TK_WATCH(a, 1, 0);
    u32 p = TK_PHYS(a);
    if (tk_is_ram(p)) return t->ram[p & 0x1FFFFF];
    if (tk_is_scratch(p)) return t->scratch[p & 0x3FF];
    return t->api->read(t, a, 1, pc) & 0xFF;
}
static inline u32 tk_lh(Tk *t, u32 a, u32 pc) { return (u32)(s32)(s16)tk_lhu(t, a, pc); }
static inline u32 tk_lb(Tk *t, u32 a, u32 pc) { return (u32)(s32)(s8)tk_lbu(t, a, pc); }

static inline void tk_sw(Tk *t, u32 a, u32 v, u32 pc) {
    TK_WATCH(a, 4, 1);
    u32 p = TK_PHYS(a);
    if (tk_is_ram(p)) { *(u32 *)(t->ram + (p & 0x1FFFFC)) = v; return; }
    if (tk_is_scratch(p)) { *(u32 *)(t->scratch + (p & 0x3FC)) = v; return; }
    t->api->write(t, a, v, 4, pc);
}
static inline void tk_sh(Tk *t, u32 a, u32 v, u32 pc) {
    TK_WATCH(a, 2, 1);
    u32 p = TK_PHYS(a);
    if (tk_is_ram(p)) { *(u16 *)(t->ram + (p & 0x1FFFFE)) = (u16)v; return; }
    if (tk_is_scratch(p)) { *(u16 *)(t->scratch + (p & 0x3FE)) = (u16)v; return; }
    t->api->write(t, a, v & 0xFFFF, 2, pc);
}
static inline void tk_sb(Tk *t, u32 a, u32 v, u32 pc) {
    TK_WATCH(a, 1, 1);
    u32 p = TK_PHYS(a);
    if (tk_is_ram(p)) { t->ram[p & 0x1FFFFF] = (u8)v; return; }
    if (tk_is_scratch(p)) { t->scratch[p & 0x3FF] = (u8)v; return; }
    t->api->write(t, a, v & 0xFF, 1, pc);
}

/* Unaligned word access, little-endian R3000 semantics. lwl/lwr merge into
 * the register's current value (the pair bypasses the load delay). */
static inline u32 tk_lwl(Tk *t, u32 a, u32 old, u32 pc) {
    u32 w = tk_lw(t, a & ~3u, pc);
    switch (a & 3) {
    case 0: return (old & 0x00FFFFFFu) | (w << 24);
    case 1: return (old & 0x0000FFFFu) | (w << 16);
    case 2: return (old & 0x000000FFu) | (w << 8);
    default: return w;
    }
}
static inline u32 tk_lwr(Tk *t, u32 a, u32 old, u32 pc) {
    u32 w = tk_lw(t, a & ~3u, pc);
    switch (a & 3) {
    case 0: return w;
    case 1: return (old & 0xFF000000u) | (w >> 8);
    case 2: return (old & 0xFFFF0000u) | (w >> 16);
    default: return (old & 0xFFFFFF00u) | (w >> 24);
    }
}
static inline void tk_swl(Tk *t, u32 a, u32 v, u32 pc) {
    u32 aa = a & ~3u, w = tk_lw(t, aa, pc);
    switch (a & 3) {
    case 0: w = (w & 0xFFFFFF00u) | (v >> 24); break;
    case 1: w = (w & 0xFFFF0000u) | (v >> 16); break;
    case 2: w = (w & 0xFF000000u) | (v >> 8); break;
    default: w = v; break;
    }
    tk_sw(t, aa, w, pc);
}
static inline void tk_swr(Tk *t, u32 a, u32 v, u32 pc) {
    u32 aa = a & ~3u, w = tk_lw(t, aa, pc);
    switch (a & 3) {
    case 0: w = v; break;
    case 1: w = (w & 0x000000FFu) | (v << 8); break;
    case 2: w = (w & 0x0000FFFFu) | (v << 16); break;
    default: w = (w & 0x00FFFFFFu) | (v << 24); break;
    }
    tk_sw(t, aa, w, pc);
}

/* ---- arithmetic ------------------------------------------------------- */

static inline void tk_mult(Tk *t, u32 a, u32 b) {
    s64 p = (s64)(s32)a * (s64)(s32)b;
    t->lo = (u32)p; t->hi = (u32)((u64)p >> 32);
}
static inline void tk_multu(Tk *t, u32 a, u32 b) {
    u64 p = (u64)a * (u64)b;
    t->lo = (u32)p; t->hi = (u32)(p >> 32);
}
/* The R3000's results for a zero divisor and INT_MIN / -1, which would
 * fault on x64. */
static inline void tk_div(Tk *t, u32 a, u32 b) {
    s32 n = (s32)a, d = (s32)b;
    if (d == 0) { t->hi = a; t->lo = n >= 0 ? 0xFFFFFFFFu : 1u; return; }
    if (n == (s32)0x80000000 && d == -1) { t->hi = 0; t->lo = 0x80000000u; return; }
    t->lo = (u32)(n / d); t->hi = (u32)(n % d);
}
static inline void tk_divu(Tk *t, u32 a, u32 b) {
    if (b == 0) { t->hi = a; t->lo = 0xFFFFFFFFu; return; }
    t->lo = a / b; t->hi = a % b;
}

/* ---- calls ------------------------------------------------------------- */

/* Defined in the generated dispatch.c: call the guest function at `target`
 * (an indirect call, or a computed jump treated as a tail call). */
void tk_icall(Tk *t, u32 target, u32 pc);
int tk_dcall(Tk *t, u32 target);   /* debug builds: call target if it's a function's entry */

#endif
