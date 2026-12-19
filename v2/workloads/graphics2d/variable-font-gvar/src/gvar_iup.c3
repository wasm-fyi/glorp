module gvar_iup;

import ot_reader;
import fvar_avar;
import glyf;

const ushort TUPLE_COUNT_MASK        = 0x0FFF;
const ushort SHARED_POINT_NUMBERS    = 0x8000;
const ushort EMBEDDED_PEAK_TUPLE     = 0x8000;
const ushort INTERMEDIATE_REGION     = 0x4000;
const ushort PRIVATE_POINT_NUMBERS   = 0x2000;
const ushort TUPLE_INDEX_MASK        = 0x0FFF;

const char DELTAS_ARE_ZERO          = 0x80;
const char DELTAS_ARE_WORDS         = 0x40;
const char DELTA_RUN_COUNT_MASK     = 0x3F;

const char POINTS_ARE_WORDS         = 0x80;
const char POINT_RUN_COUNT_MASK     = 0x7F;

struct GvarTable {
    ot_reader::ByteSpan span;
    ushort axis_count;
    ushort shared_tuple_count;
    uint shared_tuples_off;
    ushort glyph_count;
    ushort flags;
    uint data_array_off;
}

fn bool parse_gvar_header(char* font_data, uint font_len, GvarTable* gv) {
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_GVAR, &gv.span)) {
        return false;
    }
    if (gv.span.len < 20) return false;
    gv.axis_count = ot_reader::read_u16(gv.span.ptr, 4);
    gv.shared_tuple_count = ot_reader::read_u16(gv.span.ptr, 6);
    gv.shared_tuples_off = ot_reader::read_u32(gv.span.ptr, 8);
    gv.glyph_count = ot_reader::read_u16(gv.span.ptr, 12);
    gv.flags = ot_reader::read_u16(gv.span.ptr, 14);
    gv.data_array_off = ot_reader::read_u32(gv.span.ptr, 16);
    return (int)gv.axis_count <= fvar_avar::MAX_AXES;
}

fn bool get_gvar_glyph_data(GvarTable* gv, ushort gid, uint* out_off, uint* out_len) {
    if (gid >= gv.glyph_count) return false;
    if ((gv.flags & 1) == 0) {
        // Offset16 (divided by 2)
        uint pos = 20 + (uint)gid * 2;
        if (pos + 4 > gv.span.len) return false;
        uint s = (uint)ot_reader::read_u16(gv.span.ptr, pos) * 2;
        uint e = (uint)ot_reader::read_u16(gv.span.ptr, pos + 2) * 2;
        if (e < s || gv.data_array_off + e > gv.span.len) return false;
        *out_off = gv.data_array_off + s;
        *out_len = e - s;
        return true;
    } else {
        // Offset32
        uint pos = 20 + (uint)gid * 4;
        if (pos + 8 > gv.span.len) return false;
        uint s = ot_reader::read_u32(gv.span.ptr, pos);
        uint e = ot_reader::read_u32(gv.span.ptr, pos + 4);
        if (e < s || gv.data_array_off + e > gv.span.len) return false;
        *out_off = gv.data_array_off + s;
        *out_len = e - s;
        return true;
    }
}

// Decode OpenType packed point numbers; returns count (-1 means "all points")
fn int read_packed_points(char* p, uint limit, uint* io_pos, ushort* out_pts, int max_pts) {
    if (*io_pos >= limit) return 0;
    char first = ot_reader::read_u8(p, (*io_pos)++);
    if (first == 0) return -1; // All points referenced

    int total = (int)(first & 0x7F);
    if ((first & 0x80) != 0) {
        if (*io_pos >= limit) return 0;
        total = (total << 8) | (int)ot_reader::read_u8(p, (*io_pos)++);
    }
    if (total > max_pts) total = max_pts;

    int idx = 0;
    ushort cur = 0;
    while (idx < total && *io_pos < limit) {
        char run_hdr = ot_reader::read_u8(p, (*io_pos)++);
        bool is_word = (run_hdr & POINTS_ARE_WORDS) != 0;
        int run_len = (int)(run_hdr & POINT_RUN_COUNT_MASK) + 1;
        for (int r = 0; r < run_len && idx < total; r++) {
            if (is_word) {
                if (*io_pos + 2 > limit) return idx;
                cur += ot_reader::read_u16(p, *io_pos);
                *io_pos += 2;
            } else {
                if (*io_pos >= limit) return idx;
                cur += (ushort)ot_reader::read_u8(p, (*io_pos)++);
            }
            out_pts[idx++] = cur;
        }
    }
    return idx;
}

