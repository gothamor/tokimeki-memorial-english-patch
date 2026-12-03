// The native port's sources, loaded by tkn (common.jai), its tests and the
// launcher (app/src/gui.jai). Whoever loads this also imports the modules
// common.jai imports and loads the shared app files (files_windows.jai or
// files_posix.jai, patch/patch.jai, render/png.jai).
//
// The game's window, presenter, CRT display and overlay are per system:
// *_d3d11.jai and game_window.jai on Windows, *_metal.jai and
// game_window_macos.jai on macOS (docs/native-port.md "Playing on macOS"),
// *_vulkan.jai and game_window_linux.jai on Linux (docs/native-port.md
// "Playing on Linux").

#load "vdisc.jai";
#load "recomp/mips.jai";
#load "recomp/analysis.jai";
#load "recomp/emit_c.jai";
#load "recomp/recompile.jai";
#load "toolchain/sha256.jai";
#load "toolchain/inflate.jai";
#if OS == .WINDOWS  #load "toolchain/http_windows.jai";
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
#load "audio/audio_out.jai";
#if OS == .WINDOWS     #load "audio/wasapi.jai";
else #if OS == .MACOS  #load "audio/coreaudio.jai";
else #if OS == .LINUX  #load "audio/alsa.jai";
#load "audio/spu.jai";
#load "audio/cd.jai";
#load "render/crt_looks.jai";
#load "render/overlay.jai";
#load "settings.jai";
#if OS == .WINDOWS {
    #load "render/crt_d3d11.jai";
    #load "render/beam_d3d11.jai";
    #load "render/present_d3d11.jai";
    #load "render/overlay_d3d11.jai";
    #load "platform/game_window.jai";
    #load "toolchain/process_windows.jai";
} else #if OS == .LINUX {
    #load "platform/win32_posix.jai";
    #load "runtime/crash_posix.jai";
    #load "platform/linux/dynlib.jai";
    #load "platform/linux/xlib.jai";
    #load "platform/linux/wayland.jai";
    #load "platform/linux/wayland_protocols.jai";
    #load "platform/linux_keys.jai";
    #load "../../app/src/platform/vulkan/vk_bindings.jai";
    #load "../../app/src/platform/vulkan/vk_common.jai";
    #load "platform/game_window_linux.jai";
    #load "platform/linux/game_x11.jai";
    #load "platform/linux/game_wayland.jai";
    #load "render/crt_vulkan.jai";
    #load "render/beam_vulkan.jai";
    #load "render/present_vulkan.jai";
    #load "render/overlay_vulkan.jai";
    #load "platform/display_output_linux.jai";
    #load "toolchain/process_posix.jai";
} else {
    #load "platform/win32_posix.jai";
    #load "runtime/crash_posix.jai";
    #load "platform/mac_keys.jai";
    #load "platform/game_window_macos.jai";
    #load "platform/display_link_macos.jai";
    #load "render/crt_metal.jai";
    #load "render/beam_metal.jai";
    #load "render/present_metal.jai";
    #load "render/overlay_metal.jai";
    #load "toolchain/process_posix.jai";
}
#load "launch.jai";

// An environment variable, in temporary storage ("" if unset).
env :: (name: string) -> string {
    #if OS == .WINDOWS {
        value := _wgetenv(cast(*s16) utf8_to_wide(name,, temp));
        if !value  return "";
        return wide_to_utf8(cast(*u16) value,, temp);
    } else {
        value := getenv(to_c_string(name,, temp));
        if !value  return "";
        return copy_temporary_string(to_string(value));
    }
}

