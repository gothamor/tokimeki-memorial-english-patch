// The presenter and the high-resolution renderer (Direct3D 11).
//
// Authentic: the game thread's CPU-rendered frame, shown with point
// sampling. High resolution: each frame's ordered drawing record (libgpu.jai
// Gpu_Prim: primitives, fills, copies, loads) replayed into a VRAM-sized
// render target at N times the resolution, textures read from the frame's
// VRAM (hw.hlsl), and the display area shown with smooth scaling. F2 switches
// between them, F3 changes N. Both show the picture 4:3, letterboxed. F4
// shows either through the CRT display (crt.hlsl), a presentation filter
// that never changes the frame itself. A Vulkan or Metal backend
// implements the same procedures.

#scope_file
VS_BYTECODE    :: #run read_gen_file("present_vs.cso");
PS_BYTECODE    :: #run read_gen_file("present_ps.cso");
HW_VS_BYTECODE :: #run read_gen_file("hw_vs.cso");
HW_PS_BYTECODE :: #run read_gen_file("hw_ps.cso");

read_gen_file :: (name: string) -> string {
    path := tprint("%/../../.build/gen/%", #filepath, name);
    data, ok := read_entire_file(path);
    assert(ok, "Missing % (built by native/build.jai)", path);
    return data;
}

Present_Constants :: struct { uv_scale: [2] float32; uv_offset: [2] float32; }
Hw_Pass :: struct { kind: u32; pad: [3] u32; }

Hw_Vertex :: struct {
    pos:   [2] float32;
    color: [4] float32;
    uv:    [2] float32;
    info:  [4] u32;      // clut, texture page, flags, texture window
}

device:       *ID3D11Device;
ctx:          *ID3D11DeviceContext;
swap_chain:   *IDXGISwapChain1;
rtv:          *ID3D11RenderTargetView;
vs:           *ID3D11VertexShader;
ps:           *ID3D11PixelShader;
texture:      *ID3D11Texture2D;
texture_view: *ID3D11ShaderResourceView;
point_sampler, linear_sampler: *ID3D11SamplerState;
constants:    *ID3D11Buffer;
shown_serial: u64;
frame_w, frame_h: s32;
copy:         [] u32;

// High-resolution renderer.
Hw :: struct {
    scale:      s32;
    target:     *ID3D11Texture2D;
    target_rtv: *ID3D11RenderTargetView;
    target_srv: *ID3D11ShaderResourceView;
    scratch:    *ID3D11Texture2D;         // for VRAM-to-VRAM copies
    vram_tex:   *ID3D11Texture2D;
    vram_srv:   *ID3D11ShaderResourceView;
    load_tex:   *ID3D11Texture2D;
    load_srv:   *ID3D11ShaderResourceView;
    vs:         *ID3D11VertexShader;
    ps:         *ID3D11PixelShader;
    layout:     *ID3D11InputLayout;
    vb:         *ID3D11Buffer;
    vb_capacity: s64;
    pass_cb:    *ID3D11Buffer;
    raster:     *ID3D11RasterizerState;
    blend:      [4] *ID3D11BlendState;    // the four semi-transparency modes
    // The frame being replayed (copied from the game thread).
    frame:      Hw_Frame;
    verts:      [..] Hw_Vertex;
    ready:      bool;
    serial:     u64;
}
hw: Hw;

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

hw_init :: () -> bool {
    h := *hw;
    if !ok(ID3D11Device_CreateVertexShader(device, HW_VS_BYTECODE.data, xx HW_VS_BYTECODE.count, null, *h.vs), "CreateVertexShader(hw)")  return false;
    if !ok(ID3D11Device_CreatePixelShader(device, HW_PS_BYTECODE.data, xx HW_PS_BYTECODE.count, null, *h.ps), "CreatePixelShader(hw)")  return false;
    layout := D3D11_INPUT_ELEMENT_DESC.[
        .{SemanticName = "POSITION".data, Format = .R32G32_FLOAT,       AlignedByteOffset = 0,  InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "COLOR".data,    Format = .R32G32B32A32_FLOAT, AlignedByteOffset = 8,  InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "TEXCOORD".data, Format = .R32G32_FLOAT,       AlignedByteOffset = 24, InputSlotClass = .VERTEX_DATA},
        .{SemanticName = "INFO".data,     Format = .R32G32B32A32_UINT,  AlignedByteOffset = 32, InputSlotClass = .VERTEX_DATA},
    ];
    if !ok(ID3D11Device_CreateInputLayout(device, layout.data, layout.count, HW_VS_BYTECODE.data, xx HW_VS_BYTECODE.count, *h.layout), "CreateInputLayout")  return false;
    if !make_texture(VRAM_W, VRAM_H, .R16_UINT, .SHADER_RESOURCE, *h.vram_tex, *h.vram_srv)  return false;
    if !make_texture(VRAM_W, VRAM_H, .R16_UINT, .SHADER_RESOURCE, *h.load_tex, *h.load_srv)  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Hw_Pass);
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(device, *cb, null, *h.pass_cb), "CreateBuffer(pass)")  return false;

    rd: D3D11_RASTERIZER_DESC;
    rd.FillMode = .SOLID; rd.CullMode = .NONE; rd.ScissorEnable = .TRUE;
    if !ok(ID3D11Device_CreateRasterizerState(device, *rd, *h.raster), "CreateRasterizerState")  return false;

    // B/2 + F/2, B + F, B - F, B + F/4 (the factors come from the blend factor).
    for mode: 0..3 {
        bd: D3D11_BLEND_DESC;
        t := *bd.RenderTarget[0];
        t.BlendEnable = .TRUE;
        t.RenderTargetWriteMask = cast(u8) D3D11_COLOR_WRITE_ENABLE.ALL;
        t.SrcBlendAlpha = .ONE; t.DestBlendAlpha = .ZERO; t.BlendOpAlpha = .ADD;
        if mode == {
          case 0; t.SrcBlend = .BLEND_FACTOR; t.DestBlend = .BLEND_FACTOR; t.BlendOp = .ADD;
          case 1; t.SrcBlend = .ONE;          t.DestBlend = .ONE;          t.BlendOp = .ADD;
          case 2; t.SrcBlend = .ONE;          t.DestBlend = .ONE;          t.BlendOp = .REV_SUBTRACT;
          case 3; t.SrcBlend = .BLEND_FACTOR; t.DestBlend = .ONE;          t.BlendOp = .ADD;
        }
        if !ok(ID3D11Device_CreateBlendState(device, *bd, *h.blend[mode]), "CreateBlendState")  return false;
    }
    return hw_set_scale(4);
}

