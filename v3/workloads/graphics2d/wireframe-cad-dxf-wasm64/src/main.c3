module main;

import cad_math;
import dxf_parser;
import blueprint_raster;
import dxf_sample;

dxf_parser::DxfDocument g_doc;
blueprint_raster::BlueprintCanvas g_canvas;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong hash_f64(ulong h, double v) {
    long q = (long)(v * 4096.0 + (v >= 0.0 ? 0.5 : -0.5));
    return fnv1a64_u64(h, (ulong)q);
}

fn ulong verify_dxf_kat() {
    // 1. Bulge = 1.0 semicircle test: (0,0) -> (100,0) => center (50,0), radius 50
    String bulge_dxf =
        "0\nSECTION\n2\nENTITIES\n"
        "0\nLWPOLYLINE\n8\n0\n90\n2\n70\n0\n"
        "10\n0.0\n20\n0.0\n42\n1.0\n"
        "10\n100.0\n20\n0.0\n42\n0.0\n"
        "0\nENDSEC\n0\nEOF\n";

    if (!dxf_parser::parse_dxf(bulge_dxf.ptr, (uint)bulge_dxf.len, &g_doc)) return 0xDEAD0001;
    dxf_parser::expand_render_list(&g_doc);
    if (g_doc.prim_count != 1) return 0xDEAD0002;
    dxf_parser::RenderPrim arc = g_doc.prims[0];
    if (arc.kind != dxf_parser::PrimKind.PRIM_ARC) return 0xDEAD0003;
    if (cad_math::dabs(arc.x0 - 50.0) > 1e-4 || cad_math::dabs(arc.y0) > 1e-4) return 0xDEAD0004;
    if (cad_math::dabs(arc.radius - 50.0) > 1e-4) return 0xDEAD0005;

    // 2. Full blueprint parse & block expansion counts
    String sample = dxf_sample::SAMPLE_DXF_R12;
    if (!dxf_parser::parse_dxf(sample.ptr, (uint)sample.len, &g_doc)) return 0xDEAD0006;
    if (g_doc.layer_count < 5 || g_doc.block_count != 2) return 0xDEAD0007;
    dxf_parser::expand_render_list(&g_doc);
    if (g_doc.prim_count < 36) return 0xDEAD0008;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_dxf_kat();
    if (err != 0) return err;

    ulong h = 14695981039346656037;
    String sample = dxf_sample::SAMPLE_DXF_R12;

    for (uint pass = 0; pass < 6; pass++) {
        if (!dxf_parser::parse_dxf(sample.ptr, (uint)sample.len, &g_doc)) {
            return 0xDEAD0010;
        }
        dxf_parser::expand_render_list(&g_doc);
        blueprint_raster::rasterize_document(&g_doc, &g_canvas);

        h = fnv1a64_u64(h, (ulong)g_doc.layer_count);
        h = fnv1a64_u64(h, (ulong)g_doc.block_count);
        h = fnv1a64_u64(h, (ulong)g_doc.entity_count);
        h = fnv1a64_u64(h, (ulong)g_doc.prim_count);
        h = fnv1a64_u64(h, (ulong)g_canvas.drawn_pixels);

        h = hash_f64(h, g_doc.ext_min_x);
        h = hash_f64(h, g_doc.ext_min_y);
        h = hash_f64(h, g_doc.ext_max_x);
        h = hash_f64(h, g_doc.ext_max_y);

        for (uint i = 0; i < g_doc.prim_count; i++) {
            dxf_parser::RenderPrim p = g_doc.prims[i];
            h = fnv1a64_u64(h, (ulong)p.kind);
            h = fnv1a64_u64(h, (ulong)(uint)p.color_aci);
            h = hash_f64(h, p.x0);
            h = hash_f64(h, p.y0);
            h = hash_f64(h, p.x1);
            h = hash_f64(h, p.y1);
            h = hash_f64(h, p.radius);
            h = hash_f64(h, p.a0);
            h = hash_f64(h, p.a1);
        }

        // Hash rasterized blueprint framebuffer
        uint total_px = (uint)(blueprint_raster::BP_W * blueprint_raster::BP_H);
        for (uint idx = 0; idx < total_px; idx += 4) {
            ulong w = ((ulong)g_canvas.pixels[idx]) |
                      ((ulong)g_canvas.pixels[idx + 1] << 8) |
                      ((ulong)g_canvas.pixels[idx + 2] << 16) |
                      ((ulong)g_canvas.pixels[idx + 3] << 24);
            h = fnv1a64_u64(h, w);
        }
    }

    return h;
}
