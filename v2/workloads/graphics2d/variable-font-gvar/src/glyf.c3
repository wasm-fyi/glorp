module glyf;

import ot_reader;

const int MAX_POINTS = 128;
const int MAX_CONTOURS = 16;

// glyf simple flags
const char FLAG_ON_CURVE = 0x01;
const char FLAG_X_SHORT  = 0x02;
const char FLAG_Y_SHORT  = 0x04;
const char FLAG_REPEAT   = 0x08;
const char FLAG_X_SAME_OR_POS = 0x10;
const char FLAG_Y_SAME_OR_POS = 0x20;

// glyf composite flags
const ushort COMP_ARG_1_AND_2_WORDS = 0x0001;
const ushort COMP_ARGS_ARE_XY_VALUES = 0x0002;
const ushort COMP_WE_HAVE_A_SCALE = 0x0008;
const ushort COMP_MORE_COMPONENTS = 0x0020;
const ushort COMP_WE_HAVE_AN_X_AND_Y_SCALE = 0x0040;
const ushort COMP_WE_HAVE_A_TWO_BY_TWO = 0x0080;
const ushort COMP_USE_MY_METRICS = 0x0200;

struct GlyphPoint {
    float x;
    float y;
    char on_curve;
}

struct GlyphOutline {
    int num_contours;
    int num_points; // outline points (excluding 4 phantom points)
    int total_points; // num_points + 4 phantom points
    ushort[MAX_CONTOURS] end_pts;
    GlyphPoint[MAX_POINTS] pts;
    short x_min;
    short y_min;
    short x_max;
    short y_max;
    ushort advance_width;
    short lsb;
    bool is_composite;
}

struct FontMetrics {
    ushort num_glyphs;
    ushort num_h_metrics;
    short index_to_loc_format;
    short units_per_em;
    short ascender;
    short descender;
    ot_reader::ByteSpan hmtx;
    ot_reader::ByteSpan loca;
    ot_reader::ByteSpan glyf_span;
}

fn bool parse_font_metrics(char* font_data, uint font_len, FontMetrics* fm) {
    ot_reader::ByteSpan head;
    ot_reader::ByteSpan maxp;
    ot_reader::ByteSpan hhea;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_HEAD, &head)) return false;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_MAXP, &maxp)) return false;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_HHEA, &hhea)) return false;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_HMTX, &fm.hmtx)) return false;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_LOCA, &fm.loca)) return false;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_GLYF, &fm.glyf_span)) return false;

    if (head.len < 54 || maxp.len < 6 || hhea.len < 36) return false;
    fm.units_per_em = (short)ot_reader::read_u16(head.ptr, 18);
    fm.index_to_loc_format = ot_reader::read_i16(head.ptr, 50);
    fm.num_glyphs = ot_reader::read_u16(maxp.ptr, 4);
    fm.ascender = ot_reader::read_i16(hhea.ptr, 4);
    fm.descender = ot_reader::read_i16(hhea.ptr, 6);
    fm.num_h_metrics = ot_reader::read_u16(hhea.ptr, 34);
    return true;
}

fn void get_h_metrics(FontMetrics* fm, ushort gid, ushort* out_aw, short* out_lsb) {
    if (fm.num_h_metrics == 0) {
        *out_aw = 500;
        *out_lsb = 0;
        return;
    }
    if (gid < fm.num_h_metrics) {
        uint off = (uint)gid * 4;
        *out_aw = ot_reader::read_u16(fm.hmtx.ptr, off);
        *out_lsb = ot_reader::read_i16(fm.hmtx.ptr, off + 2);
    } else {
        uint last_aw_off = (uint)(fm.num_h_metrics - 1) * 4;
        *out_aw = ot_reader::read_u16(fm.hmtx.ptr, last_aw_off);
        uint lsb_off = (uint)fm.num_h_metrics * 4 + (uint)(gid - fm.num_h_metrics) * 2;
        if (lsb_off + 2 <= fm.hmtx.len) {
            *out_lsb = ot_reader::read_i16(fm.hmtx.ptr, lsb_off);
        } else {
            *out_lsb = 0;
        }
    }
}

