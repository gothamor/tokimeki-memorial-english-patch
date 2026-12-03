// The CRT display on Linux: crt_d3d11.jai's procedures with Vulkan, the
// passes of crt.hlsl (compiled to SPIR-V, the same source as Direct3D's)
// into RGBA16F targets, the last one into the caller's BGRA8 or RGBA8
// image. The constants, the colour matrix and the picture's size come from
// crt_looks.jai, shared with Direct3D and Metal.
//
// Each pass is its own dynamic rendering in the caller's command buffer;
// the targets' layouts are tracked (Vk_Image.layout) and moved between
// colour output and shader reading around each pass. crt.hlsl's
// out-of-range Loads read 0 as in Direct3D because the device is made
// with robustImageAccess (vk_common.jai). One pipeline a process, on the
// device vk_common made: the game's presenter, or the launcher's preview.

#scope_file

CRT_SPIRV_VS :: #run,host -> string {
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/crt_vs.spv", #filepath));
    assert(ok, "Missing crt_vs.spv (built by native/build.jai or app/build.jai)");
    return data;
};

CRT_PASS_NAMES :: string.["source", "signal", "encode", "decode", "phosphor", "blur_h", "blur_v", "hline", "screen"];
Crt_Pass :: enum s64 { SOURCE; SIGNAL; ENCODE; DECODE; PHOSPHOR; BLUR_H; BLUR_V; HLINE; SCREEN; }

