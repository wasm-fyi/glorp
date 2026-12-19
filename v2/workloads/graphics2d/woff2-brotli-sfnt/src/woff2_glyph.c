#include "woff2_types.h"

bool read_uint_base128(ByteReader *r, uint32_t *out) {
    uint32_t accum = 0;
    for (int i = 0; i < 5; i++) {
        uint8_t b = 0;
        if (!br_u8(r, &b)) return false;
        if (i == 0 && b == 0x80u) return false; /* leading zero */
        if ((accum & 0xFE000000u) != 0) return false; /* overflow */
        accum = (accum << 7) | (b & 0x7Fu);
        if ((b & 0x80u) == 0) {
            *out = accum;
            return true;
        }
    }
    return false;
}

void write_uint_base128(ByteWriter *w, uint32_t val) {
    uint8_t tmp[5];
    int n = 0;
    do {
        tmp[n++] = (uint8_t)(val & 0x7Fu);
        val >>= 7;
    } while (val > 0);
    for (int i = n - 1; i >= 0; i--) {
        uint8_t b = tmp[i];
        if (i > 0) b |= 0x80u;
        bw_u8(w, b);
    }
}

bool read_255_uint16(ByteReader *r, uint16_t *out) {
    uint8_t code = 0;
    if (!br_u8(r, &code)) return false;
    if (code == 253u) {
        return br_u16(r, out);
    } else if (code == 255u) {
        uint8_t v = 0;
        if (!br_u8(r, &v)) return false;
        *out = (uint16_t)(253u + v);
        return true;
    } else if (code == 254u) {
        uint8_t v = 0;
        if (!br_u8(r, &v)) return false;
        *out = (uint16_t)(253u * 2u + v);
        return true;
    } else {
        *out = code;
        return true;
    }
}

void write_255_uint16(ByteWriter *w, uint16_t val) {
    if (val < 253u) {
        bw_u8(w, (uint8_t)val);
    } else if (val < 253u * 2u) {
        bw_u8(w, 255u);
        bw_u8(w, (uint8_t)(val - 253u));
    } else if (val < 253u * 3u) {
        bw_u8(w, 254u);
        bw_u8(w, (uint8_t)(val - 253u * 2u));
    } else {
        bw_u8(w, 253u);
        bw_u16(w, val);
    }
}

/* W3C WOFF2 Section 5.1 Triplet decoder */
static bool decode_triplet(uint8_t flag, ByteReader *gr, int32_t *dx, int32_t *dy) {
    uint8_t idx = flag & 0x7Fu;
    if (idx < 10u) {
        uint8_t b = 0;
        if (!br_u8(gr, &b)) return false;
        int32_t mag = ((int32_t)(idx & 0x0Eu) << 7) | (int32_t)b;
        *dx = 0;
        *dy = (idx & 1u) ? mag : -mag;
        return true;
    } else if (idx < 20u) {
        uint8_t b = 0;
        if (!br_u8(gr, &b)) return false;
        uint8_t k = idx - 10u;
        int32_t mag = ((int32_t)(k & 0x0Eu) << 7) | (int32_t)b;
        *dx = (k & 1u) ? mag : -mag;
        *dy = 0;
        return true;
    } else if (idx < 84u) {
        uint8_t b = 0;
        if (!br_u8(gr, &b)) return false;
        uint8_t k = idx - 20u;
        int32_t mx = 1 + ((int32_t)(k & 0x30u) << 4) + (int32_t)(b >> 4);
        int32_t my = 1 + ((int32_t)(k & 0x0Cu) << 2) + (int32_t)(b & 0x0Fu);
        /* Wait: WOFF2 spec for 20..83:
           b0 = idx - 20 (6 bits: xx yy s_x s_y -> actually (idx-20)>>4 is 0..3 -> x_bits upper 2 bits;
           (idx-20)>>2 & 3 is y_bits upper 2 bits; bit 1 is x sign (1=+), bit 0 is y sign (1=+)) */
        mx = 1 + (int32_t)(((k >> 4) & 3u) << 4) + (int32_t)(b >> 4);
        my = 1 + (int32_t)(((k >> 2) & 3u) << 4) + (int32_t)(b & 0x0Fu);
        *dx = (k & 2u) ? mx : -mx;
        *dy = (k & 1u) ? my : -my;
        return true;
    } else if (idx < 120u) {
        uint8_t bx = 0, by = 0;
        if (!br_u8(gr, &bx) || !br_u8(gr, &by)) return false;
        uint8_t k = idx - 84u;
        /* k = 0..35: k / 12 = 0..2 (x_hi), (k % 12) / 4 = 0..2 (y_hi)? Wait: 3*3*4 = 36 */
        uint8_t x_hi = (uint8_t)(k / 12u);
        uint8_t y_hi = (uint8_t)((k % 12u) / 4u);
        int32_t mx = 1 + ((int32_t)x_hi << 8) + (int32_t)bx;
        int32_t my = 1 + ((int32_t)y_hi << 8) + (int32_t)by;
        *dx = (k & 2u) ? mx : -mx;
        *dy = (k & 1u) ? my : -my;
        return true;
    } else if (idx < 124u) {
        uint8_t b0 = 0, b1 = 0, b2 = 0;
        if (!br_u8(gr, &b0) || !br_u8(gr, &b1) || !br_u8(gr, &b2)) return false;
        uint8_t k = idx - 120u;
        int32_t mx = ((int32_t)b0 << 4) | (int32_t)(b1 >> 4);
        int32_t my = ((int32_t)(b1 & 0x0Fu) << 8) | (int32_t)b2;
        *dx = (k & 2u) ? mx : -mx;
        *dy = (k & 1u) ? my : -my;
        return true;
    } else {
        uint16_t ux = 0, uy = 0;
        if (!br_u16(gr, &ux) || !br_u16(gr, &uy)) return false;
        uint8_t k = idx - 124u;
        *dx = (k & 2u) ? (int32_t)ux : -(int32_t)ux;
        *dy = (k & 1u) ? (int32_t)uy : -(int32_t)uy;
        return true;
    }
}