fn bool get_glyph_span(FontMetrics* fm, ushort gid, uint* out_start, uint* out_end) {
    if (gid >= fm.num_glyphs) return false;
    if (fm.index_to_loc_format == 0) {
        uint off = (uint)gid * 2;
        if (off + 4 > fm.loca.len) return false;
        *out_start = (uint)ot_reader::read_u16(fm.loca.ptr, off) * 2;
        *out_end = (uint)ot_reader::read_u16(fm.loca.ptr, off + 2) * 2;
    } else {
        uint off = (uint)gid * 4;
        if (off + 8 > fm.loca.len) return false;
        *out_start = ot_reader::read_u32(fm.loca.ptr, off);
        *out_end = ot_reader::read_u32(fm.loca.ptr, off + 4);
    }
    return *out_end <= fm.glyf_span.len && *out_start <= *out_end;
}

fn void append_phantom_points(GlyphOutline* g, FontMetrics* fm) {
    int n = g.num_points;
    if (n + 4 > MAX_POINTS) return;
    float pp1_x = (float)g.x_min - (float)g.lsb;
    float pp2_x = pp1_x + (float)g.advance_width;
    float pp3_y = (float)fm.ascender;
    float pp4_y = (float)fm.descender;

    g.pts[n + 0] = { pp1_x, 0.0f, 0 };
    g.pts[n + 1] = { pp2_x, 0.0f, 0 };
    g.pts[n + 2] = { 0.0f, pp3_y, 0 };
    g.pts[n + 3] = { 0.0f, pp4_y, 0 };
    g.total_points = n + 4;
}

