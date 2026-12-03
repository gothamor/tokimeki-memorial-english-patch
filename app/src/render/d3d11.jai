// Direct3D 11 render backend (Windows).
//
// The rest of the app only uses the procedures in "Backend interface" below;
// a Vulkan (Linux) or Metal (macOS) backend implements the same ones.
// Everything is instanced draws of `Instance` quads with the shaders in
// shaders.hlsl, compiled at build time: one draw, split only where the
// picture (renderer_create_image) bound for images changes.

#scope_file
kernel32r :: #library,system "kernel32";
WaitForSingleObjectEx :: (handle: HANDLE, ms: u32, alertable: BOOL) -> u32 #foreign kernel32r;

VS_BYTECODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/ui_vs.cso", #filepath));
    assert(ok, "Missing ui_vs.cso (built by app/build.jai)");
    return data;
};
PS_BYTECODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/ui_ps.cso", #filepath));
    assert(ok, "Missing ui_ps.cso (built by app/build.jai)");
    return data;
};


Frame_Constants :: struct {
    screen_w, screen_h: float32;
    time: float32;
    pad: float32;
}

device:          *ID3D11Device;
ctx:             *ID3D11DeviceContext;
swap_chain:      *IDXGISwapChain1;
swap_chain2:     *IDXGISwapChain2;
frame_waitable:  HANDLE;
swap_flags:      u32;
rtv:             *ID3D11RenderTargetView;
vertex_shader:   *ID3D11VertexShader;
pixel_shader:    *ID3D11PixelShader;
input_layout:    *ID3D11InputLayout;
instance_buffer: *ID3D11Buffer;
instance_capacity: s64;
constants:       *ID3D11Buffer;
blend_state:     *ID3D11BlendState;
raster_state:    *ID3D11RasterizerState;
sampler:         *ID3D11SamplerState;
point_sampler:   *ID3D11SamplerState;   // pictures drawn without smoothing
atlas_view:      *ID3D11ShaderResourceView;
back_w, back_h:  u32;
occluded:        bool;
frame_slot_taken: bool;
device_lost:     bool;
atlas_source:    struct { width, height: s64; pixels: *u8; };   // kept to rebuild after a device loss

// Pictures (the Image Viewer): RGBA textures, each kept on the CPU too
// (premultiplied), so a lost device or a device made later (the startup
// worker) gets them back without their owners knowing. Id = index + 1.
Image_Slot :: struct {
    used:    bool;
    w, h:    s64;
    pixels:  [] u8;                          // heap, premultiplied RGBA
    texture: *ID3D11Texture2D;
    view:    *ID3D11ShaderResourceView;      // null until made (draw_instances)
    target:  bool;                           // drawn on by the GPU (renderer_create_target): no pixels kept
    rtv:     *ID3D11RenderTargetView;
}
images: [..] Image_Slot;
DXGI_STATUS_OCCLUDED_ :: cast(HRESULT) 0x087A0001;

check :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    log_error("% failed: 0x%", what, formatInt(cast(u32) hr, base = 16));
    return false;
}

#scope_export

// --- Backend interface ---

// Creating the device loads the graphics driver, which can take 100-200 ms.
// It doesn't need the window, so the app does it on a worker thread while
// the window is already on screen (renderer_start_device_creation).
renderer_create_device :: () -> bool {
    flags := D3D11_CREATE_DEVICE_FLAG.BGRA_SUPPORT;
    levels := D3D_FEATURE_LEVEL.[._11_0, ._10_1, ._10_0];
    hr: HRESULT;
    for driver: D3D_DRIVER_TYPE.[.HARDWARE, .WARP] {
        hr = D3D11CreateDevice(null, driver, null, flags, levels.data, levels.count, D3D11_SDK_VERSION, *device, null, *ctx);
        if SUCCEEDED(hr)  break;
    }
    return check(hr, "D3D11CreateDevice");
}

#scope_file
device_thread: Thread;
device_ok: bool;
#scope_export