hw_set_scale :: (scale: s32) -> bool {
    h := *hw;
    release(*h.target_rtv); release(*h.target_srv); release(*h.target); release(*h.scratch);
    h.scale = scale;
    w := VRAM_W * cast(s64) scale; ht := VRAM_H * cast(s64) scale;
    if !make_texture(w, ht, .R8G8B8A8_UNORM, .RENDER_TARGET | .SHADER_RESOURCE, *h.target, *h.target_srv, *h.target_rtv)  return false;
    if !make_texture(w, ht, .R8G8B8A8_UNORM, .SHADER_RESOURCE, *h.scratch)  return false;
    black := float32.[0, 0, 0, 1];
    ID3D11DeviceContext_ClearRenderTargetView(ctx, h.target_rtv, *black);
    return true;
}

sx11 :: inline (v: u32) -> s64 { return ((cast(s64) v & 0x7FF) << 53) >> 53; }

// A primitive as triangles (the same decoding as soft.jai's).
decode_prim :: (p: *Gpu_Prim, out: *[..] Hw_Vertex) -> semi: bool, semi_mode: s64 {
    w := p.words;
    cmd := w[0];
    op := cmd >> 24;
    off_x := sx11(p.offset); off_y := sx11(p.offset >> 11);
    tp := p.texpage;
    page := (tp & 0x1FF);
    semi_mode := cast(s64) ((tp >> 5) & 3);
    vert :: (x: s64, y: s64, c: u32, u: s64, v: s64, info: [4] u32) -> Hw_Vertex {
        h: Hw_Vertex;
        h.pos = .[cast(float32) x, cast(float32) y];
        h.color = .[cast(float32) (c & 0xFF), cast(float32) ((c >> 8) & 0xFF), cast(float32) ((c >> 16) & 0xFF), 1];
        h.uv = .[cast(float32) u, cast(float32) v];
        h.info = info;
        return h;
    }
    page_info :: (page: u32) -> u32 { return ((page & 0xF) * 64) | ((((page >> 4) & 1) * 256) << 16); }

    if op >= 0x20 && op < 0x40 {
        gouraud := (op & 0x10) != 0; quad := (op & 0x08) != 0; textured := (op & 0x04) != 0;
        semi := (op & 0x02) != 0; raw := (op & 0x01) != 0;
        n := ifx quad then 4 else 3;
        xs, ys, us, vs: [4] s64;
        cs: [4] u32;
        clut, poly_page: u32;
        poly_page = page;
        k := 1;
        for i: 0..n - 1 {
            c := ifx i == 0 || !gouraud then cmd else w[k];
            if i > 0 && gouraud  k += 1;
            cs[i] = ifx raw && textured then 0x80_8080 else c;
            xs[i] = sx11(w[k]) + off_x; ys[i] = sx11(w[k] >> 16) + off_y;
            k += 1;
            if textured {
                uv := w[k];
                us[i] = cast(s64) (uv & 0xFF); vs[i] = cast(s64) ((uv >> 8) & 0xFF);
                if i == 0  clut = (((uv >> 16) & 0x3F) * 16) | ((((uv >> 22) & 0x1FF)) << 16);
                if i == 1  { poly_page = (uv >> 16) & 0x1FF; if semi  semi_mode = cast(s64) ((poly_page >> 5) & 3); }
                k += 1;
            }
        }
        minx := min(min(xs[0], xs[1]), xs[2]); maxx := max(max(xs[0], xs[1]), xs[2]);
        miny := min(min(ys[0], ys[1]), ys[2]); maxy := max(max(ys[0], ys[1]), ys[2]);
        if maxx - minx >= 1024 || maxy - miny >= 512  return false, 0;   // the GPU skips these
        flags := (cast(u32) textured) | ((cast(u32) raw) << 1) | (((poly_page >> 7) & 3) << 2) | ((cast(u32) semi) << 4);
        info := u32.[clut, page_info(poly_page), flags, p.texwindow & 0xF_FFFF];
        for t: 0..ifx quad then 1 else 0 {
            idx := ifx t == 0 then s64.[0, 1, 2] else s64.[1, 2, 3];
            for idx  array_add(out, vert(xs[it], ys[it], cs[it], us[it], vs[it], info));
        }
        return semi, semi_mode;
    }
    if op >= 0x60 && op < 0x80 {
        textured := (op & 0x04) != 0; semi := (op & 0x02) != 0; raw := (op & 0x01) != 0;
        x := sx11(w[1]) + off_x; y := sx11(w[1] >> 16) + off_y;
        k := 2;
        u0, v0: s64; clut: u32;
        if textured {
            uv := w[k];
            u0 = cast(s64) (uv & 0xFF); v0 = cast(s64) ((uv >> 8) & 0xFF);
            clut = (((uv >> 16) & 0x3F) * 16) | ((((uv >> 22) & 0x1FF)) << 16);
            k += 1;
        }
        rw, rh: s64;
        if (op >> 3) & 3 == {
          case 0; rw = cast(s64) (w[k] & 0x3FF); rh = cast(s64) ((w[k] >> 16) & 0x1FF);
          case 1; rw, rh = 1, 1;
          case 2; rw, rh = 8, 8;
          case 3; rw, rh = 16, 16;
        }
        if !rw || !rh  return false, 0;
        c := ifx raw && textured then cast(u32) 0x80_8080 else cmd;
        flags := (cast(u32) textured) | ((cast(u32) raw) << 1) | (((page >> 7) & 3) << 2) | ((cast(u32) semi) << 4);
        info := u32.[clut, page_info(page), flags, p.texwindow & 0xF_FFFF];
        a := vert(x, y, c, u0, v0, info);
        b := vert(x + rw, y, c, u0 + rw, v0, info);
        cc := vert(x, y + rh, c, u0, v0 + rh, info);
        d := vert(x + rw, y + rh, c, u0 + rw, v0 + rh, info);
        array_add(out, a, b, cc, b, cc, d);
        return semi, semi_mode;
    }
    if op >= 0x40 && op < 0x60 {
        // Lines: each segment as a one-pixel-wide parallelogram (wide along
        // the minor axis), end point included, gouraud colors per end.
        gouraud := (op & 0x10) != 0; poly := (op & 0x08) != 0; semi := (op & 0x02) != 0;
        xs, ys: [16] s64;
        cs: [16] u32;
        count := 0;
        k := 1;
        c := cmd;
        while k < p.count && count < 16 {
            if poly && count >= 2 && (w[k] & 0xF000_F000) == 0x5000_5000  break;
            if count > 0 && gouraud { c = w[k]; k += 1; if k >= p.count  break; }
            cs[count] = c;
            xs[count] = sx11(w[k]) + off_x; ys[count] = sx11(w[k] >> 16) + off_y;
            k += 1;
            count += 1;
            if !poly && count == 2  break;
        }
        info := u32.[0, 0, (cast(u32) semi) << 4, 0];
        for i: 0..count - 2 {
            x0, y0, x1, y1 := xs[i], ys[i], xs[i + 1], ys[i + 1];
            dx := x1 - x0; dy := y1 - y0;
            if (ifx dx < 0 then -dx else dx) >= 1024 || (ifx dy < 0 then -dy else dy) >= 512  continue;
            // Pixel corners: from the start pixel to the far side of the end pixel.
            ax, ay, bx, by := cast(float32) x0, cast(float32) y0, cast(float32) x1, cast(float32) y1;
            ex, ey: float32;   // the one-pixel width
            if (ifx dx < 0 then -dx else dx) >= (ifx dy < 0 then -dy else dy) {
                if dx >= 0 bx += 1; else ax += 1;
                ey = 1;
            } else {
                if dy >= 0 by += 1; else ay += 1;
                ex = 1;
            }
            lv :: (x: float32, y: float32, c: u32, info: [4] u32) -> Hw_Vertex {
                h: Hw_Vertex;
                h.pos = .[x, y];
                h.color = .[cast(float32) (c & 0xFF), cast(float32) ((c >> 8) & 0xFF), cast(float32) ((c >> 16) & 0xFF), 1];
                h.info = info;
                return h;
            }
            c0 := cs[i]; c1 := ifx gouraud then cs[i + 1] else cs[i];
            a := lv(ax, ay, c0, info); b := lv(bx, by, c1, info);
            a2 := lv(ax + ex, ay + ey, c0, info); b2 := lv(bx + ex, by + ey, c1, info);
            array_add(out, a, b, a2, b, a2, b2);
        }
        return semi, semi_mode;
    }
    return false, 0;
}