fn bool decode_glyph_outline(FontMetrics* fm, ushort gid, GlyphOutline* g, int depth) {
    if (depth > 4) return false;
    g.num_contours = 0;
    g.num_points = 0;
    g.total_points = 0;
    g.x_min = 0; g.y_min = 0; g.x_max = 0; g.y_max = 0;
    g.is_composite = false;
    get_h_metrics(fm, gid, &g.advance_width, &g.lsb);

    uint start = 0;
    uint end = 0;
    if (!get_glyph_span(fm, gid, &start, &end)) return false;

    if (start == end) {
        append_phantom_points(g, fm);
        return true;
    }
    if (end - start < 10) return false;

    char* gp = fm.glyf_span.ptr + start;
    uint glen = end - start;
    short nc = ot_reader::read_i16(gp, 0);
    g.x_min = ot_reader::read_i16(gp, 2);
    g.y_min = ot_reader::read_i16(gp, 4);
    g.x_max = ot_reader::read_i16(gp, 6);
    g.y_max = ot_reader::read_i16(gp, 8);

    if (nc >= 0) {
        // Simple glyph
        if ((int)nc > MAX_CONTOURS) return false;
        g.num_contours = (int)nc;
        if (nc == 0) {
            append_phantom_points(g, fm);
            return true;
        }
        uint pos = 10;
        if (pos + (uint)nc * 2 + 2 > glen) return false;
        for (int c = 0; c < (int)nc; c++) {
            g.end_pts[c] = ot_reader::read_u16(gp, pos);
            pos += 2;
        }
        int npts = (int)g.end_pts[nc - 1] + 1;
        if (npts + 4 > MAX_POINTS) return false;
        g.num_points = npts;

        ushort instr_len = ot_reader::read_u16(gp, pos);
        pos += 2 + (uint)instr_len;
        if (pos > glen) return false;

        // Decode flags
        char[MAX_POINTS] flags;
        int pi = 0;
        while (pi < npts) {
            if (pos >= glen) return false;
            char fl = ot_reader::read_u8(gp, pos++);
            flags[pi] = fl;
            g.pts[pi].on_curve = fl & FLAG_ON_CURVE;
            pi++;
            if ((fl & FLAG_REPEAT) != 0) {
                if (pos >= glen) return false;
                char rep = ot_reader::read_u8(gp, pos++);
                for (int r = 0; r < (int)rep && pi < npts; r++) {
                    flags[pi] = fl;
                    g.pts[pi].on_curve = fl & FLAG_ON_CURVE;
                    pi++;
                }
            }
        }

        // Decode X coordinates
        int x = 0;
        for (int i = 0; i < npts; i++) {
            char fl = flags[i];
            if ((fl & FLAG_X_SHORT) != 0) {
                if (pos >= glen) return false;
                int dx = (int)ot_reader::read_u8(gp, pos++);
                x += ((fl & FLAG_X_SAME_OR_POS) != 0) ? dx : -dx;
            } else if ((fl & FLAG_X_SAME_OR_POS) == 0) {
                if (pos + 2 > glen) return false;
                x += (int)ot_reader::read_i16(gp, pos);
                pos += 2;
            }
            g.pts[i].x = (float)x;
        }

        // Decode Y coordinates
        int y = 0;
        for (int i = 0; i < npts; i++) {
            char fl = flags[i];
            if ((fl & FLAG_Y_SHORT) != 0) {
                if (pos >= glen) return false;
                int dy = (int)ot_reader::read_u8(gp, pos++);
                y += ((fl & FLAG_Y_SAME_OR_POS) != 0) ? dy : -dy;
            } else if ((fl & FLAG_Y_SAME_OR_POS) == 0) {
                if (pos + 2 > glen) return false;
                y += (int)ot_reader::read_i16(gp, pos);
                pos += 2;
            }
            g.pts[i].y = (float)y;
        }

        append_phantom_points(g, fm);
        return true;
    }

    // Composite glyph: parse components and store anchor offsets as points for gvar composite morphing
    g.is_composite = true;
    uint pos = 10;
    int comp_pts = 0;
    GlyphOutline sub;
    while (pos + 4 <= glen) {
        ushort cflags = ot_reader::read_u16(gp, pos);
        ushort cgid = ot_reader::read_u16(gp, pos + 2);
        pos += 4;

        float dx = 0.0f;
        float dy = 0.0f;
        if ((cflags & COMP_ARG_1_AND_2_WORDS) != 0) {
            if (pos + 4 > glen) break;
            if ((cflags & COMP_ARGS_ARE_XY_VALUES) != 0) {
                dx = (float)ot_reader::read_i16(gp, pos);
                dy = (float)ot_reader::read_i16(gp, pos + 2);
            }
            pos += 4;
        } else {
            if (pos + 2 > glen) break;
            if ((cflags & COMP_ARGS_ARE_XY_VALUES) != 0) {
                dx = (float)ot_reader::read_i8(gp, pos);
                dy = (float)ot_reader::read_i8(gp, pos + 1);
            }
            pos += 2;
        }

        float m00 = 1.0f; float m01 = 0.0f;
        float m10 = 0.0f; float m11 = 1.0f;
        if ((cflags & COMP_WE_HAVE_A_SCALE) != 0) {
            if (pos + 2 > glen) break;
            m00 = ot_reader::read_f2dot14(gp, pos);
            m11 = m00;
            pos += 2;
        } else if ((cflags & COMP_WE_HAVE_AN_X_AND_Y_SCALE) != 0) {
            if (pos + 4 > glen) break;
            m00 = ot_reader::read_f2dot14(gp, pos);
            m11 = ot_reader::read_f2dot14(gp, pos + 2);
            pos += 4;
        } else if ((cflags & COMP_WE_HAVE_A_TWO_BY_TWO) != 0) {
            if (pos + 8 > glen) break;
            m00 = ot_reader::read_f2dot14(gp, pos);
            m01 = ot_reader::read_f2dot14(gp, pos + 2);
            m10 = ot_reader::read_f2dot14(gp, pos + 4);
            m11 = ot_reader::read_f2dot14(gp, pos + 6);
            pos += 8;
        }

        if (decode_glyph_outline(fm, cgid, &sub, depth + 1)) {
            if ((cflags & COMP_USE_MY_METRICS) != 0) {
                g.advance_width = sub.advance_width;
                g.lsb = sub.lsb;
            }
            int base_pt = comp_pts;
            for (int c = 0; c < sub.num_contours && g.num_contours < MAX_CONTOURS; c++) {
                g.end_pts[g.num_contours++] = (ushort)(base_pt + (int)sub.end_pts[c]);
            }
            for (int k = 0; k < sub.num_points && comp_pts + 4 < MAX_POINTS; k++) {
                float sx = sub.pts[k].x;
                float sy = sub.pts[k].y;
                g.pts[comp_pts].x = m00 * sx + m10 * sy + dx;
                g.pts[comp_pts].y = m01 * sx + m11 * sy + dy;
                g.pts[comp_pts].on_curve = sub.pts[k].on_curve;
                comp_pts++;
            }
        }

        if ((cflags & COMP_MORE_COMPONENTS) == 0) break;
    }

    g.num_points = comp_pts;
    append_phantom_points(g, fm);
    return true;
}
