// The presenter (Direct3D 11).
//
// The game thread's CPU-rendered frame (the Authentic renderer, soft.jai),
// shown 4:3, letterboxed, with point sampling. F4 shows it through the CRT
// display (crt.hlsl), a presentation filter that never changes the frame
// itself. A Vulkan or Metal backend implements the same procedures.

#scope_file
VS_BYTECODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/present_vs.cso", #filepath));
    assert(ok, "Missing present_vs.cso (built by native/build.jai)");
    return data;
};
PS_BYTECODE :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/present_ps.cso", #filepath));
    assert(ok, "Missing present_ps.cso (built by native/build.jai)");
    return data;
};


Present_Constants :: struct { uv_scale: [2] float32; pad: [2] float32; }

device:       *ID3D11Device;
ctx:          *ID3D11DeviceContext;
swap_chain:   *IDXGISwapChain1;
rtv:          *ID3D11RenderTargetView;
vs:           *ID3D11VertexShader;
ps:           *ID3D11PixelShader;
texture:      *ID3D11Texture2D;
texture_view: *ID3D11ShaderResourceView;
point_sampler: *ID3D11SamplerState;
constants:    *ID3D11Buffer;
shown_serial: u64;
frame_w, frame_h: s32;
checked_at: s64;          // check_output's count
output_monitor: HMONITOR;
copy:         [] u32;

ok :: (hr: HRESULT, what: string) -> bool {
    if SUCCEEDED(hr)  return true;
    print("% failed: 0x%\n", what, formatInt(cast,no_check(u32) hr, base = 16));
    return false;
}

release :: (p: **$T) { if p.* { IUnknown_Release(p.*); p.* = null; } }

create_target :: () -> bool {
    back: *ID3D11Texture2D;
    if !ok(IDXGISwapChain_GetBuffer(swap_chain, 0, *uid(ID3D11Texture2D_UUID), xx *back), "GetBuffer")  return false;
    defer IUnknown_Release(back);
    return ok(ID3D11Device_CreateRenderTargetView(device, back, null, *rtv), "CreateRenderTargetView");
}

make_texture :: (w: s64, h: s64, format: DXGI_FORMAT, bind: D3D11_BIND_FLAG, tex: **ID3D11Texture2D, srv: **ID3D11ShaderResourceView = null, rt: **ID3D11RenderTargetView = null) -> bool {
    td: D3D11_TEXTURE2D_DESC;
    td.Width = cast(u32) w; td.Height = cast(u32) h;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = format;
    td.SampleDesc.Count = 1;
    td.Usage = .DEFAULT;
    td.BindFlags = bind;
    if !ok(ID3D11Device_CreateTexture2D(device, *td, null, tex), "CreateTexture2D")  return false;
    if srv && !ok(ID3D11Device_CreateShaderResourceView(device, tex.*, null, srv), "CreateShaderResourceView")  return false;
    if rt && !ok(ID3D11Device_CreateRenderTargetView(device, tex.*, null, rt), "CreateRenderTargetView")  return false;
    return true;
}

// The frame through the CRT; false before the first frame.
crt_frame :: (target: *ID3D11RenderTargetView, width: s32, height: s32) -> bool {
    black := float32.[0, 0, 0, 1];
    if frame_w <= 0 || frame_h <= 0  return false;
    ID3D11DeviceContext_ClearRenderTargetView(ctx, target, *black);
    crt_present(texture_view, frame_w, frame_h, frame_w, shown_serial, *crt_looks[cast(s64) crt_preset], cast(s64) crt_preset,
                crt_settings_serial, crt_curvature, crt_white_kelvin(), target, width, height);
    return true;
}

// The game's newest frame into the texture (when there's a new one: true).
upload_frame :: () -> bool {
    s := *runtime.screen;
    lock(*s.lock);
    fresh := s.latest.serial != shown_serial;
    if fresh {
        shown_serial = s.latest.serial;
        frame_w = s.latest.w; frame_h = s.latest.h;
        memcpy(copy.data, s.latest.pixels.data, FRAME_MAX_W * frame_h * 4);
    }
    unlock(*s.lock);
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if fresh {
        if SUCCEEDED(ID3D11DeviceContext_Map(ctx, texture, 0, .WRITE_DISCARD, 0, *mapped)) {
            for y: 0..cast(s64) frame_h - 1  memcpy(cast(*u8) mapped.pData + y * cast(s64) mapped.RowPitch, copy.data + y * FRAME_MAX_W, cast(s64) frame_w * 4);
            ID3D11DeviceContext_Unmap(ctx, texture, 0);
        }
    }
    return fresh;
}