quad_verts :: (out: *[..] Hw_Vertex, x: s64, y: s64, w: s64, h: s64, color: u32, flags: u32, uv: bool) {
    v :: (x: s64, y: s64, color: u32, flags: u32, uv: bool) -> Hw_Vertex {
        h: Hw_Vertex;
        h.pos = .[cast(float32) x, cast(float32) y];
        h.color = .[cast(float32) (color & 0xFF), cast(float32) ((color >> 8) & 0xFF), cast(float32) ((color >> 16) & 0xFF), 1];
        if uv  h.uv = .[cast(float32) x, cast(float32) y];
        h.info = .[0, 0, flags, 0];
        return h;
    }
    a := v(x, y, color, flags, uv); b := v(x + w, y, color, flags, uv);
    c := v(x, y + h, color, flags, uv); d := v(x + w, y + h, color, flags, uv);
    array_add(out, a, b, c, b, c, d);
}

set_pass :: (kind: u32) {
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if SUCCEEDED(ID3D11DeviceContext_Map(ctx, hw.pass_cb, 0, .WRITE_DISCARD, 0, *mapped)) {
        p := Hw_Pass.{kind = kind};
        memcpy(mapped.pData, *p, size_of(Hw_Pass));
        ID3D11DeviceContext_Unmap(ctx, hw.pass_cb, 0);
    }
}

scissor :: (x0: s64, y0: s64, x1: s64, y1: s64) {
    n := cast(s32) hw.scale;
    r := D3D11_RECT.{cast(s32) x0 * n, cast(s32) y0 * n, cast(s32) (x1 + 1) * n, cast(s32) (y1 + 1) * n};
    ID3D11DeviceContext_RSSetScissorRects(ctx, 1, *r);
}