// Every pass's SPIR-V, embedded (crt_<name>_ps.spv).
CRT_SPIRV_PS :: #run,host -> [CRT_PASS_NAMES.count] string {
    #import "Basic"; #import "File";
    result: [CRT_PASS_NAMES.count] string;
    for CRT_PASS_NAMES {
        data, ok := read_entire_file(tprint("%/../../.build/gen/crt_%_ps.spv", #filepath, it));
        assert(ok, tprint("Missing crt_%_ps.spv (built by native/build.jai or app/build.jai)", it));
        result[it_index] = data;
    }
    return result;
};

RING :: 8;            // constant slots (more than the frames in flight of any caller)
SLOT :: 256;          // bytes a slot (minUniformBufferOffsetAlignment is at most 256)
#assert size_of(Crt_Constants) <= SLOT;

Crt :: struct {
    ready:   bool;
    device:  VkDevice;           // made on (the launcher's may be made again after a loss)
    vs:      VkShaderModule;
    ps:      [CRT_PASS_NAMES.count] VkShaderModule;
    pipes:   [CRT_PASS_NAMES.count] VkPipeline;      // RGBA16F targets (SCREEN: made per format)
    screens: [..] struct { format: VkFormat; pipeline: VkPipeline; };
    sampler: VkSampler;                               // linear, black outside
    constants: Vk_Buffer;                             // RING slots
    slot:    s64;
    color:   [9] float;          // the tube's RGB to linear sRGB
    color_key: s64 = -1;
    source, comp, sig, glow_a, glow_b, hline: Vk_Image;
    lin:     [2] Vk_Image;       // linear light, this frame and the last (afterglow)
    cur:     s64;
    key:     u64;
    look:    s64 = -1;
    settings: u64;
    parity:  u32;
    frames:  u32;
}
crt: Crt;

FLOAT_FORMAT :: VK_FORMAT_R16G16B16A16_SFLOAT;

screen_pipeline :: (format: VkFormat) -> VkPipeline {
    c := *crt;
    for c.screens  if it.format == format  return it.pipeline;
    p := vk_pipeline(.{vs = c.vs, ps = c.ps[Crt_Pass.SCREEN], ps_entry = "ps_screen", format = format, topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST});
    if p {
        e := array_add(*c.screens);
        e.format = format;
        e.pipeline = p;
    }
    return p;
}

// Make t a w x h float target unless it already is; changed: new (it's
// cleared in `cmd` and left ready to be read).
crt_target :: (cmd: VkCommandBuffer, t: *Vk_Image, w: s64, h: s64) -> ok: bool, changed: bool {
    if t.image && t.w == w && t.h == h  return true, false;
    if t.image {   // a new size (the window's): a frame in flight may still read the old one
        lock(*vk.queue_lock);
        vkDeviceWaitIdle(vk.device);
        unlock(*vk.queue_lock);
        vk_image_destroy(t);
    }
    ok: bool;
    t.*, ok = vk_image_create(w, h, FLOAT_FORMAT, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT);
    if !ok { t.* = .{}; return false, true; }
    clear_target(cmd, t);
    return true, true;
}

clear_target :: (cmd: VkCommandBuffer, t: *Vk_Image) {
    vk_transition(cmd, t, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    vk_begin_drawing(cmd, t.view, t.w, t.h, clear = true, color = .[0, 0, 0, 0]);
    vkCmdEndRendering(cmd);
    vk_transition(cmd, t, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
}

bind :: (cmd: VkCommandBuffer, pipeline: VkPipeline, constants: u64, a: VkImageView, b: VkImageView) {
    c := *crt;
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    vk_push_bindings(cmd, .{cbuffer0 = c.constants.buffer, cbuffer0_offset = constants, cbuffer0_size = size_of(Crt_Constants),
                            texture0 = a, texture1 = ifx b then b else a, sampler0 = c.sampler});
    vkCmdDraw(cmd, 3, 1, 0, 0);
}

crt_pass :: (cmd: VkCommandBuffer, pass: Crt_Pass, t: *Vk_Image, constants: u64, a: VkImageView, b: VkImageView = 0) {
    vk_transition(cmd, t, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
    vk_begin_drawing(cmd, t.view, t.w, t.h, clear = false);
    vk_viewport(cmd, 0, 0, cast(float) t.w, cast(float) t.h);
    bind(cmd, crt.pipes[pass], constants, a, b);
    vkCmdEndRendering(cmd);
    vk_transition(cmd, t, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
}

#scope_export

crt_init :: () -> bool {
    c := *crt;
    if c.ready && c.device == vk.device  return true;
    if c.ready  crt_release();
    if !vk.device  return false;
    c.vs = vk_shader(CRT_SPIRV_VS);
    if !c.vs  return false;
    for CRT_SPIRV_PS {
        c.ps[it_index] = vk_shader(it);
        if !c.ps[it_index]  return false;
    }
    for CRT_PASS_NAMES {
        if it_index == cast(s64) Crt_Pass.SCREEN  continue;
        c.pipes[it_index] = vk_pipeline(.{vs = c.vs, ps = c.ps[it_index], ps_entry = tprint("ps_%", it), format = FLOAT_FORMAT,
                                          topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST});
        if !c.pipes[it_index] { print("The CRT's % pass couldn't be made\n", it); return false; }
    }
    c.sampler = vk_sampler(.LINEAR_BLACK_BORDER);
    ok: bool;
    c.constants, ok = vk_buffer_create(RING * SLOT, VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT);
    if !c.sampler || !ok  return false;
    c.device = vk.device;
    c.ready = true;
    return true;
}

crt_ready :: () -> bool { return crt.ready; }
crt_device :: () -> VkDevice { return crt.device; }

// Draw the picture through the CRT into `dest` (dest_w x dest_h, in
// COLOR_ATTACHMENT_OPTIMAL, `dest_format`), which is cleared to black
// first; 4:3 and letterboxed. The source: a w x h console picture at the
// top left of `source` (in SHADER_READ_ONLY_OPTIMAL); key names the source
// frame (the signal passes run once per frame). Recorded into `cmd`, so
// the caller submits it. The look and settings as in crt_d3d11.jai.
crt_present :: (source: *Vk_Image, w: s64, h: s64, mode_w: s64, key: u64,
                look_in: *Crt_Look, look_id: s64, serial: u64, curvature: bool, kelvin: s32,
                cmd: VkCommandBuffer, dest: VkImageView, dest_format: VkFormat, dest_w: s64, dest_h: s64) {
    c := *crt;
    if !c.ready  return;
    look := look_in.*;
    composite := look.signal == .COMPOSITE || look.signal == .RF;
    sig_w := ifx composite then w * 4 else w;
    vw, vh := crt_picture_size(*look, dest_w, dest_h, h);
    vwi := cast(s64) vw; vhi := cast(s64) vh;
    if vwi <= 0 || vhi <= 0  return;

    all_ok := true;
    changed := false;
    fit :: (cmd: VkCommandBuffer, t: *Vk_Image, tw: s64, th: s64, all_ok: *bool, changed: *bool) {
        good, new := crt_target(cmd, t, tw, th);
        if !good  all_ok.* = false;
        if new  changed.* = true;
    }
    fit(cmd, *c.source, w, h, *all_ok, *changed);
    if composite  fit(cmd, *c.comp, sig_w, h, *all_ok, *changed);
    fit(cmd, *c.sig, sig_w, h, *all_ok, *changed);
    fit(cmd, *c.lin[0], sig_w, h, *all_ok, *changed);
    fit(cmd, *c.lin[1], sig_w, h, *all_ok, *changed);
    fit(cmd, *c.glow_a, w, h, *all_ok, *changed);
    fit(cmd, *c.glow_b, w, h, *all_ok, *changed);
    good := crt_target(cmd, *c.hline, vwi, h);
    screen := screen_pipeline(dest_format);
    if !all_ok || !good || !screen  return;

    run_signal := key != c.key || look_id != c.look || changed || serial != c.settings;
    if key != c.key  c.parity ^= 1;
    color_key := ((cast(s64) kelvin) << 8) | look_id;
    if color_key != c.color_key || c.settings != serial { c.color = crt_color_matrix(kelvin, look.phosphor); c.color_key = color_key; }
    k := crt_constants(*look, w, h, sig_w, mode_w, vw, vh, c.parity, c.frames, key, curvature, c.color);
    c.frames += 1;
    c.slot = (c.slot + 1) % RING;
    offset := cast(u64) (c.slot * SLOT);
    memcpy(c.constants.mapped + offset, *k, size_of(Crt_Constants));

    if run_signal {
        if look_id != c.look  for * c.lin  clear_target(cmd, it);   // another TV: no afterglow from the last one
        crt_pass(cmd, .SOURCE, *c.source, offset, source.view);
        if composite {
            crt_pass(cmd, .ENCODE, *c.comp, offset, c.source.view);
            crt_pass(cmd, .DECODE, *c.sig, offset, c.comp.view);
        } else {
            crt_pass(cmd, .SIGNAL, *c.sig, offset, c.source.view);
        }
        prev := c.cur;
        c.cur = 1 - c.cur;
        crt_pass(cmd, .PHOSPHOR, *c.lin[c.cur], offset, c.sig.view, c.lin[prev].view);
        crt_pass(cmd, .BLUR_H, *c.glow_a, offset, c.lin[c.cur].view);
        crt_pass(cmd, .BLUR_V, *c.glow_b, offset, c.glow_a.view);
        c.key = key;
        c.look = look_id;
        c.settings = serial;
    }
    crt_pass(cmd, .HLINE, *c.hline, offset, c.lin[c.cur].view);
    vk_begin_drawing(cmd, dest, dest_w, dest_h, clear = true);   // opaque black: the launcher draws the picture over its window
    vk_viewport(cmd, cast(float) ((dest_w - vwi) / 2), cast(float) ((dest_h - vhi) / 2), cast(float) vwi, cast(float) vhi);
    bind(cmd, screen, offset, c.hline.view, c.glow_b.view);
    vkCmdEndRendering(cmd);
}

// Lets go of everything made on the device (the device must be idle).
crt_release :: () {
    c := *crt;
    if !c.ready  return;
    if !vk.device || c.device != vk.device { c.* = .{}; return; }   // its device is gone, and everything with it
    targets := (*Vk_Image).[*c.source, *c.comp, *c.sig, *c.glow_a, *c.glow_b, *c.hline, *c.lin[0], *c.lin[1]];
    for targets  vk_image_destroy(it);
    for c.pipes  if it  vkDestroyPipeline(vk.device, it, null);
    for c.screens  vkDestroyPipeline(vk.device, it.pipeline, null);
    for c.ps  if it  vkDestroyShaderModule(vk.device, it, null);
    if c.vs  vkDestroyShaderModule(vk.device, c.vs, null);
    if c.sampler  vkDestroySampler(vk.device, c.sampler, null);
    vk_buffer_destroy(*c.constants);
    array_free(c.screens);
    c.* = .{};
}