// Decode OpenType packed deltas
fn int read_packed_deltas(char* p, uint limit, uint* io_pos, int count, float* out_deltas) {
    int i = 0;
    while (i < count && *io_pos < limit) {
        char run_hdr = ot_reader::read_u8(p, (*io_pos)++);
        int run_len = (int)(run_hdr & DELTA_RUN_COUNT_MASK) + 1;
        if ((run_hdr & DELTAS_ARE_ZERO) != 0) {
            for (int r = 0; r < run_len && i < count; r++) {
                out_deltas[i++] = 0.0f;
            }
        } else if ((run_hdr & DELTAS_ARE_WORDS) != 0) {
            for (int r = 0; r < run_len && i < count; r++) {
                if (*io_pos + 2 > limit) return i;
                out_deltas[i++] = (float)ot_reader::read_i16(p, *io_pos);
                *io_pos += 2;
            }
        } else {
            for (int r = 0; r < run_len && i < count; r++) {
                if (*io_pos >= limit) return i;
                out_deltas[i++] = (float)ot_reader::read_i8(p, (*io_pos)++);
            }
        }
    }
    while (i < count) {
        out_deltas[i++] = 0.0f;
    }
    return i;
}

// OpenType Tuple Variation Scalar tent function
fn float calc_tuple_scalar(
    int axis_count,
    float* norm_coords,
    float* peak,
    bool has_interm,
    float* start_tuple,
    float* end_tuple
) {
    float scalar = 1.0f;
    for (int a = 0; a < axis_count; a++) {
        float pk = peak[a];
        if (pk == 0.0f) continue;
        float c = norm_coords[a];
        if (c == 0.0f) return 0.0f;
        if (has_interm) {
            float st = start_tuple[a];
            float en = end_tuple[a];
            if (st > pk || pk > en) continue;
            if (st < 0.0f && en > 0.0f && pk != 0.0f) continue;
            if (c < st || c > en) return 0.0f;
            if (c == pk) continue;
            if (c < pk) {
                float d = pk - st;
                scalar *= (d > 1e-6f) ? ((c - st) / d) : 0.0f;
            } else {
                float d = en - pk;
                scalar *= (d > 1e-6f) ? ((en - c) / d) : 0.0f;
            }
        } else {
            if (c == pk) continue;
            if ((pk > 0.0f && (c < 0.0f || c > pk)) || (pk < 0.0f && (c > 0.0f || c < pk))) {
                return 0.0f;
            }
            scalar *= c / pk;
        }
    }
    return scalar;
}

// OpenType IUP (Interpolation of Unreferenced Points) for one contour & one axis
fn void iup_contour_axis(
    float* orig_coords,
    float* orig_other,
    bool* has_delta,
    float* deltas,
    int start_pt,
    int end_pt
) {
    int n = end_pt - start_pt + 1;
    if (n <= 0) return;

    // Count referenced points in this contour
    int first_ref = -1;
    for (int k = 0; k < n; k++) {
        if (has_delta[start_pt + k]) {
            first_ref = k;
            break;
        }
    }
    if (first_ref < 0) {
        // No referenced points in contour -> deltas remain 0
        return;
    }

    int prev_ref = first_ref;
    int cur = (first_ref + 1) % n;
    while (true) {
        // Find next referenced point
        int next_ref = cur;
        while (!has_delta[start_pt + next_ref]) {
            next_ref = (next_ref + 1) % n;
        }

        if (next_ref != prev_ref) {
            int p1 = start_pt + prev_ref;
            int p2 = start_pt + next_ref;
            float c1 = orig_coords[p1];
            float c2 = orig_coords[p2];
            float d1 = deltas[p1];
            float d2 = deltas[p2];

            // Interpolate unreferenced points strictly between prev_ref and next_ref
            int idx = (prev_ref + 1) % n;
            while (idx != next_ref) {
                int pt = start_pt + idx;
                float c = orig_coords[pt];
                if (c1 == c2) {
                    deltas[pt] = (d1 + d2) * 0.5f;
                } else if (c1 < c2) {
                    if (c <= c1) { deltas[pt] = d1; }
                    else if (c >= c2) { deltas[pt] = d2; }
                    else { deltas[pt] = d1 + ((c - c1) / (c2 - c1)) * (d2 - d1); }
                } else {
                    if (c >= c1) { deltas[pt] = d1; }
                    else if (c <= c2) { deltas[pt] = d2; }
                    else { deltas[pt] = d1 + ((c - c1) / (c2 - c1)) * (d2 - d1); }
                }
                idx = (idx + 1) % n;
            }
        }
        (void)orig_other;
        if (next_ref == first_ref) break;
        prev_ref = next_ref;
        cur = (next_ref + 1) % n;
    }
}