// The picture as the window shows it, into `target`: the frame (through
// the CRT), then (with_overlay) the Esc window and the notifications.
draw_window :: (target: *ID3D11RenderTargetView, width: s32, height: s32, with_overlay := true) {
    if crt_preset != .OFF && crt_ready() && crt_frame(target, width, height) {
        if with_overlay  overlay_draw(ctx, target, width, height);
        return;
    }
    mapped: D3D11_MAPPED_SUBRESOURCE;
    c: Present_Constants;
    c.uv_scale = .[cast(float32) frame_w / FRAME_MAX_W, cast(float32) frame_h / FRAME_MAX_H];
    if SUCCEEDED(ID3D11DeviceContext_Map(ctx, constants, 0, .WRITE_DISCARD, 0, *mapped)) {
        memcpy(mapped.pData, *c, size_of(Present_Constants));
        ID3D11DeviceContext_Unmap(ctx, constants, 0);
    }

    black := float32.[0, 0, 0, 1];
    ID3D11DeviceContext_ClearRenderTargetView(ctx, target, *black);
    ww := cast(float32) width; wh := cast(float32) height;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    vp := D3D11_VIEWPORT.{TopLeftX = (ww - vw) / 2, TopLeftY = (wh - vh) / 2, Width = vw, Height = vh, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *target, null);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
    ID3D11DeviceContext_VSSetShader(ctx, vs, null, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, null, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, *constants);
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *texture_view);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *point_sampler);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    none: *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *none);
    if with_overlay  overlay_draw(ctx, target, width, height);   // the Esc window and notifications
}

#scope_export
present_init :: (hwnd: HWND) -> bool {
    levels := D3D_FEATURE_LEVEL.[._11_0, ._10_1, ._10_0];
    hr: HRESULT;
    for driver: D3D_DRIVER_TYPE.[.HARDWARE, .WARP] {
        hr = D3D11CreateDevice(null, driver, null, .BGRA_SUPPORT, levels.data, levels.count, D3D11_SDK_VERSION, *device, null, *ctx);
        if SUCCEEDED(hr)  break;
    }
    if !ok(hr, "D3D11CreateDevice")  return false;

    factory: *IDXGIFactory2;
    {
        dxgi_device: *IDXGIDevice;
        adapter: *IDXGIAdapter;
        if !ok(IUnknown_QueryInterface(device, *uid(IDXGIDevice_UUID), xx *dxgi_device), "IDXGIDevice")  return false;
        defer IUnknown_Release(dxgi_device);
        if !ok(IDXGIDevice_GetAdapter(dxgi_device, *adapter), "GetAdapter")  return false;
        defer IUnknown_Release(adapter);
        if !ok(IDXGIObject_GetParent(adapter, *uid(IDXGIFactory2_UUID), xx *factory), "IDXGIFactory2")  return false;
    }
    defer IUnknown_Release(factory);
    // One frame queued, not three (render/pacing.jai).
    {
        dxgi1: *IDXGIDevice1;
        if SUCCEEDED(IUnknown_QueryInterface(device, *uid(IDXGIDevice1_UUID), xx *dxgi1)) {
            IDXGIDevice1_SetMaximumFrameLatency(dxgi1, 1);
            IUnknown_Release(dxgi1);
        }
    }

    desc: DXGI_SWAP_CHAIN_DESC1;
    desc.Format = .B8G8R8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = .RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.Scaling = .STRETCH;
    desc.AlphaMode = .IGNORE;
    desc.SwapEffect = .FLIP_DISCARD;
    hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, device, hwnd, *desc, null, null, *swap_chain);
    if FAILED(hr) {
        desc.SwapEffect = .FLIP_SEQUENTIAL;
        hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, device, hwnd, *desc, null, null, *swap_chain);
    }
    if !ok(hr, "CreateSwapChainForHwnd")  return false;
    IDXGIFactory_MakeWindowAssociation(factory, hwnd, cast(u32) DXGI_MWA.NO_ALT_ENTER);
    if !create_target()  return false;

    if !ok(ID3D11Device_CreateVertexShader(device, VS_BYTECODE.data, xx VS_BYTECODE.count, null, *vs), "CreateVertexShader")  return false;
    if !ok(ID3D11Device_CreatePixelShader(device, PS_BYTECODE.data, xx PS_BYTECODE.count, null, *ps), "CreatePixelShader")  return false;

    td: D3D11_TEXTURE2D_DESC;
    td.Width = FRAME_MAX_W; td.Height = FRAME_MAX_H;
    td.MipLevels = 1; td.ArraySize = 1;
    td.Format = .B8G8R8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = .DYNAMIC;
    td.BindFlags = .SHADER_RESOURCE;
    td.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateTexture2D(device, *td, null, *texture), "CreateTexture2D")  return false;
    if !ok(ID3D11Device_CreateShaderResourceView(device, texture, null, *texture_view), "CreateShaderResourceView")  return false;

    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_POINT;
    sd.AddressU = .CLAMP; sd.AddressV = .CLAMP; sd.AddressW = .CLAMP;
    sd.MaxLOD = 1000;
    if !ok(ID3D11Device_CreateSamplerState(device, *sd, *point_sampler), "CreateSamplerState")  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Present_Constants);
    cb.Usage = .DYNAMIC;
    cb.BindFlags = .CONSTANT_BUFFER;
    cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(device, *cb, null, *constants), "CreateBuffer")  return false;
    copy = NewArray(FRAME_MAX_W * FRAME_MAX_H, u32);
    if !crt_init(device, ctx)  print("The CRT display is unavailable.\n");
    if !overlay_init(device)  print("The settings page is unavailable.\n");
    if !beam_init(device)  print("The CRT beam simulator is unavailable.\n");
    pacing_start(window_output());
    return true;
}