renderer_start_device_creation :: () {
    proc :: (t: *Thread) -> s64 { device_ok = renderer_create_device(); return 0; }
    thread_init(*device_thread, proc);
    thread_start(*device_thread);
}

renderer_device_ready :: () -> done: bool, ok: bool {
    if !thread_is_done(*device_thread, 0)  return false, false;
    return true, device_ok;
}

renderer_init :: (hwnd: HWND) -> bool {
    if !device && !renderer_create_device()  return false;
    hr: HRESULT;

    // The DXGI factory that made the device.
    factory: *IDXGIFactory2;
    {
        dxgi_device: *IDXGIDevice;
        adapter: *IDXGIAdapter;
        if !check(IUnknown_QueryInterface(device, *uid(IDXGIDevice_UUID), xx *dxgi_device), "QueryInterface(IDXGIDevice)")  return false;
        defer IUnknown_Release(dxgi_device);
        if !check(IDXGIDevice_GetAdapter(dxgi_device, *adapter), "GetAdapter")  return false;
        defer IUnknown_Release(adapter);
        if !check(IDXGIObject_GetParent(adapter, *uid(IDXGIFactory2_UUID), xx *factory), "GetParent(IDXGIFactory2)")  return false;
    }
    defer IUnknown_Release(factory);

    desc: DXGI_SWAP_CHAIN_DESC1;
    desc.Format = .B8G8R8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = .RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.Scaling = .NONE;           // never stretch an old frame while resizing
    desc.AlphaMode = .IGNORE;
    // Flip model with a frame-latency waitable object: lowest input latency.
    swap_flags = cast(u32) DXGI_SWAP_CHAIN_FLAG.FRAME_LATENCY_WAITABLE_OBJECT;
    desc.Flags = swap_flags;
    desc.SwapEffect = .FLIP_DISCARD;
    hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, device, hwnd, *desc, null, null, *swap_chain);
    if FAILED(hr) {
        desc.SwapEffect = .FLIP_SEQUENTIAL;   // Windows 8.1
        hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, device, hwnd, *desc, null, null, *swap_chain);
    }
    if !check(hr, "CreateSwapChainForHwnd")  return false;
    IDXGIFactory_MakeWindowAssociation(factory, hwnd, cast(u32) DXGI_MWA.NO_ALT_ENTER);

    if SUCCEEDED(IUnknown_QueryInterface(swap_chain, *uid(IDXGISwapChain2_UUID), xx *swap_chain2)) {
        IDXGISwapChain2_SetMaximumFrameLatency(swap_chain2, 1);
        frame_waitable = IDXGISwapChain2_GetFrameLatencyWaitableObject(swap_chain2);
    }

    if !create_target()  return false;
    return init_pipeline();
}

// The launcher's UI drawn over another program's frames on its device: the
// game's Esc window (game_menu.jai) on the presenter's device. No swap
// chain: renderer_draw_over draws into the target it's given.
renderer_init_shared :: (shared_device: *ID3D11Device, shared_ctx: *ID3D11DeviceContext) -> bool {
    device = shared_device;
    ctx = shared_ctx;
    IUnknown_AddRef(device);
    IUnknown_AddRef(ctx);
    return init_pipeline();
}

// Draws the instances over what's in `target` (no clear), leaving the
// context's state cleared for its owner to set again.
renderer_draw_over :: (target: *ID3D11RenderTargetView, width: s64, height: s64, instances: [] Instance, time: float) {
    if !device || !target || width <= 0 || height <= 0  return;
    draw_instances(target, xx width, xx height, instances, .{}, time, clear_target = false);
    ID3D11DeviceContext_ClearState(ctx);
}