// Replay the frame's record into the high-resolution target.
hw_render :: () {
    h := *hw;
    f := *h.frame;
    box := D3D11_BOX.{0, 0, 0, VRAM_W, VRAM_H, 1};
    ID3D11DeviceContext_UpdateSubresource(ctx, h.vram_tex, 0, *box, f.vram.data, VRAM_W * 2, 0);

    // Vertices for every drawing operation, in order.
    Range :: struct { first, count: s64; semi: bool; mode: s64; }
    ranges := NewArray(f.prims.count, Range,, temp);
    array_reset_keeping_memory(*h.verts);
    for * p, k: f.prims {
        first := h.verts.count;
        if p.op == {
          case .PRIM;
            ranges[k].semi, ranges[k].mode = decode_prim(p, *h.verts);
          case .FILL;
            c := p.words[4];
            quad_verts(*h.verts, p.words[0], p.words[1], p.words[2], p.words[3], c, 0, false);
          case .LOAD;
            quad_verts(*h.verts, p.words[0], p.words[1], p.words[2], p.words[3], 0, 0, true);
        }
        ranges[k].first = first;
        ranges[k].count = h.verts.count - first;
    }
    if h.verts.count > h.vb_capacity {
        release(*h.vb);
        h.vb_capacity = max(h.verts.count * 2, 4096);
        bd: D3D11_BUFFER_DESC;
        bd.ByteWidth = cast(u32) (h.vb_capacity * size_of(Hw_Vertex));
        bd.Usage = .DYNAMIC; bd.BindFlags = .VERTEX_BUFFER; bd.CPUAccessFlags = .WRITE;
        if !ok(ID3D11Device_CreateBuffer(device, *bd, null, *h.vb), "CreateBuffer(vertices)")  return;
    }
    if h.verts.count {
        mapped: D3D11_MAPPED_SUBRESOURCE;
        if FAILED(ID3D11DeviceContext_Map(ctx, h.vb, 0, .WRITE_DISCARD, 0, *mapped))  return;
        memcpy(mapped.pData, h.verts.data, h.verts.count * size_of(Hw_Vertex));
        ID3D11DeviceContext_Unmap(ctx, h.vb, 0);
    }

    n := cast(float32) h.scale;
    vp := D3D11_VIEWPORT.{0, 0, VRAM_W * n, VRAM_H * n, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, h.raster);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *h.target_rtv, null);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, h.layout);
    stride: u32 = size_of(Hw_Vertex); offset: u32 = 0;
    ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 1, *h.vb, *stride, *offset);
    ID3D11DeviceContext_VSSetShader(ctx, h.vs, null, 0);
    ID3D11DeviceContext_PSSetShader(ctx, h.ps, null, 0);
    ID3D11DeviceContext_PSSetConstantBuffers(ctx, 0, 1, *h.pass_cb);
    srvs := (*ID3D11ShaderResourceView).[h.vram_srv, h.load_srv];
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, srvs.data);

    current_pass: u32 = 0xFFFF;
    pass :: (kind: u32) #expand { if current_pass != kind { set_pass(kind); current_pass = kind; } }
    for * p, k: f.prims {
        r := ranges[k];
        if p.op == {
          case .PRIM;
            if !r.count  continue;
            scissor(p.area_tl & 0x3FF, (p.area_tl >> 10) & 0x1FF, p.area_br & 0x3FF, (p.area_br >> 10) & 0x1FF);
            ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
            pass(0);
            ID3D11DeviceContext_Draw(ctx, cast(u32) r.count, cast(u32) r.first);
            if r.semi {
                factor := ifx r.mode == 3 then float32.[0.25, 0.25, 0.25, 1] else float32.[0.5, 0.5, 0.5, 1];
                ID3D11DeviceContext_OMSetBlendState(ctx, h.blend[r.mode], *factor, 0xFFFF_FFFF);
                pass(1);
                ID3D11DeviceContext_Draw(ctx, cast(u32) r.count, cast(u32) r.first);
            }
          case .FILL;
            scissor(0, 0, VRAM_W - 1, VRAM_H - 1);
            ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
            pass(0);
            ID3D11DeviceContext_Draw(ctx, cast(u32) r.count, cast(u32) r.first);
          case .LOAD;
            x, y, w, ht := p.words[0], p.words[1], p.words[2], p.words[3];
            // The loaded pixels into the load texture (wrapping at VRAM's edges
            // is rare; the rectangle is clipped to it).
            cw := min(w, VRAM_W - x); ch := min(ht, VRAM_H - y);
            if cw && ch {
                // Unbind the load texture while updating it.
                none: *ID3D11ShaderResourceView;
                lb := D3D11_BOX.{x, y, 0, x + cw, y + ch, 1};
                ID3D11DeviceContext_UpdateSubresource(ctx, h.load_tex, 0, *lb, f.load_data.data + p.data_offset, w * 2, 0);
                scissor(0, 0, VRAM_W - 1, VRAM_H - 1);
                ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
                pass(2);
                ID3D11DeviceContext_Draw(ctx, cast(u32) r.count, cast(u32) r.first);
            }
          case .COPY;
            s := cast(u32) h.scale;
            sx, sy, dx, dy, w, ht := p.words[0], p.words[1], p.words[2], p.words[3], p.words[4], p.words[5];
            w = min(w, VRAM_W - max(sx, dx)); ht = min(ht, VRAM_H - max(sy, dy));
            if w && ht {
                sb := D3D11_BOX.{sx * s, sy * s, 0, (sx + w) * s, (sy + ht) * s, 1};
                ID3D11DeviceContext_CopySubresourceRegion(ctx, h.scratch, 0, sx * s, sy * s, 0, h.target, 0, *sb);
                ID3D11DeviceContext_CopySubresourceRegion(ctx, h.target, 0, dx * s, dy * s, 0, h.scratch, 0, *sb);
            }
        }
    }
    none: [2] *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, none.data);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    null_rtv: *ID3D11RenderTargetView;
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *null_rtv, null);
}

// The CRT display (crt.hlsl; docs/native-port.md "CRT display"): a chain of
// full-target passes over the shown picture, then the screen pass into the
// back buffer. It only reads the frame: Authentic stays pixel-exact.
CRT_VS_BYTECODE :: #run read_gen_file("crt_vs.cso");
CRT_PS_SOURCE   :: #run read_gen_file("crt_source_ps.cso");
CRT_PS_SIGNAL   :: #run read_gen_file("crt_signal_ps.cso");
CRT_PS_ENCODE   :: #run read_gen_file("crt_encode_ps.cso");
CRT_PS_DECODE   :: #run read_gen_file("crt_decode_ps.cso");
CRT_PS_PHOSPHOR :: #run read_gen_file("crt_phosphor_ps.cso");
CRT_PS_BLUR_H   :: #run read_gen_file("crt_blur_h_ps.cso");
CRT_PS_BLUR_V   :: #run read_gen_file("crt_blur_v_ps.cso");
CRT_PS_HLINE    :: #run read_gen_file("crt_hline_ps.cso");
CRT_PS_SCREEN   :: #run read_gen_file("crt_screen_ps.cso");
CRT_PS :: string.[CRT_PS_SOURCE, CRT_PS_SIGNAL, CRT_PS_ENCODE, CRT_PS_DECODE, CRT_PS_PHOSPHOR, CRT_PS_BLUR_H, CRT_PS_BLUR_V, CRT_PS_HLINE, CRT_PS_SCREEN];
Crt_Pass :: enum s64 { SOURCE; SIGNAL; ENCODE; DECODE; PHOSPHOR; BLUR_H; BLUR_V; HLINE; SCREEN; }

