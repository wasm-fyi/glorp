module main;

import sfnt;
import glyf;
import font_data;

font_data::SfntBuilder g_builder;
glyf::GlyphOutline g_outline;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong hash_f32(ulong h, float v) {
    long q = (long)(v * 4096.0f + (v >= 0.0f ? 0.5f : -0.5f));
    return fnv1a64_u64(h, (ulong)q);
}

fn float fsqrt_approx(float x) {
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 10; i++) {
        g = 0.5f * (g + x / g);
    }
    return g;
}

fn ulong flatten_and_hash_outline(ulong h, glyf::GlyphOutline* ol) {
    const uint SUB_STEPS = 8;
    float cur_x = 0.0f;
    float cur_y = 0.0f;
    float total_len = 0.0f;
    float signed_area = 0.0f;

    h = fnv1a64_u64(h, (ulong)ol.seg_count);
    h = fnv1a64_u64(h, (ulong)ol.contour_count);
    h = fnv1a64_u64(h, (ulong)ol.point_count);
    h = fnv1a64_u64(h, (ulong)ol.implied_midpoints);
    h = fnv1a64_u64(h, (ulong)ol.component_count);

    for (uint i = 0; i < ol.seg_count; i++) {
        glyf::OutlineSeg s = ol.segs[i];
        h = fnv1a64_u64(h, (ulong)s.op);
        h = hash_f32(h, s.x);
        h = hash_f32(h, s.y);

        if (s.op == glyf::SegOp.MOVE_TO) {
            cur_x = s.x;
            cur_y = s.y;
        } else if (s.op == glyf::SegOp.LINE_TO) {
            float dx = s.x - cur_x;
            float dy = s.y - cur_y;
            total_len += fsqrt_approx(dx * dx + dy * dy);
            signed_area += 0.5f * (cur_x * s.y - s.x * cur_y);
            cur_x = s.x;
            cur_y = s.y;
        } else {
            // QUAD_TO: flatten into quadratic Bezier steps
            h = hash_f32(h, s.cx);
            h = hash_f32(h, s.cy);
            float p0x = cur_x;
            float p0y = cur_y;
            float px = p0x;
            float py = p0y;
            for (uint st = 1; st <= SUB_STEPS; st++) {
                float t = (float)st / (float)SUB_STEPS;
                float u = 1.0f - t;
                float nx = u * u * p0x + 2.0f * u * t * s.cx + t * t * s.x;
                float ny = u * u * p0y + 2.0f * u * t * s.cy + t * t * s.y;
                float dx = nx - px;
                float dy = ny - py;
                total_len += fsqrt_approx(dx * dx + dy * dy);
                signed_area += 0.5f * (px * ny - nx * py);
                h = hash_f32(h, nx);
                h = hash_f32(h, ny);
                px = nx;
                py = ny;
            }
            cur_x = s.x;
            cur_y = s.y;
        }
    }

    h = hash_f32(h, total_len);
    h = hash_f32(h, signed_area);
    return h;
}

fn ulong verify_kat() {
    uint size_short = font_data::build_synthetic_sfnt(&g_builder, false);
    sfnt::SfntFont font_short;
    if (!sfnt::parse_sfnt(&g_builder.buf[0], size_short, &font_short)) return 0xDEAD0001;
    if (font_short.units_per_em != 1000 || font_short.num_glyphs != 8) return 0xDEAD0002;
    if (font_short.index_to_loc_format != 0) return 0xDEAD0003;

    // Glyph 1 (space) must be empty
    if (!glyf::load_glyph_outline(&font_short, 1, &g_outline)) return 0xDEAD0004;
    if (!g_outline.empty || g_outline.seg_count != 0) return 0xDEAD0005;

    // Glyph 3 (oval with 16 off-curve points across 2 contours) must emit >= 16 implied midpoints
    if (!glyf::load_glyph_outline(&font_short, 3, &g_outline)) return 0xDEAD0006;
    if (g_outline.contour_count != 2 || g_outline.implied_midpoints < 16) return 0xDEAD0007;

    // Glyph 5 (composite of glyph 3 + glyph 2)
    if (!glyf::load_glyph_outline(&font_short, 5, &g_outline)) return 0xDEAD0008;
    if (g_outline.component_count != 2 || g_outline.contour_count != 3) return 0xDEAD0009;

    // Glyph 7 (tail hmtx lsb): advance_width == 650 (inherited from glyph 5), lsb == 80
    sfnt::HMetric hm7 = sfnt::get_hmetric(&font_short, 7);
    if (hm7.advance_width != 650 || hm7.lsb != 80) return 0xDEAD000A;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    ulong h = 14695981039346656037;

    // Parse and decode all 8 glyphs in both short-loca (format 0) and long-loca (format 1) SFNT builds
    for (uint pass = 0; pass < 4; pass++) {
        bool long_loca = (pass & 1) != 0;
        uint font_size = font_data::build_synthetic_sfnt(&g_builder, long_loca);
        sfnt::SfntFont font;
        if (!sfnt::parse_sfnt(&g_builder.buf[0], font_size, &font)) return 0xDEAD0010;

        h = fnv1a64_u64(h, (ulong)font.units_per_em);
        h = fnv1a64_u64(h, (ulong)font.ascent);
        h = fnv1a64_u64(h, (ulong)(uint)font.descent);

        for (ushort gid = 0; gid < font.num_glyphs; gid++) {
            sfnt::HMetric hm = sfnt::get_hmetric(&font, gid);
            h = fnv1a64_u64(h, (ulong)hm.advance_width);
            h = fnv1a64_u64(h, (ulong)(uint)(int)hm.lsb);

            if (!glyf::load_glyph_outline(&font, gid, &g_outline)) {
                return 0xDEAD0020 + (ulong)gid;
            }
            h = flatten_and_hash_outline(h, &g_outline);
        }
    }

    return h;
}