#scope_file
init_pipeline :: () -> bool {
    // Shaders and the instance layout.
    if !check(ID3D11Device_CreateVertexShader(device, VS_BYTECODE.data, xx VS_BYTECODE.count, null, *vertex_shader), "CreateVertexShader")  return false;
    if !check(ID3D11Device_CreatePixelShader(device, PS_BYTECODE.data, xx PS_BYTECODE.count, null, *pixel_shader), "CreatePixelShader")  return false;
    semantics :: string.["QUAD", "SHAPE", "PARAMS", "COLORA", "COLORB", "COLORC", "UV", "EXTRA", "CLIP"];
    layout: [semantics.count] D3D11_INPUT_ELEMENT_DESC;
    for semantics {
        layout[it_index] = .{
            SemanticName = it.data, SemanticIndex = 0, Format = .R32G32B32A32_FLOAT, InputSlot = 0,
            AlignedByteOffset = cast(u32) (it_index * 16), InputSlotClass = .INSTANCE_DATA, InstanceDataStepRate = 1,
        };
    }
    if !check(ID3D11Device_CreateInputLayout(device, layout.data, layout.count, VS_BYTECODE.data, xx VS_BYTECODE.count, *input_layout), "CreateInputLayout")  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Frame_Constants);
    cb.Usage = .DYNAMIC;
    cb.BindFlags = .CONSTANT_BUFFER;
    cb.CPUAccessFlags = .WRITE;
    if !check(ID3D11Device_CreateBuffer(device, *cb, null, *constants), "CreateBuffer(constants)")  return false;

    // Premultiplied alpha.
    bd: D3D11_BLEND_DESC;
    bd.RenderTarget[0] = .{
        BlendEnable = .TRUE, SrcBlend = .ONE, DestBlend = .INV_SRC_ALPHA, BlendOp = .ADD,
        SrcBlendAlpha = .ONE, DestBlendAlpha = .INV_SRC_ALPHA, BlendOpAlpha = .ADD,
        RenderTargetWriteMask = cast(u8) D3D11_COLOR_WRITE_ENABLE.ALL,
    };
    if !check(ID3D11Device_CreateBlendState(device, *bd, *blend_state), "CreateBlendState")  return false;

    rd: D3D11_RASTERIZER_DESC;
    rd.FillMode = .SOLID;
    rd.CullMode = .NONE;
    rd.ScissorEnable = .TRUE;
    if !check(ID3D11Device_CreateRasterizerState(device, *rd, *raster_state), "CreateRasterizerState")  return false;

    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_LINEAR;
    sd.AddressU = .CLAMP; sd.AddressV = .CLAMP; sd.AddressW = .CLAMP;
    sd.MaxLOD = 1000;
    if !check(ID3D11Device_CreateSamplerState(device, *sd, *sampler), "CreateSamplerState")  return false;
    sd.Filter = .MIN_MAG_MIP_POINT;
    if !check(ID3D11Device_CreateSamplerState(device, *sd, *point_sampler), "CreateSamplerState(point)")  return false;
    return true;
}
#scope_export

// A picture for draw_image: `rgba` is w*h straight-alpha RGBA, copied.
// Returns its id (> 0), or 0 for an empty picture.
renderer_create_image :: (w: s64, h: s64, rgba: *u8) -> s32 {
    if w <= 0 || h <= 0  return 0;
    slot: *Image_Slot;
    id: s32;
    for * images  if !it.used { slot = it; id = cast(s32) it_index + 1; break; }
    if !slot { slot = array_add(*images); id = cast(s32) images.count; }
    slot.* = .{used = true, w = w, h = h};
    slot.pixels = NewArray(w * h * 4, u8);
    premultiply_into(slot.pixels.data, rgba, w * h);
    return id;
}

// Replaces a w*h region at (x, y) of a picture (rows `pitch` bytes apart).
renderer_update_image :: (id: s32, x: s64, y: s64, w: s64, h: s64, rgba: *u8, pitch: s64) {
    slot := image_slot(id);
    if !slot || x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > slot.w || y + h > slot.h  return;
    for row: 0..h - 1  premultiply_into(slot.pixels.data + ((y + row) * slot.w + x) * 4, rgba + row * pitch, w);
    if slot.texture {
        box := D3D11_BOX.{left = xx x, top = xx y, front = 0, right = xx (x + w), bottom = xx (y + h), back = 1};
        ID3D11DeviceContext_UpdateSubresource(ctx, xx slot.texture, 0, *box, slot.pixels.data + (y * slot.w + x) * 4, xx (slot.w * 4), 0);
    }
}