Crt_Signal :: enum s32 { RGB; SVIDEO; COMPOSITE; }
Crt_Mask :: enum s32 { NONE; GRILLE; SLOT; }

// A look: one TV, its connection and its tube.
Crt_Look :: struct {
    signal:        Crt_Signal;
    luma_us:       float;      // the signal's bandwidth: Gaussian sigmas in microseconds
    chroma_us:     float;
    spot:          float;      // the beam spot's horizontal sigma, console pixels
    beam_dark:     float;      // the scanline beam's sigma in lines, for black and for white
    beam_bright:   float;
    energy:        float;
    glow_px:       float;      // the glass's glow: sigma (console pixels), before and after the mask
    halation:      float;
    bloom:         float;
    persistence:   float;      // the phosphors' light left after a frame
    mask:          Crt_Mask;
    mask_strength: float;
    mask_comp:     float;      // how much of the mask's darkening is made up
    curvature:     [2] float;
    overscan:      float;      // the part of the picture the TV's bezel hides
    corner:        float;
    vignette:      float;
    whole_lines:   bool;       // the picture's height a whole number of output pixels per line
}

CRT_LOOKS :: Crt_Look.[
    .{},   // off
    // A Sony Trinitron (Kirara Basso) on S-Video (S端子): aperture grille,
    // curved horizontally only.
    .{signal = .SVIDEO, luma_us = 0.05, chroma_us = 0.18, spot = 0.45, beam_dark = 0.22, beam_bright = 0.36, energy = 1,
      glow_px = 1.6, halation = 0.05, bloom = 0.10, persistence = 0.04, mask = .GRILLE, mask_strength = 0.45, mask_comp = 0.75,
      curvature = .[0, 0.035], overscan = 0.04, corner = 0.02, vignette = 0.12},
    // A living-room set on composite: slot mask, a curved tube, dot crawl.
    .{signal = .COMPOSITE, luma_us = 0.06, chroma_us = 0.25, spot = 0.5, beam_dark = 0.24, beam_bright = 0.40, energy = 1,
      glow_px = 2, halation = 0.08, bloom = 0.12, persistence = 0.06, mask = .SLOT, mask_strength = 0.45, mask_comp = 0.75,
      curvature = .[0.03, 0.045], overscan = 0.05, corner = 0.03, vignette = 0.2},
    // A Sony PVM on RGB: sharp, flat, the strongest scanlines.
    .{signal = .RGB, luma_us = 0.03, chroma_us = 0.03, spot = 0.38, beam_dark = 0.17, beam_bright = 0.30, energy = 1,
      glow_px = 1.2, halation = 0.02, bloom = 0.08, persistence = 0.02, mask = .GRILLE, mask_strength = 0.55, mask_comp = 0.8,
      overscan = 0, corner = 0.005, vignette = 0, whole_lines = true},
];

Crt_Constants :: struct {   // crt.hlsl's cbuffer Crt
    src, grid, signal, beam, glow, mask, geom, view, color_r, color_g, color_b, misc: [4] float32;
}

Crt_Target :: struct {
    tex: *ID3D11Texture2D;
    srv: *ID3D11ShaderResourceView;
    rtv: *ID3D11RenderTargetView;
    w, h: s64;
}

Crt :: struct {
    ready:   bool;
    vs:      *ID3D11VertexShader;
    ps:      [CRT_PS.count] *ID3D11PixelShader;
    sampler: *ID3D11SamplerState;
    cb:      *ID3D11Buffer;
    color:   [9] float;          // the tube's RGB to linear sRGB
    source, comp, sig, glow_a, glow_b, hline: Crt_Target;
    lin:     [2] Crt_Target;     // linear light, this frame and the last (afterglow)
    cur:     s64;
    key:     u64;                // the source frame the signal passes hold
    look:    Crt_Preset;
    parity:  u32;                // the subcarrier's phase flips each frame
    frames:  u32;
}
crt: Crt;

crt_init :: () -> bool {
    c := *crt;
    if !ok(ID3D11Device_CreateVertexShader(device, CRT_VS_BYTECODE.data, xx CRT_VS_BYTECODE.count, null, *c.vs), "CreateVertexShader(crt)")  return false;
    for CRT_PS  if !ok(ID3D11Device_CreatePixelShader(device, it.data, xx it.count, null, *c.ps[it_index]), "CreatePixelShader(crt)")  return false;
    sd: D3D11_SAMPLER_DESC;
    sd.Filter = .MIN_MAG_MIP_LINEAR;
    sd.AddressU = .BORDER; sd.AddressV = .BORDER; sd.AddressW = .BORDER;   // black outside the picture
    sd.MaxLOD = 1000;
    if !ok(ID3D11Device_CreateSamplerState(device, *sd, *c.sampler), "CreateSamplerState(crt)")  return false;
    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Crt_Constants);
    cb.Usage = .DYNAMIC; cb.BindFlags = .CONSTANT_BUFFER; cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(device, *cb, null, *c.cb), "CreateBuffer(crt)")  return false;
    c.color = crt_color_matrix();
    c.ready = true;
    return true;
}

