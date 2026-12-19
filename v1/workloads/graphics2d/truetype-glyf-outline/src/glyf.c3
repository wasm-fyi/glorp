module glyf;

import sfnt;

// Simple glyph flags
const char FLAG_ON_CURVE  = 0x01;
const char FLAG_X_SHORT   = 0x02;
const char FLAG_Y_SHORT   = 0x04;
const char FLAG_REPEAT    = 0x08;
const char FLAG_X_SAME    = 0x10;
const char FLAG_Y_SAME    = 0x20;

// Composite glyph flags
const ushort COMP_ARG_WORDS      = 0x0001;
const ushort COMP_ARGS_XY        = 0x0002;
const ushort COMP_SCALE          = 0x0008;
const ushort COMP_MORE           = 0x0020;
const ushort COMP_XY_SCALE       = 0x0040;
const ushort COMP_TWO_BY_TWO     = 0x0080;
const ushort COMP_INSTRUCTIONS   = 0x0100;

const uint MAX_RAW_POINTS = 256;
const uint MAX_CONTOURS   = 32;
const uint MAX_SEGMENTS   = 512;

enum SegOp : char {
    MOVE_TO,
    LINE_TO,
    QUAD_TO,
}

struct OutlineSeg {
    SegOp op;
    float cx;
    float cy;
    float x;
    float y;
}

struct GlyphOutline {
    OutlineSeg[MAX_SEGMENTS] segs;
    uint seg_count;
    uint contour_count;
    uint point_count;
    uint implied_midpoints;
    uint component_count;
    short bbox_xmin;
    short bbox_ymin;
    short bbox_xmax;
    short bbox_ymax;
    bool empty;
}

struct RawPoint {
    float x;
    float y;
    bool on_curve;
}

fn float f2dot14_to_float(short v) {
    return (float)v / 16384.0f;
}

fn void push_seg(GlyphOutline* out, SegOp op, float cx, float cy, float x, float y) {
    if (out.seg_count < MAX_SEGMENTS) {
        OutlineSeg s = { op, cx, cy, x, y };
        out.segs[out.seg_count] = s;
        out.seg_count++;
    }
}

fn void append_contour_with_implied_midpoints(
    GlyphOutline* out,
    RawPoint* pts,
    uint start_idx,
    uint end_idx
) {
    uint count = end_idx - start_idx + 1;
    if (count < 2) return;

    RawPoint p0 = pts[start_idx];
    RawPoint p_last = pts[end_idx];

    float sx = p0.x;
    float sy = p0.y;
    uint i = 0;

    if (p0.on_curve) {
        push_seg(out, SegOp.MOVE_TO, 0.0f, 0.0f, sx, sy);
        i = 1;
    } else if (p_last.on_curve) {
        sx = p_last.x;
        sy = p_last.y;
        push_seg(out, SegOp.MOVE_TO, 0.0f, 0.0f, sx, sy);
        i = 0;
    } else {
        // Both first and last points are off-curve: start at implied midpoint!
        sx = 0.5f * (p_last.x + p0.x);
        sy = 0.5f * (p_last.y + p0.y);
        push_seg(out, SegOp.MOVE_TO, 0.0f, 0.0f, sx, sy);
        out.implied_midpoints++;
        i = 0;
    }

    while (i < count) {
        RawPoint cur = pts[start_idx + i];
        if (cur.on_curve) {
            push_seg(out, SegOp.LINE_TO, 0.0f, 0.0f, cur.x, cur.y);
            i++;
        } else {
            // Current point is off-curve (quadratic control point).
            // Look ahead to next point in contour (wrapping around).
            RawPoint next = pts[start_idx + ((i + 1) % count)];
            if (next.on_curve) {
                push_seg(out, SegOp.QUAD_TO, cur.x, cur.y, next.x, next.y);
                i += 2;
            } else {
                // Consecutive off-curve points -> insert implied on-curve midpoint!
                float mx = 0.5f * (cur.x + next.x);
                float my = 0.5f * (cur.y + next.y);
                push_seg(out, SegOp.QUAD_TO, cur.x, cur.y, mx, my);
                out.implied_midpoints++;
                i++;
            }
        }
    }

    // Close contour back to start if final segment didn't already land at (sx, sy)
    if (out.seg_count > 0) {
        OutlineSeg last = out.segs[out.seg_count - 1];
        float dx = last.x - sx;
        float dy = last.y - sy;
        if (dx * dx + dy * dy > 1e-6f) {
            push_seg(out, SegOp.LINE_TO, 0.0f, 0.0f, sx, sy);
        }
    }
    out.contour_count++;
}