renderer_free_image :: (id: s32) {
    slot := image_slot(id);
    if !slot  return;
    safe_release_and_reset(*slot.rtv);
    safe_release_and_reset(*slot.view);
    safe_release_and_reset(*slot.texture);
    array_free(slot.pixels);
    slot.* = .{};
}

// A picture the GPU draws on (the CRT preview): w*h, opaque, drawn with
// draw_image like any other. Its contents are lost with a lost device;
// its owner draws it again every frame.
renderer_create_target :: (w: s64, h: s64) -> s32 {
    if w <= 0 || h <= 0  return 0;
    slot: *Image_Slot;
    id: s32;
    for * images  if !it.used { slot = it; id = cast(s32) it_index + 1; break; }
    if !slot { slot = array_add(*images); id = cast(s32) images.count; }
    slot.* = .{used = true, w = w, h = h, target = true};
    return id;
}

// What to draw a target picture with (made on first use); null before the
// device is ready.
renderer_target_view :: (id: s32) -> *ID3D11RenderTargetView {
    slot := image_slot(id);
    if !slot || !slot.target  return null;
    image_view(id);
    return slot.rtv;
}

// A picture's texture, to be read by other GPU work (the CRT preview's source).
renderer_image_view :: (id: s32) -> *ID3D11ShaderResourceView { return image_view(id); }

// The device and its context, for other GPU work on the launcher's frames
// (the CRT preview); null until the device is made. It must leave nothing
// the UI pass relies on: draw_instances sets all of its state again.
renderer_device :: () -> *ID3D11Device, *ID3D11DeviceContext { return device, ctx; }

renderer_image_size :: (id: s32) -> s64, s64 {
    slot := image_slot(id);
    if !slot  return 0, 0;
    return slot.w, slot.h;
}

renderer_upload_atlas :: (width: s64, height: s64, pixels: *u8) -> bool {
    atlas_source = .{width, height, pixels};   // the embedded atlas: valid for the whole run
    td: D3D11_TEXTURE2D_DESC;
    td.Width = xx width;
    td.Height = xx height;
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = .R8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = .IMMUTABLE;
    td.BindFlags = .SHADER_RESOURCE;
    init: D3D11_SUBRESOURCE_DATA;
    init.pSysMem = pixels;
    init.SysMemPitch = xx width;
    texture: *ID3D11Texture2D;
    if !check(ID3D11Device_CreateTexture2D(device, *td, *init, *texture), "CreateTexture2D(atlas)")  return false;
    defer IUnknown_Release(texture);
    return check(ID3D11Device_CreateShaderResourceView(device, texture, null, *atlas_view), "CreateShaderResourceView");
}

renderer_resize :: (width: s64, height: s64) {
    if !swap_chain || device_lost || width <= 0 || height <= 0  return;
    if width == back_w && height == back_h  return;
    safe_release_and_reset(*rtv);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 0, null, null);
    hr := IDXGISwapChain_ResizeBuffers(swap_chain, 0, xx width, xx height, .UNKNOWN, swap_flags);
    if hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET { device_lost = true; return; }
    check(hr, "ResizeBuffers");
    create_target();
}

// --- Device loss (driver update, crash, GPU reset) ---
// Present or ResizeBuffers report it; the main loop then calls
// renderer_recover, which rebuilds everything. Without this the window
// would keep its last frame forever.

renderer_device_lost :: () -> bool { return device_lost; }

// For testing the recovery path (--test-device-lost).
renderer_simulate_device_lost :: () { device_lost = true; }