// The tube's phosphors (SMPTE C, close to the P22 of Japanese sets) with its
// 9300K white (NTSC-J), as linear sRGB. White is shown as the TV showed it,
// bluish, not adapted to 6500K; the brightest channel of white is 1.
crt_color_matrix :: () -> [9] float {
    XY :: float.[0.630, 0.340, 0.310, 0.595, 0.155, 0.070];
    WHITE_X :: 0.2831;
    WHITE_Y :: 0.2971;
    XYZ_TO_SRGB :: float.[3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252];
    p: [9] float;   // columns: each primary's XYZ with Y = 1
    for i: 0..2 {
        x := XY[i * 2]; y := XY[i * 2 + 1];
        p[i] = x / y; p[3 + i] = 1; p[6 + i] = (1 - x - y) / y;
    }
    w := float.[WHITE_X / WHITE_Y, 1, (1 - WHITE_X - WHITE_Y) / WHITE_Y];
    inv := invert3(p);
    for col: 0..2 {
        s := inv[col * 3] * w[0] + inv[col * 3 + 1] * w[1] + inv[col * 3 + 2] * w[2];
        for row: 0..2  p[row * 3 + col] *= s;
    }
    m: [9] float;
    for row: 0..2 {
        for col: 0..2 {
            v: float;
            for k: 0..2  v += XYZ_TO_SRGB[row * 3 + k] * p[k * 3 + col];
            m[row * 3 + col] = v;
        }
    }
    top: float = 0;
    for row: 0..2  top = max(top, m[row * 3] + m[row * 3 + 1] + m[row * 3 + 2]);
    for * m  it.* /= top;
    return m;
}

invert3 :: (a: [9] float) -> [9] float {
    det := a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6]);
    r: [9] float;
    r[0] = (a[4] * a[8] - a[5] * a[7]) / det; r[1] = (a[2] * a[7] - a[1] * a[8]) / det; r[2] = (a[1] * a[5] - a[2] * a[4]) / det;
    r[3] = (a[5] * a[6] - a[3] * a[8]) / det; r[4] = (a[0] * a[8] - a[2] * a[6]) / det; r[5] = (a[2] * a[3] - a[0] * a[5]) / det;
    r[6] = (a[3] * a[7] - a[4] * a[6]) / det; r[7] = (a[1] * a[6] - a[0] * a[7]) / det; r[8] = (a[0] * a[4] - a[1] * a[3]) / det;
    return r;
}

f4 :: (a: float, b: float, c: float, d: float) -> [4] float32 {
    r: [4] float32 = ---;
    r[0] = a; r[1] = b; r[2] = c; r[3] = d;
    return r;
}

// Make t a w x h float target (cleared) unless it already is; changed: new.
crt_target :: (t: *Crt_Target, w: s64, h: s64) -> ok: bool, changed: bool {
    if t.tex && t.w == w && t.h == h  return true, false;
    release(*t.rtv); release(*t.srv); release(*t.tex);
    t.w, t.h = w, h;
    if !make_texture(w, h, .R16G16B16A16_FLOAT, .RENDER_TARGET | .SHADER_RESOURCE, *t.tex, *t.srv, *t.rtv) {
        release(*t.rtv); release(*t.srv); release(*t.tex);
        return false, true;
    }
    black := float32.[0, 0, 0, 0];
    ID3D11DeviceContext_ClearRenderTargetView(ctx, t.rtv, *black);
    return true, true;
}

crt_draw :: (pass: Crt_Pass, a: *ID3D11ShaderResourceView, b: *ID3D11ShaderResourceView = null) {
    ID3D11DeviceContext_PSSetShader(ctx, crt.ps[cast(s64) pass], null, 0);
    srvs := (*ID3D11ShaderResourceView).[a, b];
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, srvs.data);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    none: [2] *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 2, none.data);
}

crt_pass :: (pass: Crt_Pass, t: *Crt_Target, a: *ID3D11ShaderResourceView, b: *ID3D11ShaderResourceView = null) {
    vp := D3D11_VIEWPORT.{0, 0, cast(float32) t.w, cast(float32) t.h, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *t.rtv, null);   // before binding the inputs
    crt_draw(pass, a, b);
}

// The video mode's width as the TV sees it (capture_display's rule).
mode_width :: (w: s64) -> s64 {
    return ifx w <= 280 then 256 else ifx w <= 352 then 320 else ifx w <= 400 then 368 else ifx w <= 560 then 512 else 640;
}