/* Encode (dx, dy) using WOFF2 Triplet encoding */
static void encode_triplet(int32_t dx, int32_t dy, uint8_t on_curve, ByteWriter *flag_w, ByteWriter *glyph_w) {
    uint8_t on_bit = on_curve ? 0x00u : 0x80u; /* WOFF2 flag bit 7: 0=onCurve, 1=offCurve */
    int32_t ax = dx < 0 ? -dx : dx;
    int32_t ay = dy < 0 ? -dy : dy;
    uint8_t sx = dx >= 0 ? 2u : 0u;
    uint8_t sy = dy >= 0 ? 1u : 0u;

    if (dx == 0 && ay < 1280) {
        uint8_t hi = (uint8_t)(ay >> 8);
        uint8_t idx = (uint8_t)((hi << 1) | (dy >= 0 ? 1u : 0u));
        bw_u8(flag_w, on_bit | idx);
        bw_u8(glyph_w, (uint8_t)(ay & 0xFF));
    } else if (dy == 0 && ax < 1280) {
        uint8_t hi = (uint8_t)(ax >> 8);
        uint8_t idx = (uint8_t)(10u + ((hi << 1) | (dx >= 0 ? 1u : 0u)));
        bw_u8(flag_w, on_bit | idx);
        bw_u8(glyph_w, (uint8_t)(ax & 0xFF));
    } else if (ax >= 1 && ax <= 64 && ay >= 1 && ay <= 64) {
        int32_t mx = ax - 1;
        int32_t my = ay - 1;
        uint8_t k = (uint8_t)(((mx >> 4) << 4) | ((my >> 4) << 2) | sx | sy);
        bw_u8(flag_w, on_bit | (20u + k));
        bw_u8(glyph_w, (uint8_t)(((mx & 0x0F) << 4) | (my & 0x0F)));
    } else if (ax >= 1 && ax <= 768 && ay >= 1 && ay <= 768) {
        int32_t mx = ax - 1;
        int32_t my = ay - 1;
        uint8_t xh = (uint8_t)(mx >> 8);
        uint8_t yh = (uint8_t)(my >> 8);
        uint8_t k = (uint8_t)(xh * 12u + yh * 4u + sx + sy);
        bw_u8(flag_w, on_bit | (84u + k));
        bw_u8(glyph_w, (uint8_t)(mx & 0xFF));
        bw_u8(glyph_w, (uint8_t)(my & 0xFF));
    } else if (ax < 4096 && ay < 4096) {
        uint8_t k = sx | sy;
        bw_u8(flag_w, on_bit | (120u + k));
        bw_u8(glyph_w, (uint8_t)(ax >> 4));
        bw_u8(glyph_w, (uint8_t)(((ax & 0x0F) << 4) | (ay >> 8)));
        bw_u8(glyph_w, (uint8_t)(ay & 0xFF));
    } else {
        uint8_t k = sx | sy;
        bw_u8(flag_w, on_bit | (124u + k));
        bw_u16(glyph_w, (uint16_t)ax);
        bw_u16(glyph_w, (uint16_t)ay);
    }
}