renderer_recover :: (hwnd: HWND) -> bool {
    release_everything();
    if !renderer_create_device()  return false;
    if !renderer_init(hwnd)  { release_everything(); return false; }
    if atlas_source.pixels && !renderer_upload_atlas(atlas_source.width, atlas_source.height, atlas_source.pixels) {
        release_everything();
        return false;
    }
    device_lost = false;
    return true;
}

// The last frame couldn't be seen at all (window completely covered).
renderer_occluded :: () -> bool { return occluded; }

// Blocks until the swap chain can take another frame (≈ the next vblank).
// Every presented frame must take one count from the frame-latency object,
// or the counts pile up, the waits stop waiting and Present blocks instead
// (a frame of extra input lag). renderer_frame takes it itself when this
// wasn't called first.
renderer_wait_for_frame :: () {
    if frame_waitable && !frame_slot_taken {
        WaitForSingleObjectEx(frame_waitable, 100, .TRUE);
        frame_slot_taken = true;
    }
}

// `vsync` false presents at once (used while the window is being resized).
renderer_frame :: (instances: [] Instance, clear: Color, time: float, vsync := true) {
    if !rtv  return;
    // Frames drawn from WM_SIZE/WM_PAINT come here without waiting: take the
    // count now (without blocking while resizing).
    if frame_waitable && !frame_slot_taken  WaitForSingleObjectEx(frame_waitable, xx ifx vsync then 100 else 0, .TRUE);
    frame_slot_taken = false;
    draw_instances(rtv, back_w, back_h, instances, clear, time);
    hr := IDXGISwapChain_Present(swap_chain, xx ifx vsync then 1 else 0, 0);
    occluded = hr == DXGI_STATUS_OCCLUDED_;
    if hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET {
        log_error("The graphics device was lost (0x%); rebuilding.", formatInt(cast(u32) hr, base = 16));
        device_lost = true;
    }
}

// Renders the frame offscreen and returns BGRA pixels (for --screenshot).
renderer_capture :: (width: s64, height: s64, instances: [] Instance, clear: Color, time: float) -> [] u8 {
    td: D3D11_TEXTURE2D_DESC;
    td.Width = xx width;
    td.Height = xx height;
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = .B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = .DEFAULT;
    td.BindFlags = .RENDER_TARGET;
    target: *ID3D11Texture2D;
    if !check(ID3D11Device_CreateTexture2D(device, *td, null, *target), "CreateTexture2D(capture)")  return .[];
    defer IUnknown_Release(target);
    view: *ID3D11RenderTargetView;
    if !check(ID3D11Device_CreateRenderTargetView(device, target, null, *view), "CreateRenderTargetView(capture)")  return .[];
    defer IUnknown_Release(view);
    draw_instances(view, xx width, xx height, instances, clear, time);

    td.Usage = .STAGING;
    td.BindFlags = 0;
    td.CPUAccessFlags = .READ;
    staging: *ID3D11Texture2D;
    if !check(ID3D11Device_CreateTexture2D(device, *td, null, *staging), "CreateTexture2D(staging)")  return .[];
    defer IUnknown_Release(staging);
    ID3D11DeviceContext_CopyResource(ctx, staging, target);
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if !check(ID3D11DeviceContext_Map(ctx, staging, 0, .READ, 0, *mapped), "Map(staging)")  return .[];
    pixels := NewArray(width * height * 4, u8);
    for y: 0..height - 1  memcpy(pixels.data + y * width * 4, cast(*u8) mapped.pData + y * mapped.RowPitch, width * 4);
    ID3D11DeviceContext_Unmap(ctx, staging, 0);
    return pixels;
}

#scope_file