fn bool decode_simple_glyph(
    char* data,
    uint g_off,
    uint g_len,
    short num_contours,
    GlyphOutline* out
) {
    if (num_contours == 0) {
        out.empty = true;
        return true;
    }
    if ((uint)num_contours > MAX_CONTOURS) return false;

    uint pos = g_off + 10;
    uint end_limit = g_off + g_len;

    ushort[MAX_CONTOURS] end_pts;
    for (ushort c = 0; c < (ushort)num_contours; c++) {
        if (pos + 2 > end_limit) return false;
        end_pts[c] = sfnt::read_u16(data, pos);
        pos += 2;
    }

    uint num_pts = (uint)end_pts[num_contours - 1] + 1;
    if (num_pts > MAX_RAW_POINTS) return false;
    out.point_count += num_pts;

    // Skip hinting instructions
    if (pos + 2 > end_limit) return false;
    ushort instr_len = sfnt::read_u16(data, pos);
    pos += 2 + (uint)instr_len;
    if (pos > end_limit) return false;

    // Decode RLE point flags
    char[MAX_RAW_POINTS] flags;
    uint fi = 0;
    while (fi < num_pts) {
        if (pos >= end_limit) return false;
        char f = data[pos++];
        flags[fi++] = f;
        if ((f & FLAG_REPEAT) != 0) {
            if (pos >= end_limit) return false;
            uint rep = (uint)data[pos++];
            for (uint r = 0; r < rep && fi < num_pts; r++) {
                flags[fi++] = f;
            }
        }
    }

    RawPoint[MAX_RAW_POINTS] pts;

    // Decode X delta stream
    int cur_x = 0;
    for (uint i = 0; i < num_pts; i++) {
        char f = flags[i];
        int dx = 0;
        if ((f & FLAG_X_SHORT) != 0) {
            if (pos >= end_limit) return false;
            int mag = (int)data[pos++];
            dx = ((f & FLAG_X_SAME) != 0) ? mag : -mag;
        } else if ((f & FLAG_X_SAME) == 0) {
            if (pos + 2 > end_limit) return false;
            dx = (int)sfnt::read_i16(data, pos);
            pos += 2;
        }
        cur_x += dx;
        pts[i].x = (float)cur_x;
        pts[i].on_curve = (f & FLAG_ON_CURVE) != 0;
    }

    // Decode Y delta stream
    int cur_y = 0;
    for (uint i = 0; i < num_pts; i++) {
        char f = flags[i];
        int dy = 0;
        if ((f & FLAG_Y_SHORT) != 0) {
            if (pos >= end_limit) return false;
            int mag = (int)data[pos++];
            dy = ((f & FLAG_Y_SAME) != 0) ? mag : -mag;
        } else if ((f & FLAG_Y_SAME) == 0) {
            if (pos + 2 > end_limit) return false;
            dy = (int)sfnt::read_i16(data, pos);
            pos += 2;
        }
        cur_y += dy;
        pts[i].y = (float)cur_y;
    }

    uint c_start = 0;
    for (int c = 0; c < (int)num_contours; c++) {
        uint c_end = (uint)end_pts[c];
        if (c_end < c_start || c_end >= num_pts) return false;
        append_contour_with_implied_midpoints(out, &pts[0], c_start, c_end);
        c_start = c_end + 1;
    }

    return true;
}

