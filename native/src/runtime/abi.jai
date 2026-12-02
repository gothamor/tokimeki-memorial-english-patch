// The Jai side of native/c/tk_runtime.h. The layouts must match; the
// generated game.dll reports sizeof(Tk) and sizeof(Tk_Api), checked at load.

TK_ABI_VERSION :: 4;

Tk :: struct {
    r:        [32] u32;
    hi, lo:   u32;
    ram:      *u8;
    scratch:  *u8;
    api:      *Tk_Api;
    overlay:  s32;
    dbg:      u32;   // debugger attached (debug builds): 1 instruction checks, 2 memory watches
    resume_pc: u32;  // where TK_DBG resumes after the debugger changed pc
    enter_pc:  u32;  // a save state's resume: the next function called starts at this return site (states.jai)
    reserved:  u32;
}
#assert size_of(Tk) == 184;

Tk_Api :: struct {
    read:        #type (t: *Tk, addr: u32, size: u32, pc: u32) -> u32 #c_call;
    write:       #type (t: *Tk, addr: u32, value: u32, size: u32, pc: u32) #c_call;
    bios:        #type (t: *Tk, vector: u32, pc: u32) #c_call;
    syscall:     #type (t: *Tk, code: u32, pc: u32) #c_call;
    brk:         #type (t: *Tk, code: u32, pc: u32) #c_call;
    mfc0:        #type (t: *Tk, reg: u32, pc: u32) -> u32 #c_call;
    mtc0:        #type (t: *Tk, reg: u32, value: u32, pc: u32) #c_call;
    rfe:         #type (t: *Tk, pc: u32) #c_call;
    gte_read:    #type (t: *Tk, reg: u32, pc: u32) -> u32 #c_call;
    gte_write:   #type (t: *Tk, reg: u32, value: u32, pc: u32) #c_call;
    gte_cmd:     #type (t: *Tk, cmd: u32, pc: u32) #c_call;
    bad_call:    #type (t: *Tk, target: u32, pc: u32) #c_call;
    bad_jump:    #type (t: *Tk, target: u32, pc: u32) #c_call;
    unsupported: #type (t: *Tk, what: u32, pc: u32) #c_call;
    hook:        #type (t: *Tk, index: u32) #c_call;
    debug:       #type (t: *Tk, pc: u32) -> u32 #c_call;
    watch:       #type (t: *Tk, addr: u32, size: u32, is_write: u32, pc: u32) #c_call;
}
#assert size_of(Tk_Api) == 17 * 8;

TK_UNSUPPORTED_CTI_IN_DELAY_SLOT :: 1;
TK_UNSUPPORTED_INSTRUCTION       :: 2;