release_everything :: () {
    if ctx { ID3D11DeviceContext_ClearState(ctx); ID3D11DeviceContext_Flush(ctx); }
    safe_release_and_reset(*rtv);
    safe_release_and_reset(*atlas_view);
    for * images { safe_release_and_reset(*it.rtv); safe_release_and_reset(*it.view); safe_release_and_reset(*it.texture); }   // remade from their pixels
    safe_release_and_reset(*point_sampler);
    safe_release_and_reset(*sampler);
    safe_release_and_reset(*raster_state);
    safe_release_and_reset(*blend_state);
    safe_release_and_reset(*constants);
    safe_release_and_reset(*instance_buffer);
    safe_release_and_reset(*input_layout);
    safe_release_and_reset(*pixel_shader);
    safe_release_and_reset(*vertex_shader);
    if frame_waitable { CloseHandle(frame_waitable); frame_waitable = null; }
    safe_release_and_reset(*swap_chain2);
    safe_release_and_reset(*swap_chain);
    safe_release_and_reset(*ctx);
    safe_release_and_reset(*device);
    instance_capacity = 0;
    back_w = 0;
    back_h = 0;
    frame_slot_taken = false;
    occluded = false;
}

create_target :: () -> bool {
    back: *ID3D11Texture2D;
    if !check(IDXGISwapChain_GetBuffer(swap_chain, 0, *uid(ID3D11Texture2D_UUID), xx *back), "GetBuffer")  return false;
    defer IUnknown_Release(back);
    if !check(ID3D11Device_CreateRenderTargetView(device, back, null, *rtv), "CreateRenderTargetView")  return false;
    td: D3D11_TEXTURE2D_DESC;
    ID3D11Texture2D_GetDesc(back, *td);
    back_w = td.Width;
    back_h = td.Height;
    return true;
}

image_slot :: (id: s32) -> *Image_Slot {
    if id <= 0 || id > images.count || !images[id - 1].used  return null;
    return *images[id - 1];
}

premultiply_into :: (dest: *u8, src: *u8, count: s64) {
    for i: 0..count - 1 {
        s := src + i * 4;
        d := dest + i * 4;
        a := cast(u32) s[3];
        d[0] = cast(u8) ((s[0] * a + 127) / 255);
        d[1] = cast(u8) ((s[1] * a + 127) / 255);
        d[2] = cast(u8) ((s[2] * a + 127) / 255);
        d[3] = s[3];
    }
}

// The picture's view, made on first use (after a device loss too).
image_view :: (id: s32) -> *ID3D11ShaderResourceView {
    slot := image_slot(id);
    if !slot  return null;
    if !slot.view && device && slot.target {
        td: D3D11_TEXTURE2D_DESC;
        td.Width = xx slot.w;
        td.Height = xx slot.h;
        td.MipLevels = 1;
        td.ArraySize = 1;
        td.Format = .R8G8B8A8_UNORM;
        td.SampleDesc.Count = 1;
        td.Usage = .DEFAULT;
        td.BindFlags = .SHADER_RESOURCE | .RENDER_TARGET;
        if !check(ID3D11Device_CreateTexture2D(device, *td, null, *slot.texture), "CreateTexture2D(target)")  return null;
        made := check(ID3D11Device_CreateShaderResourceView(device, xx slot.texture, null, *slot.view), "CreateShaderResourceView(target)");
        made = made && check(ID3D11Device_CreateRenderTargetView(device, xx slot.texture, null, *slot.rtv), "CreateRenderTargetView(target)");
        if !made {
            safe_release_and_reset(*slot.rtv);
            safe_release_and_reset(*slot.view);
            safe_release_and_reset(*slot.texture);
            return null;
        }
        black := float.[0, 0, 0, 1];
        ID3D11DeviceContext_ClearRenderTargetView(ctx, slot.rtv, *black);
    }
    if !slot.view && device && !slot.target {
        td: D3D11_TEXTURE2D_DESC;
        td.Width = xx slot.w;
        td.Height = xx slot.h;
        td.MipLevels = 1;
        td.ArraySize = 1;
        td.Format = .R8G8B8A8_UNORM;
        td.SampleDesc.Count = 1;
        td.Usage = .DEFAULT;
        td.BindFlags = .SHADER_RESOURCE;
        init: D3D11_SUBRESOURCE_DATA;
        init.pSysMem = slot.pixels.data;
        init.SysMemPitch = xx (slot.w * 4);
        if !check(ID3D11Device_CreateTexture2D(device, *td, *init, *slot.texture), "CreateTexture2D(image)")  return null;
        if !check(ID3D11Device_CreateShaderResourceView(device, xx slot.texture, null, *slot.view), "CreateShaderResourceView(image)") {
            safe_release_and_reset(*slot.texture);
            return null;
        }
    }
    return slot.view;
}