fn bool decode_glyph_recursive(
    sfnt::SfntFont* font,
    ushort glyph_id,
    GlyphOutline* out,
    uint depth
) {
    if (depth > 8) return false;

    sfnt::GlyphRange gr = sfnt::get_glyph_range(font, glyph_id);
    if (!gr.valid) return false;

    if (gr.length == 0) {
        if (depth == 0) out.empty = true;
        return true;
    }
    if (gr.length < 10) return false;

    char* data = font.data;
    short num_contours = sfnt::read_i16(data, gr.offset);
    if (depth == 0) {
        out.bbox_xmin = sfnt::read_i16(data, gr.offset + 2);
        out.bbox_ymin = sfnt::read_i16(data, gr.offset + 4);
        out.bbox_xmax = sfnt::read_i16(data, gr.offset + 6);
        out.bbox_ymax = sfnt::read_i16(data, gr.offset + 8);
    }

    if (num_contours >= 0) {
        return decode_simple_glyph(data, gr.offset, gr.length, num_contours, out);
    }

    // Composite glyph (num_contours < 0)
    uint pos = gr.offset + 10;
    uint end_limit = gr.offset + gr.length;

    while (true) {
        if (pos + 4 > end_limit) return false;
        ushort cflags = sfnt::read_u16(data, pos);
        ushort comp_id = sfnt::read_u16(data, pos + 2);
        pos += 4;

        float dx = 0.0f;
        float dy = 0.0f;
        if ((cflags & COMP_ARG_WORDS) != 0) {
            if (pos + 4 > end_limit) return false;
            if ((cflags & COMP_ARGS_XY) != 0) {
                dx = (float)sfnt::read_i16(data, pos);
                dy = (float)sfnt::read_i16(data, pos + 2);
            }
            pos += 4;
        } else {
            if (pos + 2 > end_limit) return false;
            if ((cflags & COMP_ARGS_XY) != 0) {
                dx = (float)((ichar)data[pos]);
                dy = (float)((ichar)data[pos + 1]);
            }
            pos += 2;
        }

        float m00 = 1.0f;
        float m01 = 0.0f;
        float m10 = 0.0f;
        float m11 = 1.0f;

        if ((cflags & COMP_SCALE) != 0) {
            if (pos + 2 > end_limit) return false;
            float s = f2dot14_to_float(sfnt::read_i16(data, pos));
            m00 = s;
            m11 = s;
            pos += 2;
        } else if ((cflags & COMP_XY_SCALE) != 0) {
            if (pos + 4 > end_limit) return false;
            m00 = f2dot14_to_float(sfnt::read_i16(data, pos));
            m11 = f2dot14_to_float(sfnt::read_i16(data, pos + 2));
            pos += 4;
        } else if ((cflags & COMP_TWO_BY_TWO) != 0) {
            if (pos + 8 > end_limit) return false;
            m00 = f2dot14_to_float(sfnt::read_i16(data, pos));
            m01 = f2dot14_to_float(sfnt::read_i16(data, pos + 2));
            m10 = f2dot14_to_float(sfnt::read_i16(data, pos + 4));
            m11 = f2dot14_to_float(sfnt::read_i16(data, pos + 6));
            pos += 8;
        }

        GlyphOutline sub;
        sub.seg_count = 0;
        sub.contour_count = 0;
        sub.point_count = 0;
        sub.implied_midpoints = 0;
        sub.component_count = 0;
        sub.empty = false;

        if (!decode_glyph_recursive(font, comp_id, &sub, depth + 1)) {
            return false;
        }

        for (uint i = 0; i < sub.seg_count; i++) {
            OutlineSeg s = sub.segs[i];
            float nx = m00 * s.x + m10 * s.y + dx;
            float ny = m01 * s.x + m11 * s.y + dy;
            float ncx = m00 * s.cx + m10 * s.cy + dx;
            float ncy = m01 * s.cx + m11 * s.cy + dy;
            push_seg(out, s.op, ncx, ncy, nx, ny);
        }
        out.contour_count += sub.contour_count;
        out.point_count += sub.point_count;
        out.implied_midpoints += sub.implied_midpoints;
        out.component_count += 1 + sub.component_count;

        if ((cflags & COMP_MORE) == 0) break;
    }

    return true;
}

fn bool load_glyph_outline(sfnt::SfntFont* font, ushort glyph_id, GlyphOutline* out) {
    out.seg_count = 0;
    out.contour_count = 0;
    out.point_count = 0;
    out.implied_midpoints = 0;
    out.component_count = 0;
    out.bbox_xmin = 0;
    out.bbox_ymin = 0;
    out.bbox_xmax = 0;
    out.bbox_ymax = 0;
    out.empty = false;
    return decode_glyph_recursive(font, glyph_id, out, 0);
}