// The monitor the window is on (the first one, when Windows can't say: a
// hidden window).
window_output :: () -> *IDXGIOutput {
    out: *IDXGIOutput;
    // TOKI_PACING_OUTPUT=N (development): the adapter's output N instead
    // (a hidden window is on no monitor).
    forced := env("TOKI_PACING_OUTPUT");
    if !forced.count && SUCCEEDED(IDXGISwapChain_GetContainingOutput(swap_chain, *out)) && out  return out;
    dxgi_device: *IDXGIDevice;
    adapter: *IDXGIAdapter;
    if FAILED(IUnknown_QueryInterface(device, *uid(IDXGIDevice_UUID), xx *dxgi_device))  return null;
    defer IUnknown_Release(dxgi_device);
    if FAILED(IDXGIDevice_GetAdapter(dxgi_device, *adapter))  return null;
    defer IUnknown_Release(adapter);
    if FAILED(IDXGIAdapter_EnumOutputs(adapter, cast(u32) ifx forced.count then string_to_int(forced) else 0, *out))  return null;
    return out;
}

// Now and then: the window may have moved to another monitor.
check_output :: () {
    checked_at += 1;
    if checked_at % 60 != 0  return;
    out := window_output();
    if !out  return;
    desc: DXGI_OUTPUT_DESC;
    IDXGIOutput_GetDesc(out, *desc);
    if desc.Monitor == output_monitor { IUnknown_Release(out); return; }
    output_monitor = desc.Monitor;
    pacing_set_output(out);
}

// The function keys: change a setting, say so on screen, and keep it
// (--settings).
present_next_crt :: () {
    crt_set_preset(cast(Crt_Preset) ((cast(s64) crt_preset + 1) % CRT_PRESET_NAMES.count));
    game_notify("TV", CRT_PRESET_TITLES[cast(s64) crt_preset]);
    game_settings_save();
}

present_toggle_curvature :: () {
    crt_set_curvature(!crt_curvature);
    game_notify("Screen curvature", ifx crt_curvature then "On" else "Off");
    game_settings_save();
}

present_next_white :: () {
    crt_set_white(cast(Crt_White) ((cast(s64) crt_white + 1) % CRT_WHITE_NAMES.count));
    game_notify("Colour temperature", crt_white_title(crt_white));
    game_settings_save();
}

// Draw the latest frame. With the beam simulator (fph > 0): this
// refresh's part of the CRT frame, `raster` (0..1) into it (beam.hlsl).
present_frame :: (fph: float = 0, raster: float = 0) {
    if game_window.resized {
        game_window.resized = false;
        release(*rtv);
        if game_window.width > 0 && game_window.height > 0 {
            IDXGISwapChain_ResizeBuffers(swap_chain, 0, cast(u32) game_window.width, cast(u32) game_window.height, .UNKNOWN, 0);
            create_target();
        }
    }
    if !rtv  return;
    check_output();
    fresh := upload_frame();
    w, h := game_window.width, game_window.height;
    if fph > 0 && beam_ready() {
        if fresh || beam_needs_frame(w, h) {
            target := beam_next_target(w, h);
            if target { draw_window(target, w, h, with_overlay = false); beam_frame_done(); }
        }
        if beam_draw(ctx, rtv, w, h, fph, raster, game_settings.beam_gain / 100.0) {
            overlay_draw(ctx, rtv, w, h);
            IDXGISwapChain_Present(swap_chain, 1, 0);
            return;
        }
    }
    draw_window(rtv, w, h);
    IDXGISwapChain_Present(swap_chain, 1, 0);
}

