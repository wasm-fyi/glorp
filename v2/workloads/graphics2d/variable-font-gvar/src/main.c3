module main;

import ot_reader;
import fvar_avar;
import glyf;
import gvar_iup;
import font_corpus;

font_corpus::FontBlob g_font;

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    return h;
}

fn ulong hash_morphed_glyph(ulong h, glyf::GlyphOutline* g) {
    h = mix64(h, (ulong)g.num_contours);
    h = mix64(h, (ulong)g.num_points);
    h = mix64(h, (ulong)g.advance_width);

    if (g.num_points <= 0) return h;

    float min_x = g.pts[0].x;
    float max_x = g.pts[0].x;
    float min_y = g.pts[0].y;
    float max_y = g.pts[0].y;

    for (int i = 0; i < g.num_points; i++) {
        float x = g.pts[i].x;
        float y = g.pts[i].y;
        if (x < min_x) min_x = x;
        if (x > max_x) max_x = x;
        if (y < min_y) min_y = y;
        if (y > max_y) max_y = y;
        h = mix64(h, (ulong)(long)ot_reader::round_i32(x * 16.0f));
        h = mix64(h, (ulong)(long)ot_reader::round_i32(y * 16.0f));
    }

    // Compute signed contour area via shoelace formula
    double area2 = 0.0;
    int c_start = 0;
    for (int c = 0; c < g.num_contours; c++) {
        int c_end = (int)g.end_pts[c];
        int len = c_end - c_start + 1;
        for (int k = 0; k < len; k++) {
            int p0 = c_start + k;
            int p1 = c_start + ((k + 1) % len);
            area2 += (double)g.pts[p0].x * (double)g.pts[p1].y - (double)g.pts[p1].x * (double)g.pts[p0].y;
        }
        c_start = c_end + 1;
    }

    h = mix64(h, (ulong)(long)ot_reader::round_i32(min_x * 4.0f));
    h = mix64(h, (ulong)(long)ot_reader::round_i32(max_x * 4.0f));
    h = mix64(h, (ulong)(long)ot_reader::round_i32(min_y * 4.0f));
    h = mix64(h, (ulong)(long)ot_reader::round_i32(max_y * 4.0f));
    h = mix64(h, (ulong)(long)(area2 * 0.5));
    return h;
}

fn ulong benchmark() @export("benchmark") {
    font_corpus::build_variable_font(&g_font);

    fvar_avar::Designspace ds;
    if (!fvar_avar::parse_fvar_avar(&g_font.bytes[0], g_font.length, &ds)) return 1;

    glyf::FontMetrics fm;
    if (!glyf::parse_font_metrics(&g_font.bytes[0], g_font.length, &fm)) return 2;

    gvar_iup::GvarTable gv;
    if (!gvar_iup::parse_gvar_header(&g_font.bytes[0], g_font.length, &gv)) return 3;

    // 8 designspace coordinates (wght, wdth, slnt, opsz)
    float[4][8] instances = {
        { 400.0f, 100.0f,  0.0f,  14.0f }, // Regular default
        { 150.0f, 80.0f,   0.0f,  12.0f }, // Thin Condensed
        { 700.0f, 100.0f,  0.0f,  18.0f }, // Bold Text
        { 900.0f, 118.0f, -10.0f, 48.0f }, // Black Expanded Italic Display
        { 580.0f, 85.0f,  -6.0f,  36.0f }, // SemiBold SemiCondensed Slanted
        { 250.0f, 110.0f,  8.0f,  10.0f }, // Light Wide Backslant Caption
        { 820.0f, 75.0f,  -12.0f, 72.0f }, // ExtraBold Compressed Italic Poster
        { 650.0f, 100.0f,  0.0f,  32.0f }, // Intermediate Display
    };

    ulong h = 14695981039346656037;
    h = mix64(h, (ulong)g_font.length);
    h = mix64(h, (ulong)ds.axis_count);
    h = mix64(h, (ulong)fm.num_glyphs);

    float[fvar_avar::MAX_AXES] norm_coords;
    glyf::GlyphOutline glyph;

    for (int inst = 0; inst < 8; inst++) {
        fvar_avar::normalize_coords(&ds, &instances[inst][0], &norm_coords[0]);
        for (int a = 0; a < ds.axis_count; a++) {
            h = mix64(h, (ulong)(long)ot_reader::round_i32(norm_coords[a] * 16384.0f));
        }
        for (ushort gid = 0; gid < fm.num_glyphs; gid++) {
            if (!glyf::decode_glyph_outline(&fm, gid, &glyph, 0)) return 4;
            if (!gvar_iup::apply_gvar_morph(&gv, gid, &norm_coords[0], &glyph)) return 5;
            h = hash_morphed_glyph(h, &glyph);
        }
    }
    return h;
}
