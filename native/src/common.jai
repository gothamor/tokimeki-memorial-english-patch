// Everything the native port's programs share: imports and sources.
// Loaded by tkn.jai and the tests.

#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Thread";
#import "Atomics";
#import "Hash_Table";
#import "Sort";
#import "Process";
#import "System";
#import "Windows";
#import "Windows_Utf8";
#import "d3d11"()(INCLUDE_DEBUG_BINDINGS = false);
#import "dxgi";

#load "../../app/src/platform/files_windows.jai";
#load "../../app/src/patch/patch.jai";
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
#load "hle/bios_names.jai";
#load "hle/bios.jai";
#load "hle/hooks.jai";
#load "hle/libetc.jai";
#load "hle/libcd.jai";
#load "hle/memcard.jai";
#load "hle/libgpu.jai";
#load "hle/mdec.jai";
#load "hle/sound.jai";
#load "hle/gte.jai";
#load "render/soft.jai";
#load "render/display.jai";
#load "input/input.jai";
#load "audio/gauss.jai";
#load "audio/wasapi.jai";
#load "audio/spu.jai";
#load "audio/cd.jai";
#load "render/present_d3d11.jai";
#load "platform/game_window.jai";
#load "../../app/src/render/png.jai";

// An environment variable, in temporary storage ("" if unset).
env :: (name: string) -> string {
    value := _wgetenv(cast(*s16) utf8_to_wide(name,, temp));
    if !value  return "";
    return wide_to_utf8(cast(*u16) value,, temp);
}