// TOKI_BEAM_SHOTS=1 (development): F10 saves each refresh of a CRT frame as
// the beam simulator draws it (the window hidden: from the current frame).
save_beam_pictures :: (dir: string, fph: float) -> s64 {
    w := game_window.width; h := game_window.height;
    if w <= 0 || h <= 0 || fph <= 0 || !beam_ready()  return 0;
    upload_frame();
    for 1..2 {   // the frame as both the newest and the one before
        target := beam_next_target(w, h);
        if !target  return 0;
        draw_window(target, w, h, with_overlay = false);
        beam_frame_done();
    }
    tex, staging: *ID3D11Texture2D;
    target: *ID3D11RenderTargetView;
    defer { release(*target); release(*tex); release(*staging); }
    if !make_texture(w, h, .B8G8R8A8_UNORM, .RENDER_TARGET, *tex, rt = *target)  return 0;
    td: D3D11_TEXTURE2D_DESC;
    ID3D11Texture2D_GetDesc(tex, *td);
    td.Usage = .STAGING; td.BindFlags = 0; td.CPUAccessFlags = .READ;
    if FAILED(ID3D11Device_CreateTexture2D(device, *td, null, *staging))  return 0;
    count := cast(s64) (fph + 0.999);
    for k: 0..count - 1 {
        if !beam_draw(ctx, target, w, h, fph, k / fph, game_settings.beam_gain / 100.0)  return k;
        ID3D11DeviceContext_CopyResource(ctx, staging, tex);
        mapped: D3D11_MAPPED_SUBRESOURCE;
        if FAILED(ID3D11DeviceContext_Map(ctx, staging, 0, .READ, 0, *mapped))  return k;
        bgra := NewArray(w * h * 4, u8,, temp);
        for y: 0..h - 1  memcpy(bgra.data + y * w * 4, cast(*u8) mapped.pData + y * cast(s64) mapped.RowPitch, w * 4);
        ID3D11DeviceContext_Unmap(ctx, staging, 0);
        for i: 0..w * h - 1  bgra[i * 4 + 3] = 255;
        write_png_bgra(tprint("%/beam_%.png", dir, k), w, h, bgra);
    }
    return count;
}

// The window's picture as it's shown (the game, the CRT, the Esc window),
// drawn again offscreen and saved as a PNG: F10 while the Esc window is
// open (a hidden window, which draws nothing, too).
save_window_picture :: (path: string) -> bool {
    w := game_window.width; h := game_window.height;
    if w <= 0 || h <= 0  return false;
    tex, staging: *ID3D11Texture2D;
    target: *ID3D11RenderTargetView;
    defer { release(*target); release(*tex); release(*staging); }
    if !make_texture(w, h, .B8G8R8A8_UNORM, .RENDER_TARGET, *tex, rt = *target)  return false;
    upload_frame();
    draw_window(target, w, h);
    td: D3D11_TEXTURE2D_DESC;
    ID3D11Texture2D_GetDesc(tex, *td);
    td.Usage = .STAGING; td.BindFlags = 0; td.CPUAccessFlags = .READ;
    if !ok(ID3D11Device_CreateTexture2D(device, *td, null, *staging), "CreateTexture2D(staging)")  return false;
    ID3D11DeviceContext_CopyResource(ctx, staging, tex);
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if !ok(ID3D11DeviceContext_Map(ctx, staging, 0, .READ, 0, *mapped), "Map(staging)")  return false;
    bgra := NewArray(w * h * 4, u8,, temp);
    for y: 0..h - 1  memcpy(bgra.data + y * w * 4, cast(*u8) mapped.pData + y * cast(s64) mapped.RowPitch, w * 4);
    ID3D11DeviceContext_Unmap(ctx, staging, 0);
    for i: 0..w * h - 1  bgra[i * 4 + 3] = 255;
    return write_png_bgra(path, w, h, bgra);
}