// Draw the picture through the CRT into the back buffer. The source: a
// w x h console picture at (origin) in view, n texels per console pixel;
// key names the source frame (the signal passes run once per frame).
crt_present :: (view: *ID3D11ShaderResourceView, w: s64, h: s64, origin_x: s64, origin_y: s64, n: s64, mode_w: s64, key: u64) {
    c := *crt;
    look := CRT_LOOKS[cast(s64) crt_preset];
    composite := look.signal == .COMPOSITE;
    sig_w := ifx composite then w * 4 else w;

    // The 4:3 picture, letterboxed; for whole_lines a whole number of
    // output pixels per line (even scanlines).
    ww := cast(float) game_window.width; wh := cast(float) game_window.height;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    if look.whole_lines && vh >= cast(float) (2 * h) { vh = cast(float) ((cast(s64) vh / h) * h); vw = vh * 4 / 3; }
    vwi := cast(s64) vw; vhi := cast(s64) vh;
    if vwi <= 0 || vhi <= 0  return;

    all_ok := true;
    changed := false;
    fit :: (t: *Crt_Target, tw: s64, th: s64, all_ok: *bool, changed: *bool) {
        good, new := crt_target(t, tw, th);
        if !good  all_ok.* = false;
        if new  changed.* = true;
    }
    fit(*c.source, w, h, *all_ok, *changed);
    if composite  fit(*c.comp, sig_w, h, *all_ok, *changed);
    fit(*c.sig, sig_w, h, *all_ok, *changed);
    fit(*c.lin[0], sig_w, h, *all_ok, *changed);
    fit(*c.lin[1], sig_w, h, *all_ok, *changed);
    fit(*c.glow_a, w, h, *all_ok, *changed);
    fit(*c.glow_b, w, h, *all_ok, *changed);
    good := crt_target(*c.hline, vwi, h);
    if !all_ok || !good  return;

    div := cast(float) ifx mode_w <= 256 then 10 else ifx mode_w <= 320 then 8 else ifx mode_w <= 368 then 7 else ifx mode_w <= 512 then 5 else 4;
    mhz := 53.693175 / div;    // the GPU's dot clock (psx-spx "GPU Video Clock")
    run_signal := key != c.key || crt_preset != c.look || changed;
    if key != c.key  c.parity ^= 1;
    lines: float = ifx h > 256 then 2.0 else 1.0;   // 480 lines are interlaced fields of 240-line beams
    mask_kind: float = 0;
    if look.mask != .NONE && vh >= 900 {        // no mask below that: it would alias
        fine := vh < 1700;                      // two-pixel triads below 4K
        if look.mask == .GRILLE  mask_kind = ifx fine then 2.0 else 1.0;
        else mask_kind = ifx fine then 4.0 else 3.0;
    }
    curv_x, curv_y: float;
    if crt_curvature { curv_x = look.curvature[0]; curv_y = look.curvature[1]; }

    k: Crt_Constants;
    k.src     = f4(xx origin_x, xx origin_y, xx n, xx c.parity);
    k.grid    = f4(xx w, xx h, xx sig_w, xx (sig_w / w));
    k.signal  = f4(15 / div, look.luma_us * mhz, look.chroma_us * mhz, 0);   // the subcarrier is 53.693175 MHz / 15
    k.beam    = f4(look.beam_dark * lines, look.beam_bright * lines, look.spot, look.energy);
    k.glow    = f4(look.glow_px, look.halation, look.bloom, look.persistence);
    k.mask    = f4(mask_kind, look.mask_strength, look.mask_comp, 0);
    k.geom    = f4(curv_x, curv_y, look.overscan, look.corner);
    k.view    = f4(vw, vh, look.vignette, 2.4);
    k.color_r = f4(c.color[0], c.color[1], c.color[2], 0);
    k.color_g = f4(c.color[3], c.color[4], c.color[5], 0);
    k.color_b = f4(c.color[6], c.color[7], c.color[8], 0);
    k.misc    = f4(xx (c.frames % 4096), 0, 0, 0);
    c.frames += 1;
    mapped: D3D11_MAPPED_SUBRESOURCE;
    if FAILED(ID3D11DeviceContext_Map(ctx, c.cb, 0, .WRITE_DISCARD, 0, *mapped))  return;
    memcpy(mapped.pData, *k, size_of(Crt_Constants));
    ID3D11DeviceContext_Unmap(ctx, c.cb, 0);

    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
    ID3D11DeviceContext_VSSetShader(ctx, c.vs, null, 0);
    ID3D11DeviceContext_PSSetConstantBuffers(ctx, 0, 1, *c.cb);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *c.sampler);

    if run_signal {
        if crt_preset != c.look {   // another TV: no afterglow from the last one
            black := float32.[0, 0, 0, 0];
            for c.lin  ID3D11DeviceContext_ClearRenderTargetView(ctx, it.rtv, *black);
        }
        crt_pass(.SOURCE, *c.source, view);
        if composite {
            crt_pass(.ENCODE, *c.comp, c.source.srv);
            crt_pass(.DECODE, *c.sig, c.comp.srv);
        } else {
            crt_pass(.SIGNAL, *c.sig, c.source.srv);
        }
        prev := c.cur;
        c.cur = 1 - c.cur;
        crt_pass(.PHOSPHOR, *c.lin[c.cur], c.sig.srv, c.lin[prev].srv);
        crt_pass(.BLUR_H, *c.glow_a, c.lin[c.cur].srv);
        crt_pass(.BLUR_V, *c.glow_b, c.glow_a.srv);
        c.key = key;
        c.look = crt_preset;
    }
    crt_pass(.HLINE, *c.hline, c.lin[c.cur].srv);
    vp := D3D11_VIEWPORT.{TopLeftX = cast(float32) ((cast(s64) ww - vwi) / 2), TopLeftY = cast(float32) ((cast(s64) wh - vhi) / 2),
                          Width = cast(float32) vwi, Height = cast(float32) vhi, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *rtv, null);
    crt_draw(.SCREEN, c.hline.srv, c.glow_b.srv);
}

// The frame through the CRT; false before the first frame.
crt_frame :: (use_hw: bool) -> bool {
    black := float32.[0, 0, 0, 1];
    if use_hw {
        d := hw.frame.disp;
        dw := cast(s64) ifx d.w > 0 then d.w else 320;
        dh := cast(s64) ifx d.h > 0 then d.h else 240;
        n := cast(s64) hw.scale;
        ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, *black);
        crt_present(hw.target_srv, dw, dh, d.x * n, d.y * n, n, mode_width(dw), (hw.serial << 8) | (cast(u64) n << 1) | 1);
        return true;
    }
    if frame_w <= 0 || frame_h <= 0  return false;
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, *black);
    crt_present(texture_view, frame_w, frame_h, 0, 0, 1, frame_w, shown_serial << 1);
    return true;
}

#scope_export

// CRT display presets (F4 cycles them, tkn play --crt NAME).
Crt_Preset :: enum s32 { OFF; TRINITRON; TV; PVM; }
CRT_PRESET_NAMES :: string.["off", "trinitron", "tv", "pvm"];
CRT_PRESET_TITLES :: string.["off", "Trinitron, S-Video", "Japanese TV, composite", "Sony PVM, RGB"];
crt_preset: Crt_Preset;
crt_curvature := true;    // Shift+F4

crt_preset_from_name :: (name: string) -> Crt_Preset, bool {
    for CRT_PRESET_NAMES  if it == name  return cast(Crt_Preset) it_index, true;
    return .OFF, false;
}

Hw_Frame :: struct {
    prims:      [..] Gpu_Prim;
    load_data:  [..] u16;
    vram:       [] u16;
    disp:       Rect16;
    display_on: bool;
    rgb24:      bool;
    serial:     u64;
}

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
    sd.Filter = .MIN_MAG_MIP_LINEAR;
    if !ok(ID3D11Device_CreateSamplerState(device, *sd, *linear_sampler), "CreateSamplerState")  return false;

    cb: D3D11_BUFFER_DESC;
    cb.ByteWidth = size_of(Present_Constants);
    cb.Usage = .DYNAMIC;
    cb.BindFlags = .CONSTANT_BUFFER;
    cb.CPUAccessFlags = .WRITE;
    if !ok(ID3D11Device_CreateBuffer(device, *cb, null, *constants), "CreateBuffer")  return false;
    copy = NewArray(FRAME_MAX_W * FRAME_MAX_H, u32);
    hw.frame.vram = NewArray(VRAM_W * VRAM_H, u16);
    if !hw_init()  return false;
    if !crt_init()  print("The CRT display is unavailable.\n");
    return true;
}

