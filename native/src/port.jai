// The native port's sources, loaded by tkn (common.jai), its tests and the
// launcher (app/src/gui.jai). Whoever loads this also imports the modules
// common.jai imports and loads the shared app files (files_windows.jai,
// patch/patch.jai, render/png.jai).

#load "vdisc.jai";
#load "recomp/mips.jai";
#load "recomp/analysis.jai";
#load "recomp/emit_c.jai";
#load "recomp/recompile.jai";
#load "toolchain/sha256.jai";
#load "toolchain/inflate.jai";
#load "toolchain/http_windows.jai";
#load "toolchain/toolchain.jai";
#load "runtime/abi.jai";
#load "runtime/runtime.jai";
#load "runtime/debug.jai";
#load "runtime/states.jai";
#load "hle/bios_names.jai";
#load "hle/bios.jai";
#load "hle/hooks.jai";
#load "hle/libetc.jai";
#load "hle/libcd.jai";
#load "hle/card_image.jai";
#load "hle/memcard.jai";
#load "hle/libgpu.jai";
#load "hle/mdec.jai";
#load "hle/sound.jai";
#load "hle/gte.jai";
#load "render/soft.jai";
#load "render/display.jai";
#load "render/pacing.jai";
#load "input/input.jai";
#load "audio/gauss.jai";
#load "audio/wasapi.jai";
#load "audio/spu.jai";
#load "audio/cd.jai";
#load "render/crt_looks.jai";
#load "settings.jai";
#load "render/crt_d3d11.jai";
#load "render/beam_d3d11.jai";
#load "render/present_d3d11.jai";
#load "render/overlay.jai";
#load "platform/game_window.jai";
#load "toolchain/process_windows.jai";
#load "launch.jai";

// An environment variable, in temporary storage ("" if unset).
env :: (name: string) -> string {
    value := _wgetenv(cast(*s16) utf8_to_wide(name,, temp));
    if !value  return "";
    return wide_to_utf8(cast(*u16) value,, temp);
}

