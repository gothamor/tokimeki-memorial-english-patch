// Native replacements for game functions: the registry the generated
// code's `api->hook(t, index)` reaches (native/data/hooks.txt).

Native_Hook :: struct {
    name: string;
    proc: (t: *Tk);
}

// Every native replacement, by the name hooks.txt uses.
NATIVE_HOOKS :: Native_Hook.[
    .{"ResetCallback",     hle_reset_callback},
    .{"InterruptCallback", hle_interrupt_callback},
    .{"DMACallback",       hle_dma_callback},
    .{"VSyncCallback",     hle_vsync_callback},
    .{"StopCallback",      hle_stop_callback},
    .{"CheckCallback",     hle_check_callback},
    .{"SetIntrMask",       hle_set_intr_mask},
    .{"VSync",             hle_vsync},
    .{"GetVideoMode",      hle_get_video_mode},

    .{"CdInit",            hle_cd_init},
    .{"CdSync",            hle_cd_sync},
    .{"CdReadyCallback",   hle_cd_ready_callback},
    .{"CdControl",         hle_cd_control},
    .{"CdControlF",        hle_cd_control_f},
    .{"CdControlB",        hle_cd_control_b},
    .{"CdFlush",           hle_cd_flush},
    .{"CdReadSync",        hle_cd_read_sync},
    .{"CdRead",            hle_cd_read},
    .{"StUnSetRing",       hle_st_unset_ring},
    .{"CdRead2",           hle_cd_read2},
    .{"CdSearchFile",      hle_cd_search_file},

    .{"SetRCnt",           hle_set_rcnt},
    .{"GetRCnt",           hle_get_rcnt},
    .{"StartRCnt",         hle_start_rcnt},
    .{"StopRCnt",          hle_stop_rcnt},
    .{"ResetRCnt",         hle_reset_rcnt},

    .{"ResetGraph",        hle_reset_graph},
    .{"SetDispMask",       hle_set_disp_mask},
    .{"DrawSync",          hle_draw_sync},
    .{"ClearImage",        hle_clear_image},
    .{"LoadImage",         hle_load_image},
    .{"StoreImage",        hle_store_image},
    .{"MoveImage",         hle_move_image},
    .{"ClearOTagR",        hle_clear_otag_r},
    .{"DrawOTag",          hle_draw_otag},
    .{"PutDrawEnv",        hle_put_draw_env},
    .{"PutDispEnv",        hle_put_disp_env},

    .{"MdecReset",         hle_mdec_reset},
    .{"MdecIn",            hle_mdec_in},
    .{"MdecOut",           hle_mdec_out},
    .{"MdecInSync",        hle_mdec_sync},
    .{"MdecOutSync",       hle_mdec_sync},

    .{"PatchGte",          hle_silent},
    .{"PlayMovie",         hle_play_movie},
    .{"SpuIsTransferCompleted", hle_spu_is_transfer_completed},

    .{"SsInitInternal",    hle_ss_init},
    .{"SsVmInit",          hle_ss_vm_init},
    .{"SsVmFlush",         hle_ss_vm_flush},
    .{"SsVmNoiseOn",       hle_vm_noise_on},
    .{"SsVmNoiseOff",      hle_vm_noise_off},
    .{"SsUtAllKeyOff",     hle_ss_ut_all_key_off},
    .{"SpuControl",        hle_spu_control},
    .{"SpuSetCommonAttr",  hle_spu_set_common_attr},
    .{"SpuGetCommonAttr",  hle_spu_get_common_attr},
    .{"SpuSetReverb",      hle_spu_set_reverb},
    .{"SpuSetReverbModeParam", hle_spu_set_reverb_mode_param},
    .{"SpuSetReverbAttr",  hle_spu_set_reverb_attr},
    .{"SpuInitHardware",   hle_spu_init},
    .{"SpuSetVoiceAttrInternal", hle_spu_set_voice_attr},
    .{"SpuWriteByIO",      hle_spu_write_by_io},
    .{"SpuTransfer",       hle_spu_t},
    .{"SpuFsetRXX",        hle_spu_fset_rxx},
    .{"SpuFsetRXXa",       hle_spu_fset_rxxa},
];

// Bind the DLL's hook names to native procedures (null: not written yet).
bind_hooks :: (game: *Game_Dll) {
    array_resize(*runtime.hook_procs, game.hook_names.count);
    for name, k: game.hook_names {
        runtime.hook_procs[k] = null;
        for NATIVE_HOOKS  if it.name == name  runtime.hook_procs[k] = it.proc;
        // P2 scaffolding (hooks.txt): sound library functions that would touch
        // the SPU do nothing until the native sequencer (P5) replaces them.
        if begins_with(name, "Silent_")  runtime.hook_procs[k] = hle_silent;
    }
}

svc_hook :: (t: *Tk, index: u32) #c_call {
    push_context runtime.ctx {
        k := cast(s64) index;
        if k < runtime.hook_procs.count && runtime.hook_procs[k] {
            runtime.hook_procs[k](t);
            return;
        }
        name := ifx k < runtime.game.hook_names.count then runtime.game.hook_names[k] else "?";
        report_and_stop(tprint("hook % has no native implementation yet (called from %)", name, hex32(t.r[31] - 8)), 0);
    }
}

// Call a guest function from native code, as an interrupt handler would:
// every register is saved and restored around it. Returns its v0.
call_guest :: (addr: u32, a0: u32 = 0, a1: u32 = 0, a2: u32 = 0, a3: u32 = 0) -> u32 {
    if !addr  return 0;
    t := *runtime.tk;
    saved := t.r;
    hi, lo := t.hi, t.lo;
    t.r[4] = a0; t.r[5] = a1; t.r[6] = a2; t.r[7] = a3;
    t.r[29] -= 64;   // below the interrupted code's frame, like an interrupt stack
    t.r[31] = 0;
    runtime.game.call(t, addr);
    v0 := t.r[2];
    t.r = saved;
    t.hi, t.lo = hi, lo;
    return v0;
}

hle_silent :: (t: *Tk) { hle_ret(t, 0); }
hle_true :: (t: *Tk) { hle_ret(t, 1); }

// P2: movies end at once (as if skipped), leaving the display on as the
// player does. P5 replaces this with the native STR player.
hle_play_movie :: (t: *Tk) {
    gpu().display_on = true;
    hle_ret(t, 0);
}

hle_arg :: (t: *Tk, n: s64) -> u32 #expand { return guest_arg(t, n); }
hle_ret :: (t: *Tk, v: u32) #expand { t.r[2] = v; }