/* Reconstruct standard SFNT glyf and loca tables from WOFF2 transformed glyf stream */
bool woff2_reconstruct_glyf_loca(
    const uint8_t *tglyf, size_t tglyf_len,
    uint8_t **out_glyf, size_t *out_glyf_len,
    uint8_t **out_loca, size_t *out_loca_len,
    uint16_t *out_num_glyphs, uint16_t *out_index_format
) {
    if (tglyf_len < 36) return false;
    ByteReader hdr = { tglyf, tglyf_len, 0 };
    uint32_t version = 0;
    uint16_t num_glyphs = 0, index_fmt = 0;
    uint32_t sz_ncontour = 0, sz_npoints = 0, sz_flag = 0, sz_glyph = 0;
    uint32_t sz_comp = 0, sz_bbox = 0, sz_instr = 0;

    if (!br_u32(&hdr, &version)) return false;
    if (!br_u16(&hdr, &num_glyphs)) return false;
    if (!br_u16(&hdr, &index_fmt)) return false;
    if (!br_u32(&hdr, &sz_ncontour) || !br_u32(&hdr, &sz_npoints) ||
        !br_u32(&hdr, &sz_flag)     || !br_u32(&hdr, &sz_glyph)   ||
        !br_u32(&hdr, &sz_comp)     || !br_u32(&hdr, &sz_bbox)    ||
        !br_u32(&hdr, &sz_instr)) {
        return false;
    }

    size_t sum = 36u + (size_t)sz_ncontour + sz_npoints + sz_flag + sz_glyph + sz_comp + sz_bbox + sz_instr;
    if (sum > tglyf_len) return false;

    const uint8_t *p = tglyf + 36u;
    ByteReader r_nc   = { p, sz_ncontour, 0 }; p += sz_ncontour;
    ByteReader r_np   = { p, sz_npoints, 0 };  p += sz_npoints;
    ByteReader r_flag = { p, sz_flag, 0 };     p += sz_flag;
    ByteReader r_glyf = { p, sz_glyph, 0 };    p += sz_glyph;
    ByteReader r_comp = { p, sz_comp, 0 };     p += sz_comp;
    const uint8_t *bbox_base = p;              p += sz_bbox;
    ByteReader r_inst = { p, sz_instr, 0 };

    size_t bitmap_len = (size_t)((num_glyphs + 31u) >> 5) * 4u;
    if (sz_bbox < bitmap_len) return false;
    ByteReader r_bbox = { bbox_base + bitmap_len, sz_bbox - bitmap_len, 0 };

    size_t glyf_cap = (size_t)num_glyphs * 256u + sz_instr + sz_comp + 1024u;
    uint8_t *glyf_buf = (uint8_t *)glorp_malloc(glyf_cap);
    size_t loca_len = (size_t)(num_glyphs + 1u) * (index_fmt == 0 ? 2u : 4u);
    uint8_t *loca_buf = (uint8_t *)glorp_malloc(loca_len);
    if (!glyf_buf || !loca_buf) return false;

    ByteWriter gw;
    bw_init(&gw, glyf_buf, glyf_cap);

    /* Temporary point arrays for simple glyph reconstruction */
    int32_t xs[256];
    int32_t ys[256];
    uint8_t sf_flags[256];
    uint16_t end_pts[32];

    for (uint16_t gid = 0; gid < num_glyphs; gid++) {
        uint32_t g_start = (uint32_t)gw.pos;
        if (index_fmt == 0) {
            wbe16(loca_buf + (size_t)gid * 2u, (uint16_t)(g_start >> 1));
        } else {
            wbe32(loca_buf + (size_t)gid * 4u, g_start);
        }

        int16_t nc = 0;
        if (!br_i16(&r_nc, &nc)) return false;

        bool has_bbox = (bbox_base[gid >> 3] & (0x80u >> (gid & 7u))) != 0;
        int16_t bx0 = 0, by0 = 0, bx1 = 0, by1 = 0;
        if (has_bbox) {
            if (!br_i16(&r_bbox, &bx0) || !br_i16(&r_bbox, &by0) ||
                !br_i16(&r_bbox, &bx1) || !br_i16(&r_bbox, &by1)) {
                return false;
            }
        }

        if (nc == 0) {
            /* Empty glyph */
            continue;
        } else if (nc < 0) {
            /* Composite glyph */
            if (!has_bbox) return false;
            bw_i16(&gw, -1);
            bw_i16(&gw, bx0);
            bw_i16(&gw, by0);
            bw_i16(&gw, bx1);
            bw_i16(&gw, by1);

            bool have_instr = false;
            while (true) {
                uint16_t cflags = 0, cgid = 0;
                if (!br_u16(&r_comp, &cflags) || !br_u16(&r_comp, &cgid)) return false;
                bw_u16(&gw, cflags);
                bw_u16(&gw, cgid);
                if (cflags & 0x0100u) have_instr = true;
                size_t arg_bytes = (cflags & 0x0001u) ? 4u : 2u;
                if (cflags & 0x0008u) arg_bytes += 2u;
                else if (cflags & 0x0040u) arg_bytes += 4u;
                else if (cflags & 0x0080u) arg_bytes += 8u;
                if (r_comp.pos + arg_bytes > r_comp.len) return false;
                bw_bytes(&gw, r_comp.buf + r_comp.pos, arg_bytes);
                r_comp.pos += arg_bytes;
                if ((cflags & 0x0020u) == 0) break;
            }
            if (have_instr) {
                uint16_t ilen = 0;
                if (!read_255_uint16(&r_glyf, &ilen)) return false;
                bw_u16(&gw, ilen);
                if (r_inst.pos + ilen > r_inst.len) return false;
                bw_bytes(&gw, r_inst.buf + r_inst.pos, ilen);
                r_inst.pos += ilen;
            }
            bw_align4(&gw);
        } else {
            /* Simple glyph */
            if (nc > 32) return false;
            uint16_t total_pts = 0;
            for (int c = 0; c < nc; c++) {
                uint16_t npts = 0;
                if (!read_255_uint16(&r_np, &npts)) return false;
                total_pts += npts;
                end_pts[c] = (uint16_t)(total_pts - 1u);
            }
            if (total_pts > 256u) return false;

            int32_t cur_x = 0, cur_y = 0;
            int16_t cxmin = 32767, cymin = 32767, cxmax = -32768, cymax = -32768;
            for (uint16_t i = 0; i < total_pts; i++) {
                uint8_t fl = 0;
                if (!br_u8(&r_flag, &fl)) return false;
                int32_t dx = 0, dy = 0;
                if (!decode_triplet(fl, &r_glyf, &dx, &dy)) return false;
                cur_x += dx;
                cur_y += dy;
                xs[i] = dx;
                ys[i] = dy;
                if (cur_x < cxmin) cxmin = (int16_t)cur_x;
                if (cur_x > cxmax) cxmax = (int16_t)cur_x;
                if (cur_y < cymin) cymin = (int16_t)cur_y;
                if (cur_y > cymax) cymax = (int16_t)cur_y;

                uint8_t f = (fl & 0x80u) ? 0x00u : 0x01u; /* onCurve */
                if (dx == 0) f |= 0x10u;
                else if (dx >= -255 && dx <= 255) f |= (dx > 0 ? 0x12u : 0x02u);
                if (dy == 0) f |= 0x20u;
                else if (dy >= -255 && dy <= 255) f |= (dy > 0 ? 0x24u : 0x04u);
                sf_flags[i] = f;
            }
            if (!has_bbox) {
                bx0 = cxmin; by0 = cymin; bx1 = cxmax; by1 = cymax;
            }

            uint16_t ilen = 0;
            if (!read_255_uint16(&r_glyf, &ilen)) return false;
            if (r_inst.pos + ilen > r_inst.len) return false;

            bw_i16(&gw, nc);
            bw_i16(&gw, bx0); bw_i16(&gw, by0);
            bw_i16(&gw, bx1); bw_i16(&gw, by1);
            for (int c = 0; c < nc; c++) bw_u16(&gw, end_pts[c]);
            bw_u16(&gw, ilen);
            bw_bytes(&gw, r_inst.buf + r_inst.pos, ilen);
            r_inst.pos += ilen;

            for (uint16_t i = 0; i < total_pts; i++) bw_u8(&gw, sf_flags[i]);
            for (uint16_t i = 0; i < total_pts; i++) {
                int32_t dx = xs[i];
                if (dx == 0) continue;
                if (dx >= -255 && dx <= 255) bw_u8(&gw, (uint8_t)(dx > 0 ? dx : -dx));
                else bw_i16(&gw, (int16_t)dx);
            }
            for (uint16_t i = 0; i < total_pts; i++) {
                int32_t dy = ys[i];
                if (dy == 0) continue;
                if (dy >= -255 && dy <= 255) bw_u8(&gw, (uint8_t)(dy > 0 ? dy : -dy));
                else bw_i16(&gw, (int16_t)dy);
            }
            bw_align4(&gw);
        }
    }

    uint32_t g_end = (uint32_t)gw.pos;
    if (index_fmt == 0) {
        wbe16(loca_buf + (size_t)num_glyphs * 2u, (uint16_t)(g_end >> 1));
    } else {
        wbe32(loca_buf + (size_t)num_glyphs * 4u, g_end);
    }

    *out_glyf = glyf_buf;
    *out_glyf_len = gw.pos;
    *out_loca = loca_buf;
    *out_loca_len = loca_len;
    *out_num_glyphs = num_glyphs;
    *out_index_format = index_fmt;
    return true;
}