present_toggle_renderer :: () {
    runtime.screen.hw_requested = !runtime.screen.hw_requested;
    print("Renderer: %\n", ifx runtime.screen.hw_requested then tprint("D3D11 high resolution (%x)", hw.scale) else "Authentic");
}

present_next_scale :: () {
    scales :: s32.[2, 3, 4, 6, 8];
    next := scales[0];
    for scales  if it > hw.scale { next = it; break; }
    hw_set_scale(next);
    print("Resolution: %x\n", hw.scale);
}

present_next_crt :: () {
    crt_preset = cast(Crt_Preset) ((cast(s64) crt_preset + 1) % CRT_PRESET_NAMES.count);
    print("CRT: %\n", CRT_PRESET_TITLES[cast(s64) crt_preset]);
}

present_toggle_curvature :: () {
    crt_curvature = !crt_curvature;
    print("CRT curvature: %\n", ifx crt_curvature then "on" else "off");
}

// Draw the latest frame.
present_frame :: () {
    if game_window.resized {
        game_window.resized = false;
        release(*rtv);
        if game_window.width > 0 && game_window.height > 0 {
            IDXGISwapChain_ResizeBuffers(swap_chain, 0, cast(u32) game_window.width, cast(u32) game_window.height, .UNKNOWN, 0);
            create_target();
        }
    }
    if !rtv  return;

    s := *runtime.screen;
    use_hw := false;
    lock(*s.lock);
    if s.hw_requested && s.hw.serial && s.hw.serial != hw.serial {
        // Take the game thread's latest record.
        hw.serial = s.hw.serial;
        f := *hw.frame;
        array_reset_keeping_memory(*f.prims);
        array_add(*f.prims, ..s.hw.prims);
        array_reset_keeping_memory(*f.load_data);
        array_add(*f.load_data, ..s.hw.load_data);
        memcpy(f.vram.data, s.hw.vram.data, VRAM_W * VRAM_H * 2);
        f.disp = s.hw.disp; f.display_on = s.hw.display_on; f.rgb24 = s.hw.rgb24;
        hw.ready = true;
        unlock(*s.lock);
        hw_render();
        lock(*s.lock);
    }
    use_hw = s.hw_requested && hw.ready && !hw.frame.rgb24;   // 24-bit (movies): the Authentic frame
    fresh := s.latest.serial != shown_serial;
    if fresh {
        shown_serial = s.latest.serial;
        frame_w = s.latest.w; frame_h = s.latest.h;
        memcpy(copy.data, s.latest.pixels.data, FRAME_MAX_W * frame_h * 4);
    }
    unlock(*s.lock);

    mapped: D3D11_MAPPED_SUBRESOURCE;
    if fresh && !use_hw {
        if SUCCEEDED(ID3D11DeviceContext_Map(ctx, texture, 0, .WRITE_DISCARD, 0, *mapped)) {
            for y: 0..cast(s64) frame_h - 1  memcpy(cast(*u8) mapped.pData + y * cast(s64) mapped.RowPitch, copy.data + y * FRAME_MAX_W, cast(s64) frame_w * 4);
            ID3D11DeviceContext_Unmap(ctx, texture, 0);
        }
    }
    if crt_preset != .OFF && crt.ready && crt_frame(use_hw) {
        IDXGISwapChain_Present(swap_chain, 1, 0);
        return;
    }
    c: Present_Constants;
    if use_hw {
        d := hw.frame.disp;
        dw := ifx d.w > 0 then d.w else 320; dh := ifx d.h > 0 then d.h else 240;
        c.uv_offset = .[cast(float32) d.x / VRAM_W, cast(float32) d.y / VRAM_H];
        c.uv_scale = .[cast(float32) dw / VRAM_W, cast(float32) dh / VRAM_H];
    } else {
        c.uv_scale = .[cast(float32) frame_w / FRAME_MAX_W, cast(float32) frame_h / FRAME_MAX_H];
    }
    if SUCCEEDED(ID3D11DeviceContext_Map(ctx, constants, 0, .WRITE_DISCARD, 0, *mapped)) {
        memcpy(mapped.pData, *c, size_of(Present_Constants));
        ID3D11DeviceContext_Unmap(ctx, constants, 0);
    }

    black := float32.[0, 0, 0, 1];
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, *black);
    ww := cast(float32) game_window.width; wh := cast(float32) game_window.height;
    vw := ww; vh := ww * 3 / 4;
    if vh > wh { vh = wh; vw = wh * 4 / 3; }
    vp := D3D11_VIEWPORT.{TopLeftX = (ww - vw) / 2, TopLeftY = (wh - vh) / 2, Width = vw, Height = vh, MinDepth = 0, MaxDepth = 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, *vp);
    ID3D11DeviceContext_RSSetState(ctx, null);
    ID3D11DeviceContext_OMSetBlendState(ctx, null, null, 0xFFFF_FFFF);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, *rtv, null);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, .TRIANGLELIST);
    ID3D11DeviceContext_IASetInputLayout(ctx, null);
    ID3D11DeviceContext_VSSetShader(ctx, vs, null, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, null, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, *constants);
    view := ifx use_hw then hw.target_srv else texture_view;
    sampler := ifx use_hw then linear_sampler else point_sampler;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *view);
    ID3D11DeviceContext_PSSetSamplers(ctx, 0, 1, *sampler);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    none: *ID3D11ShaderResourceView;
    ID3D11DeviceContext_PSSetShaderResources(ctx, 0, 1, *none);
    IDXGISwapChain_Present(swap_chain, 1, 0);
}