fn bool apply_gvar_morph(
    GvarTable* gv,
    ushort gid,
    float* norm_coords,
    glyf::GlyphOutline* glyph
) {
    uint g_off = 0;
    uint g_len = 0;
    if (!get_gvar_glyph_data(gv, gid, &g_off, &g_len)) return false;
    if (g_len < 4) return true; // No variation data for this glyph

    int total_pts = glyph.total_points;
    if (total_pts <= 0 || total_pts > glyf::MAX_POINTS) return false;

    char* gd = gv.span.ptr + g_off;
    ushort tv_raw = ot_reader::read_u16(gd, 0);
    ushort tv_count = tv_raw & TUPLE_COUNT_MASK;
    ushort data_off = ot_reader::read_u16(gd, 2);
    if ((uint)data_off > g_len) return false;

    uint hdr_pos = 4;
    uint ser_pos = (uint)data_off;

    ushort[glyf::MAX_POINTS] shared_pts;
    int shared_cnt = 0;
    if ((tv_raw & SHARED_POINT_NUMBERS) != 0) {
        shared_cnt = read_packed_points(gd, g_len, &ser_pos, &shared_pts[0], glyf::MAX_POINTS);
    }

    // Store original coordinates for IUP
    float[glyf::MAX_POINTS] orig_x;
    float[glyf::MAX_POINTS] orig_y;
    float[glyf::MAX_POINTS] acc_dx;
    float[glyf::MAX_POINTS] acc_dy;
    for (int i = 0; i < total_pts; i++) {
        orig_x[i] = glyph.pts[i].x;
        orig_y[i] = glyph.pts[i].y;
        acc_dx[i] = 0.0f;
        acc_dy[i] = 0.0f;
    }

    float[fvar_avar::MAX_AXES] peak;
    float[fvar_avar::MAX_AXES] start_t;
    float[fvar_avar::MAX_AXES] end_t;
    ushort[glyf::MAX_POINTS] priv_pts;
    float[glyf::MAX_POINTS] dx_buf;
    float[glyf::MAX_POINTS] dy_buf;
    float[glyf::MAX_POINTS] full_dx;
    float[glyf::MAX_POINTS] full_dy;
    bool[glyf::MAX_POINTS] has_delta;

    for (ushort t = 0; t < tv_count; t++) {
        if (hdr_pos + 4 > (uint)data_off && hdr_pos + 4 > g_len) break;
        ushort var_size = ot_reader::read_u16(gd, hdr_pos);
        ushort tuple_idx = ot_reader::read_u16(gd, hdr_pos + 2);
        hdr_pos += 4;

        bool embedded_peak = (tuple_idx & EMBEDDED_PEAK_TUPLE) != 0;
        bool has_interm = (tuple_idx & INTERMEDIATE_REGION) != 0;
        bool priv_points = (tuple_idx & PRIVATE_POINT_NUMBERS) != 0;
        ushort shared_idx = tuple_idx & TUPLE_INDEX_MASK;

        if (embedded_peak) {
            for (int a = 0; a < (int)gv.axis_count; a++) {
                peak[a] = ot_reader::read_f2dot14(gd, hdr_pos);
                hdr_pos += 2;
            }
        } else if (shared_idx < gv.shared_tuple_count) {
            uint st_off = gv.shared_tuples_off + (uint)shared_idx * (uint)gv.axis_count * 2;
            for (int a = 0; a < (int)gv.axis_count; a++) {
                peak[a] = ot_reader::read_f2dot14(gv.span.ptr, st_off + (uint)a * 2);
            }
        } else {
            for (int a = 0; a < (int)gv.axis_count; a++) peak[a] = 0.0f;
        }

        if (has_interm) {
            for (int a = 0; a < (int)gv.axis_count; a++) {
                start_t[a] = ot_reader::read_f2dot14(gd, hdr_pos);
                hdr_pos += 2;
            }
            for (int a = 0; a < (int)gv.axis_count; a++) {
                end_t[a] = ot_reader::read_f2dot14(gd, hdr_pos);
                hdr_pos += 2;
            }
        }

        uint tuple_end = ser_pos + (uint)var_size;
        if (tuple_end > g_len) tuple_end = g_len;

        float scalar = calc_tuple_scalar((int)gv.axis_count, norm_coords, &peak[0], has_interm, &start_t[0], &end_t[0]);
        if (ot_reader::abs_f32(scalar) < 1e-6f) {
            ser_pos = tuple_end;
            continue;
        }

        ushort* pt_list = &shared_pts[0];
        int pt_cnt = shared_cnt;
        uint cur_ser = ser_pos;
        if (priv_points) {
            pt_cnt = read_packed_points(gd, tuple_end, &cur_ser, &priv_pts[0], glyf::MAX_POINTS);
            pt_list = &priv_pts[0];
        }

        int delta_cnt = (pt_cnt < 0) ? total_pts : pt_cnt;
        read_packed_deltas(gd, tuple_end, &cur_ser, delta_cnt, &dx_buf[0]);
        read_packed_deltas(gd, tuple_end, &cur_ser, delta_cnt, &dy_buf[0]);

        for (int i = 0; i < total_pts; i++) {
            full_dx[i] = 0.0f;
            full_dy[i] = 0.0f;
            has_delta[i] = false;
        }

        if (pt_cnt < 0) {
            for (int i = 0; i < total_pts; i++) {
                full_dx[i] = dx_buf[i];
                full_dy[i] = dy_buf[i];
                has_delta[i] = true;
            }
        } else {
            for (int i = 0; i < pt_cnt; i++) {
                int pi = (int)pt_list[i];
                if (pi < total_pts) {
                    full_dx[pi] = dx_buf[i];
                    full_dy[pi] = dy_buf[i];
                    has_delta[pi] = true;
                }
            }
            // Run IUP per contour for unreferenced outline points
            int c_start = 0;
            for (int c = 0; c < glyph.num_contours; c++) {
                int c_end = (int)glyph.end_pts[c];
                if (c_end >= c_start && c_end < glyph.num_points) {
                    iup_contour_axis(&orig_x[0], &orig_y[0], &has_delta[0], &full_dx[0], c_start, c_end);
                    iup_contour_axis(&orig_y[0], &orig_x[0], &has_delta[0], &full_dy[0], c_start, c_end);
                }
                c_start = c_end + 1;
            }
        }

        // SIMD128 4-lane weighted delta accumulation
        ot_reader::Float4 vscale = { scalar, scalar, scalar, scalar };
        int i = 0;
        for (; i + 4 <= total_pts; i += 4) {
            ot_reader::Float4 vx = { full_dx[i], full_dx[i+1], full_dx[i+2], full_dx[i+3] };
            ot_reader::Float4 vy = { full_dy[i], full_dy[i+1], full_dy[i+2], full_dy[i+3] };
            ot_reader::Float4 ax = { acc_dx[i], acc_dx[i+1], acc_dx[i+2], acc_dx[i+3] };
            ot_reader::Float4 ay = { acc_dy[i], acc_dy[i+1], acc_dy[i+2], acc_dy[i+3] };
            ax = ax + vx * vscale;
            ay = ay + vy * vscale;
            for (int k = 0; k < 4; k++) {
                acc_dx[i + k] = ax[k];
                acc_dy[i + k] = ay[k];
            }
        }
        for (; i < total_pts; i++) {
            acc_dx[i] += full_dx[i] * scalar;
            acc_dy[i] += full_dy[i] * scalar;
        }

        ser_pos = tuple_end;
    }

    // Apply accumulated deltas to points & phantom points
    for (int i = 0; i < total_pts; i++) {
        glyph.pts[i].x += acc_dx[i];
        glyph.pts[i].y += acc_dy[i];
    }

    // Update morphed advance width and lsb from phantom points pp1 (n) and pp2 (n+1)
    int n = glyph.num_points;
    float pp1_x = glyph.pts[n + 0].x;
    float pp2_x = glyph.pts[n + 1].x;
    glyph.advance_width = (ushort)ot_reader::round_i32(pp2_x - pp1_x);
    return true;
}