draw_instances :: (target: *ID3D11RenderTargetView, width: u32, height: u32, instances: [] Instance, clear: Color, time: float, clear_target := true) {
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *target, null);
    color := float.[clear.r, clear.g, clear.b, 1];
    if clear_target  ID3D11DeviceContext_ClearRenderTargetView(ctx, target, *color);
    if !instances.count  return;

    if instances.count > instance_capacity {
        safe_release_and_reset(*instance_buffer);
        instance_capacity = max(4096, instances.count * 2);
        bd: D3D11_BUFFER_DESC;
        bd.ByteWidth = xx (instance_capacity * size_of(Instance));
        bd.Usage = .DYNAMIC;
        bd.BindFlags = .VERTEX_BUFFER;
        bd.CPUAccessFlags = .WRITE;
        if !check(ID3D11Device_CreateBuffer(device, *bd, null, *instance_buffer), "CreateBuffer(instances)") {
            instance_capacity = 0;
            return;
        }
    }
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if !check(ID3D11DeviceContext_Map(ctx, instance_buffer, 0, .WRITE_DISCARD, 0, *mapped), "Map(instances)")  return;
    memcpy(mapped.pData, instances.data, instances.count * size_of(Instance));
    ID3D11DeviceContext_Unmap(ctx, instance_buffer, 0);

    if SUCCEEDED(ID3D11DeviceContext_Map(ctx, constants, 0, .WRITE_DISCARD, 0, *mapped)) {
        fc := cast(*Frame_Constants) mapped.pData;
        fc.* = .{cast(float32) width, cast(float32) height, time, 0};
        ID3D11DeviceContext_Unmap(ctx, constants, 0);
    }

    vp := D3D11_VIEWPORT.{0, 0, cast(float) width, cast(float) height, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    scissor := RECT.{0, 0, xx width, xx height};
    ID3D11DeviceContext_RSSetScissorRects(ctx, 1, *scissor);
    ID3D11DeviceContext_RSSetState(ctx, raster_state);
    blend_factor := float.[0, 0, 0, 0];
    ID3D11DeviceContext_OMSetBlendState(ctx, blend_state, *blend_factor, 0xFFFFFFFF);
    ID3D11DeviceContext_IASetInputLayout(ctx, input_layout);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLESTRIP);
    stride: u32 = size_of(Instance);
    offset: u32 = 0;
    ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 1, *instance_buffer, *stride, *offset);
    ID3D11DeviceContext_VSSetShader(ctx, vertex_shader, null, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, *constants);
    ID3D11DeviceContext_PSSetShader(ctx, pixel_shader, null, 0);
    ID3D11DeviceContext_PSSetConstantBuffers(ctx, 0, 1, *constants);
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *atlas_view);
    samplers := (*ID3D11SamplerState).[sampler, point_sampler];
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 2, samplers.data);

    // One draw for each run that shares a picture (instances that aren't
    // pictures join whichever run they're in). IMAGE_KIND: draw.jai.
    bound: s32 = 0;
    start := 0;
    for inst, i: instances {
        if inst.params[3] < IMAGE_KIND - 0.5  continue;
        id := cast(s32) inst.extra[1];
        if id == bound  continue;
        if i > start  ID3D11DeviceContext_DrawInstanced(ctx, 4, xx (i - start), 0, xx start);
        start = i;
        bound = id;
        view := image_view(id);
        ID3D11DeviceContext_PSSetShaderResources(ctx, 1, 1, *view);
    }
    ID3D11DeviceContext_DrawInstanced(ctx, 4, xx (instances.count - start), 0, xx start);
    null_view: *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 1, 1, *null_view);
}
