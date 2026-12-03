// The CRT beam simulator's pass (beam.hlsl; docs/native-port.md "CRT beam
// simulator"): the last two game frames as the window shows them (through
// the TV), kept at the window's size, and each refresh drawn from them.
// The window thread only.

beam_ready :: () -> bool { return beam.ready; }

beam_init :: (device: *ID3D11Device) -> bool {
    b := *beam;
    b.device = device;
    if FAILED(ID3D11Device_CreateVertexShader(device, BEAM_VS.data, xx BEAM_VS.count, null, *b.vs))  return false;
    if FAILED(ID3D11Device_CreatePixelShader(device, BEAM_PS.data, xx BEAM_PS.count, null, *b.ps))  return false;
    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = 16;
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if FAILED(ID3D11Device_CreateBuffer(device, *cb, null, *b.cb))  return false;
    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_POINT;
    sd.AddressU = .CLAMP; sd.AddressV = .CLAMP; sd.AddressW = .CLAMP;
    sd.MaxLOD = 1000;
    if FAILED(ID3D11Device_CreateSamplerState(device, *sd, *b.sampler))  return false;
    b.ready = true;
    return true;
}

// The target the next game frame is drawn into (at the window's size).
// Afterwards beam_frame_done makes it the newest.
beam_next_target :: (w: s32, h: s32) -> *ID3D11RenderTargetView {
    b := *beam;
    if w != b.w || h != b.h {
        for 0..1 {
            if b.rtv[it] { IUnknown_Release(b.rtv[it]); b.rtv[it] = null; }
            if b.srv[it] { IUnknown_Release(b.srv[it]); b.srv[it] = null; }
            if b.tex[it] { IUnknown_Release(b.tex[it]); b.tex[it] = null; }
            td: D3D11_TEXTURE2D_DESC;
            td.Width = cast(u32) w; td.Height = cast(u32) h;
            td.MipLevels = 1; td.ArraySize = 1;
            td.Format = .B8G8R8A8_UNORM;
            td.SampleDesc.Count = 1;
            td.Usage = .DEFAULT;
            td.BindFlags = .RENDER_TARGET | .SHADER_RESOURCE;
            if FAILED(ID3D11Device_CreateTexture2D(b.device, *td, null, *b.tex[it]))  return null;
            ID3D11Device_CreateShaderResourceView(b.device, b.tex[it], null, *b.srv[it]);
            ID3D11Device_CreateRenderTargetView(b.device, b.tex[it], null, *b.rtv[it]);
        }
        b.w = w; b.h = h;
        b.frames = 0;
    }
    return b.rtv[1 - b.newest];
}

// The textures need a frame (none yet, or the window's size changed).
beam_needs_frame :: (w: s32, h: s32) -> bool { return w != beam.w || h != beam.h || beam.frames == 0; }

beam_frame_done :: () {
    beam.newest = 1 - beam.newest;
    beam.frames += 1;
}

// One refresh of the simulated tube into `target`. False before there are
// two frames to draw from.
beam_draw :: (ctx: *ID3D11DeviceContext, target: *ID3D11RenderTargetView, w: s32, h: s32, fph: float, raster: float, gain: float) -> bool {
    b := *beam;
    if !b.ready || b.frames < 1 || w != b.w || h != b.h  return false;
    older := ifx b.frames >= 2 then b.srv[1 - b.newest] else b.srv[b.newest];
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if FAILED(ID3D11DeviceContext_Map(ctx, b.cb, 0, .WRITE_DISCARD, 0, *mapped))  return false;
    c := float32.[fph, raster, gain, 0];
    memcpy(mapped.pData, c.data, 16);
    ID3D11DeviceContext_Unmap(ctx, b.cb, 0);
    vp := D3D11_VIEWPORT.{TopLeftX = 0, TopLeftY = 0, Width = cast(float) w, Height = cast(float) h, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *target, null);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
    ID3D11DeviceContext_VSSetShader(ctx, b.vs, null, 0);
    ID3D11DeviceContext_PSSetShader(ctx, b.ps, null, 0);
    ID3D11DeviceContext_PSSetConstantBuffers(ctx, 0, 1, *b.cb);
    views := *ID3D11ShaderResourceView.[b.srv[b.newest], older];
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, views.data);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *b.sampler);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    none := *ID3D11ShaderResourceView.[null, null];
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, none.data);
    return true;
}

#scope_file

beam: struct {
    ready:   bool;
    device:  *ID3D11Device;
    vs:      *ID3D11VertexShader;
    ps:      *ID3D11PixelShader;
    cb:      *ID3D11Buffer;
    sampler: *ID3D11SamplerState;
    tex:     [2] *ID3D11Texture2D;
    srv:     [2] *ID3D11ShaderResourceView;
    rtv:     [2] *ID3D11RenderTargetView;
    w, h:    s32;
    newest:  s32;
    frames:  s64;     // drawn since the size changed
};

BEAM_VS :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/beam_vs.cso", #filepath));
    assert(ok, "Missing beam_vs.cso (built by native/build.jai)");
    return data;
};
BEAM_PS :: #run,host -> string {   // on the compiling machine, so a cross-compile works
    #import "Basic"; #import "File";
    data, ok := read_entire_file(tprint("%/../../.build/gen/beam_ps.cso", #filepath));
    assert(ok, "Missing beam_ps.cso (built by native/build.jai)");
    return data;
};