/* Generate a realistic 7-stream WOFF2 transformed glyf table for a procedural font */
size_t woff2_build_sample_transformed_glyf(
    uint16_t num_glyphs, uint16_t index_format, uint32_t seed,
    uint8_t *out_buf, size_t out_cap
) {
    uint8_t *b_nc   = (uint8_t *)glorp_malloc(num_glyphs * 2u + 16u);
    uint8_t *b_np   = (uint8_t *)glorp_malloc(num_glyphs * 16u + 16u);
    uint8_t *b_flag = (uint8_t *)glorp_malloc(num_glyphs * 48u + 16u);
    uint8_t *b_glyf = (uint8_t *)glorp_malloc(num_glyphs * 192u + 16u);
    uint8_t *b_comp = (uint8_t *)glorp_malloc(num_glyphs * 32u + 16u);
    size_t bitmap_len = (size_t)((num_glyphs + 31u) >> 5) * 4u;
    uint8_t *b_bbox = (uint8_t *)glorp_malloc(bitmap_len + num_glyphs * 8u + 16u);
    uint8_t *b_inst = (uint8_t *)glorp_malloc(num_glyphs * 32u + 16u);
    memset(b_bbox, 0, bitmap_len);

    ByteWriter w_nc, w_np, w_flag, w_glyf, w_comp, w_bbox, w_inst;
    bw_init(&w_nc,   b_nc,   num_glyphs * 2u + 16u);
    bw_init(&w_np,   b_np,   num_glyphs * 16u + 16u);
    bw_init(&w_flag, b_flag, num_glyphs * 48u + 16u);
    bw_init(&w_glyf, b_glyf, num_glyphs * 192u + 16u);
    bw_init(&w_comp, b_comp, num_glyphs * 32u + 16u);
    bw_init(&w_bbox, b_bbox + bitmap_len, num_glyphs * 8u + 16u);
    bw_init(&w_inst, b_inst, num_glyphs * 32u + 16u);

    uint64_t rng = 0x123456789ABCDEF0ULL ^ ((uint64_t)seed * 0x9E3779B97F4A7C15ULL);

    for (uint16_t gid = 0; gid < num_glyphs; gid++) {
        if (gid == 0) {
            /* Space / empty glyph */
            bw_i16(&w_nc, 0);
            continue;
        }
        if ((gid % 7u) == 6u && gid >= 7u) {
            /* Composite glyph referencing earlier simple glyphs */
            bw_i16(&w_nc, -1);
            b_bbox[gid >> 3] |= (uint8_t)(0x80u >> (gid & 7u));
            bw_i16(&w_bbox, 40);
            bw_i16(&w_bbox, -20);
            bw_i16(&w_bbox, 620);
            bw_i16(&w_bbox, 840);
            /* Component 0: ARGS_ARE_XY_VALUES | MORE_COMPONENTS */
            bw_u16(&w_comp, 0x0002u | 0x0020u);
            bw_u16(&w_comp, (uint16_t)(gid - 3u));
            bw_u8(&w_comp, 0);
            bw_u8(&w_comp, 0);
            /* Component 1: ARGS_ARE_XY_VALUES | WE_HAVE_A_SCALE */
            bw_u16(&w_comp, 0x0002u | 0x0008u);
            bw_u16(&w_comp, 1u);
            bw_u8(&w_comp, 95);
            bw_u8(&w_comp, 120);
            bw_i16(&w_comp, 8192); /* 0.5 scale in F2Dot14 */
            continue;
        }

        /* Simple 2-contour hinted glyph */
        bw_i16(&w_nc, 2);
        write_255_uint16(&w_np, 10);
        write_255_uint16(&w_np, 6);

        int32_t prev_x = 0, prev_y = 0;
        int32_t base_w = 420 + (int32_t)(glorp_splitmix64(&rng) % 240u);
        int32_t base_h = 650 + (int32_t)(glorp_splitmix64(&rng) % 140u);
        const int32_t ox[10] = { 40, base_w/2, base_w, base_w+25, base_w, base_w/2, 40, 20, 40, 30 };
        const int32_t oy[10] = { 0,  -20,      0,      base_h/2,  base_h, base_h+15, base_h, 2*base_h/3, base_h/2, base_h/4 };
        for (int i = 0; i < 10; i++) {
            int32_t jx = ox[i] + (int32_t)(glorp_splitmix64(&rng) % 17u) - 8;
            int32_t jy = oy[i] + (int32_t)(glorp_splitmix64(&rng) % 17u) - 8;
            encode_triplet(jx - prev_x, jy - prev_y, (i & 1) == 0 ? 1 : 0, &w_flag, &w_glyf);
            prev_x = jx;
            prev_y = jy;
        }
        const int32_t ix[6] = { 120, base_w-90, base_w-90, (base_w+30)/2, 120, 110 };
        const int32_t iy[6] = { 100, 100,       base_h-110, base_h-95,    base_h-110, base_h/2 };
        for (int i = 0; i < 6; i++) {
            encode_triplet(ix[i] - prev_x, iy[i] - prev_y, (i % 3) != 2 ? 1 : 0, &w_flag, &w_glyf);
            prev_x = ix[i];
            prev_y = iy[i];
        }

        /* Add 8 bytes of TrueType hinting instructions */
        uint16_t ilen = (gid & 1u) ? 8u : 4u;
        write_255_uint16(&w_glyf, ilen);
        for (uint16_t k = 0; k < ilen; k++) {
            bw_u8(&w_inst, (uint8_t)(0xB0u + ((gid + k) & 7u)));
        }
    }

    ByteWriter out;
    bw_init(&out, out_buf, out_cap);
    bw_u32(&out, 0x00000000u);
    bw_u16(&out, num_glyphs);
    bw_u16(&out, index_format);
    bw_u32(&out, (uint32_t)w_nc.pos);
    bw_u32(&out, (uint32_t)w_np.pos);
    bw_u32(&out, (uint32_t)w_flag.pos);
    bw_u32(&out, (uint32_t)w_glyf.pos);
    bw_u32(&out, (uint32_t)w_comp.pos);
    bw_u32(&out, (uint32_t)(bitmap_len + w_bbox.pos));
    bw_u32(&out, (uint32_t)w_inst.pos);

    bw_bytes(&out, b_nc, w_nc.pos);
    bw_bytes(&out, b_np, w_np.pos);
    bw_bytes(&out, b_flag, w_flag.pos);
    bw_bytes(&out, b_glyf, w_glyf.pos);
    bw_bytes(&out, b_comp, w_comp.pos);
    bw_bytes(&out, b_bbox, bitmap_len + w_bbox.pos);
    bw_bytes(&out, b_inst, w_inst.pos);
    return out.pos;
}
