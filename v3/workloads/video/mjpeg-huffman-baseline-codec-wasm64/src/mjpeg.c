#include "mjpeg.h"
#include "dct_quant.h"
#include "huffman.h"
#include "glorp_shim.h"

#include <string.h>

static inline uint8_t clamp_u8(int32_t v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return (uint8_t)v;
}

static inline void write_be16(uint8_t* dst, uint16_t v) {
    dst[0] = (uint8_t)(v >> 8);
    dst[1] = (uint8_t)(v & 0xFFu);
}

static inline uint16_t read_be16(const uint8_t* src) {
    return (uint16_t)(((uint16_t)src[0] << 8) | src[1]);
}

static void encode_block(MjpegBitWriter* bw, const int16_t block[64], const uint8_t qtable[64],
                         const MjpegHuffEnc* dc_huff, const MjpegHuffEnc* ac_huff,
                         int16_t* prev_dc) {
    int16_t coeffs[64];
    int16_t zz[64];
    mjpeg_fdct_8x8(block, coeffs);
    mjpeg_quantize_zigzag(coeffs, qtable, zz);

    /* Differential DC coding */
    int16_t diff = (int16_t)(zz[0] - *prev_dc);
    *prev_dc = zz[0];
    int dc_cat = mjpeg_vli_category(diff);
    mjpeg_bw_put_bits(bw, dc_huff->code[dc_cat], dc_huff->len[dc_cat]);
    if (dc_cat > 0) {
        uint32_t vli = (diff > 0) ? (uint32_t)diff : (uint32_t)(diff + ((1 << dc_cat) - 1));
        mjpeg_bw_put_bits(bw, vli, dc_cat);
    }

    /* AC zero-run-length encoding */
    int zero_run = 0;
    for (int i = 1; i < 64; i++) {
        int16_t v = zz[i];
        if (v == 0) {
            zero_run++;
        } else {
            while (zero_run >= 16) {
                mjpeg_bw_put_bits(bw, ac_huff->code[0xF0], ac_huff->len[0xF0]); /* ZRL */
                zero_run -= 16;
            }
            int cat = mjpeg_vli_category(v);
            uint8_t rle_sym = (uint8_t)((zero_run << 4) | cat);
            mjpeg_bw_put_bits(bw, ac_huff->code[rle_sym], ac_huff->len[rle_sym]);
            uint32_t vli = (v > 0) ? (uint32_t)v : (uint32_t)(v + ((1 << cat) - 1));
            mjpeg_bw_put_bits(bw, vli, cat);
            zero_run = 0;
        }
    }
    if (zero_run > 0) {
        mjpeg_bw_put_bits(bw, ac_huff->code[0x00], ac_huff->len[0x00]); /* EOB */
    }
}

static int decode_block(MjpegBitReader* br, const uint8_t qtable[64],
                        const MjpegHuffDec* dc_huff, const MjpegHuffDec* ac_huff,
                        int16_t* prev_dc, uint8_t out_pixels[64]) {
    int16_t zz[64];
    memset(zz, 0, sizeof(zz));

    int dc_cat = mjpeg_br_decode_huff(br, dc_huff);
    if (dc_cat < 0 || dc_cat > 11) return -1;
    int16_t diff = 0;
    if (dc_cat > 0) {
        int bits = mjpeg_br_get_bits(br, dc_cat);
        diff = mjpeg_vli_extend(bits, dc_cat);
    }
    int16_t dc = (int16_t)(*prev_dc + diff);
    *prev_dc = dc;
    zz[0] = dc;

    int k = 1;
    while (k < 64) {
        int sym = mjpeg_br_decode_huff(br, ac_huff);
        if (sym < 0) return -1;
        if (sym == 0x00) break; /* EOB */
        int run = (sym >> 4) & 0x0F;
        int cat = sym & 0x0F;
        if (cat == 0) {
            if (run != 15) return -1;
            k += 16;
            continue;
        }
        k += run;
        if (k >= 64) return -1;
        int bits = mjpeg_br_get_bits(br, cat);
        zz[k++] = mjpeg_vli_extend(bits, cat);
    }

    int16_t coeffs[64];
    mjpeg_dequantize_zigzag(zz, qtable, coeffs);
    mjpeg_idct_8x8(coeffs, out_pixels);
    return 0;
}

static size_t emit_dht(uint8_t* dst, size_t cap, uint8_t tc_th, const MjpegHuffSpec* spec) {
    size_t need = 2 + 2 + 1 + 16 + spec->num_vals;
    if (need > cap) return 0;
    dst[0] = 0xFF; dst[1] = 0xC4;
    write_be16(dst + 2, (uint16_t)(need - 2));
    dst[4] = tc_th;
    memcpy(dst + 5, spec->bits, 16);
    memcpy(dst + 21, spec->vals, spec->num_vals);
    return need;
}

static size_t emit_dqt(uint8_t* dst, size_t cap, uint8_t tq, const uint8_t q[64]) {
    size_t need = 2 + 2 + 1 + 64;
    if (need > cap) return 0;
    dst[0] = 0xFF; dst[1] = 0xDB;
    write_be16(dst + 2, (uint16_t)(need - 2));
    dst[4] = tq;
    for (int i = 0; i < 64; i++) {
        dst[5 + i] = q[MJPEG_ZIGZAG[i]];
    }
    return need;
}

size_t mjpeg_encode_rgb24(const uint8_t* rgb, const MjpegEncodeParams* params,
                          uint8_t* out_jpeg, size_t out_cap) {
    if (!rgb || !params || !out_jpeg || params->width == 0 || params->height == 0) return 0;
    const uint16_t w = params->width;
    const uint16_t h = params->height;
    const int is_420 = (params->subsampling == MJPEG_420);
    const int h_samp = 2;
    const int v_samp = is_420 ? 2 : 1;

    uint8_t q_luma[64], q_chroma[64];
    mjpeg_build_quant_table(q_luma, 0, params->quality);
    mjpeg_build_quant_table(q_chroma, 1, params->quality);

    MjpegHuffEnc dc_y, ac_y, dc_c, ac_c;
    mjpeg_huff_build_enc(&dc_y, MJPEG_STD_DC_LUMA.bits, MJPEG_STD_DC_LUMA.vals);
    mjpeg_huff_build_enc(&ac_y, MJPEG_STD_AC_LUMA.bits, MJPEG_STD_AC_LUMA.vals);
    mjpeg_huff_build_enc(&dc_c, MJPEG_STD_DC_CHROMA.bits, MJPEG_STD_DC_CHROMA.vals);
    mjpeg_huff_build_enc(&ac_c, MJPEG_STD_AC_CHROMA.bits, MJPEG_STD_AC_CHROMA.vals);

    /* Convert RGB24 -> YCbCr full-resolution planes (zero-overhead clamped edge indexing) */
    const size_t npix = (size_t)w * h;
    uint8_t* y_plane  = (uint8_t*)glorp_malloc(npix);
    uint8_t* cb_plane = (uint8_t*)glorp_malloc(npix);
    uint8_t* cr_plane = (uint8_t*)glorp_malloc(npix);
    if (!y_plane || !cb_plane || !cr_plane) {
        glorp_free(cr_plane); glorp_free(cb_plane); glorp_free(y_plane);
        return 0;
    }

    for (size_t i = 0; i < npix; i++) {
        int32_t r = rgb[i * 3 + 0];
        int32_t g = rgb[i * 3 + 1];
        int32_t b = rgb[i * 3 + 2];
        int32_t y  = ( 77 * r + 150 * g +  29 * b + 128) >> 8;
        int32_t cb = ((-43 * r -  85 * g + 128 * b + 128) >> 8) + 128;
        int32_t cr = ((128 * r - 107 * g -  21 * b + 128) >> 8) + 128;
        y_plane[i]  = clamp_u8(y);
        cb_plane[i] = clamp_u8(cb);
        cr_plane[i] = clamp_u8(cr);
    }

    size_t pos = 0;
    if (out_cap < 512) goto fail;

    /* SOI */
    out_jpeg[pos++] = 0xFF; out_jpeg[pos++] = 0xD8;

    /* APP0 JFIF */
    static const uint8_t APP0_JFIF[18] = {
        0xFF, 0xE0, 0x00, 0x10, 'J','F','I','F',0x00, 0x01,0x01, 0x00, 0x00,0x01, 0x00,0x01, 0x00,0x00
    };
    memcpy(out_jpeg + pos, APP0_JFIF, sizeof(APP0_JFIF));
    pos += sizeof(APP0_JFIF);

    /* DQT */
    size_t n = emit_dqt(out_jpeg + pos, out_cap - pos, 0x00, q_luma);
    if (!n) goto fail;
    pos += n;
    n = emit_dqt(out_jpeg + pos, out_cap - pos, 0x01, q_chroma);
    if (!n) goto fail;
    pos += n;

    /* SOF0 */
    if (out_cap - pos < 19) goto fail;
    out_jpeg[pos++] = 0xFF; out_jpeg[pos++] = 0xC0;
    write_be16(out_jpeg + pos, 17); pos += 2;
    out_jpeg[pos++] = 8; /* precision */
    write_be16(out_jpeg + pos, h); pos += 2;
    write_be16(out_jpeg + pos, w); pos += 2;
    out_jpeg[pos++] = 3; /* components */
    out_jpeg[pos++] = 1; out_jpeg[pos++] = (uint8_t)((h_samp << 4) | v_samp); out_jpeg[pos++] = 0;
    out_jpeg[pos++] = 2; out_jpeg[pos++] = 0x11; out_jpeg[pos++] = 1;
    out_jpeg[pos++] = 3; out_jpeg[pos++] = 0x11; out_jpeg[pos++] = 1;

    /* DHT */
    n = emit_dht(out_jpeg + pos, out_cap - pos, 0x00, &MJPEG_STD_DC_LUMA);   if (!n) goto fail; pos += n;
    n = emit_dht(out_jpeg + pos, out_cap - pos, 0x10, &MJPEG_STD_AC_LUMA);   if (!n) goto fail; pos += n;
    n = emit_dht(out_jpeg + pos, out_cap - pos, 0x01, &MJPEG_STD_DC_CHROMA); if (!n) goto fail; pos += n;
    n = emit_dht(out_jpeg + pos, out_cap - pos, 0x11, &MJPEG_STD_AC_CHROMA); if (!n) goto fail; pos += n;

    /* SOS */
    if (out_cap - pos < 14) goto fail;
    out_jpeg[pos++] = 0xFF; out_jpeg[pos++] = 0xDA;
    write_be16(out_jpeg + pos, 12); pos += 2;
    out_jpeg[pos++] = 3;
    out_jpeg[pos++] = 1; out_jpeg[pos++] = 0x00;
    out_jpeg[pos++] = 2; out_jpeg[pos++] = 0x11;
    out_jpeg[pos++] = 3; out_jpeg[pos++] = 0x11;
    out_jpeg[pos++] = 0; out_jpeg[pos++] = 63; out_jpeg[pos++] = 0;

    MjpegBitWriter bw;
    mjpeg_bw_init(&bw, out_jpeg + pos, out_cap - pos);

    const uint16_t mcu_w = (uint16_t)(8 * h_samp);
    const uint16_t mcu_h = (uint16_t)(8 * v_samp);
    const uint16_t mcus_x = (uint16_t)((w + mcu_w - 1) / mcu_w);
    const uint16_t mcus_y = (uint16_t)((h + mcu_h - 1) / mcu_h);

    int16_t prev_dc_y = 0, prev_dc_cb = 0, prev_dc_cr = 0;
    int16_t blk[64];

    for (uint16_t my = 0; my < mcus_y; my++) {
        for (uint16_t mx = 0; mx < mcus_x; mx++) {
            uint16_t base_x = (uint16_t)(mx * mcu_w);
            uint16_t base_y = (uint16_t)(my * mcu_h);

            /* Y blocks */
            for (int vy = 0; vy < v_samp; vy++) {
                for (int hx = 0; hx < h_samp; hx++) {
                    for (int r = 0; r < 8; r++) {
                        uint16_t py = (uint16_t)(base_y + vy * 8 + r);
                        if (py >= h) py = (uint16_t)(h - 1);
                        for (int c = 0; c < 8; c++) {
                            uint16_t px = (uint16_t)(base_x + hx * 8 + c);
                            if (px >= w) px = (uint16_t)(w - 1);
                            blk[r * 8 + c] = (int16_t)((int)y_plane[(size_t)py * w + px] - 128);
                        }
                    }
                    encode_block(&bw, blk, q_luma, &dc_y, &ac_y, &prev_dc_y);
                }
            }

            /* Subsampled Cb block */
            for (int r = 0; r < 8; r++) {
                for (int c = 0; c < 8; c++) {
                    int32_t sum = 0;
                    for (int sy = 0; sy < v_samp; sy++) {
                        uint16_t py = (uint16_t)(base_y + r * v_samp + sy);
                        if (py >= h) py = (uint16_t)(h - 1);
                        for (int sx = 0; sx < h_samp; sx++) {
                            uint16_t px = (uint16_t)(base_x + c * h_samp + sx);
                            if (px >= w) px = (uint16_t)(w - 1);
                            sum += cb_plane[(size_t)py * w + px];
                        }
                    }
                    int32_t avg = sum / (h_samp * v_samp);
                    blk[r * 8 + c] = (int16_t)(avg - 128);
                }
            }
            encode_block(&bw, blk, q_chroma, &dc_c, &ac_c, &prev_dc_cb);

            /* Subsampled Cr block */
            for (int r = 0; r < 8; r++) {
                for (int c = 0; c < 8; c++) {
                    int32_t sum = 0;
                    for (int sy = 0; sy < v_samp; sy++) {
                        uint16_t py = (uint16_t)(base_y + r * v_samp + sy);
                        if (py >= h) py = (uint16_t)(h - 1);
                        for (int sx = 0; sx < h_samp; sx++) {
                            uint16_t px = (uint16_t)(base_x + c * h_samp + sx);
                            if (px >= w) px = (uint16_t)(w - 1);
                            sum += cr_plane[(size_t)py * w + px];
                        }
                    }
                    int32_t avg = sum / (h_samp * v_samp);
                    blk[r * 8 + c] = (int16_t)(avg - 128);
                }
            }
            encode_block(&bw, blk, q_chroma, &dc_c, &ac_c, &prev_dc_cr);
        }
    }

    mjpeg_bw_flush(&bw);
    if (bw.overflow) goto fail;
    pos += bw.pos;
    if (out_cap - pos < 2) goto fail;
    out_jpeg[pos++] = 0xFF; out_jpeg[pos++] = 0xD9; /* EOI */

    glorp_free(cr_plane); glorp_free(cb_plane); glorp_free(y_plane);
    return pos;

fail:
    glorp_free(cr_plane); glorp_free(cb_plane); glorp_free(y_plane);
    return 0;
}

int mjpeg_decode_rgb24(const uint8_t* jpeg, size_t jpeg_len,
                       uint8_t* out_rgb, size_t out_cap,
                       uint16_t* out_width, uint16_t* out_height,
                       MjpegSubsampling* out_subsampling) {
    if (!jpeg || jpeg_len < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) return -1;

    uint8_t qtables[4][64];
    int q_valid[4] = {0, 0, 0, 0};
    MjpegHuffDec dc_tables[2], ac_tables[2];
    int dc_valid[2] = {0, 0};
    int ac_valid[2] = {0, 0};

    uint16_t w = 0, h = 0;
    uint8_t comp_id[3] = {0, 0, 0};
    uint8_t comp_h[3] = {0, 0, 0};
    uint8_t comp_v[3] = {0, 0, 0};
    uint8_t comp_qt[3] = {0, 0, 0};
    int saw_sof0 = 0;

    size_t pos = 2;
    while (pos + 2 <= jpeg_len) {
        if (jpeg[pos] != 0xFF) return -2;
        while (pos < jpeg_len && jpeg[pos] == 0xFF) pos++;
        if (pos >= jpeg_len) return -2;
        uint8_t marker = jpeg[pos++];

        if (marker == 0xD9) return -3; /* EOI before SOS */
        if (marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7)) continue;

        if (pos + 2 > jpeg_len) return -4;
        uint16_t seg_len = read_be16(jpeg + pos);
        if (seg_len < 2 || pos + seg_len > jpeg_len) return -5;
        const uint8_t* seg = jpeg + pos + 2;
        size_t body_len = (size_t)seg_len - 2;
        pos += seg_len;

        if (marker == 0xDB) { /* DQT */
            size_t off = 0;
            while (off + 65 <= body_len) {
                uint8_t pq_tq = seg[off++];
                uint8_t tq = pq_tq & 0x0F;
                if ((pq_tq >> 4) != 0 || tq >= 4) return -6;
                for (int i = 0; i < 64; i++) {
                    qtables[tq][MJPEG_ZIGZAG[i]] = seg[off + i];
                }
                q_valid[tq] = 1;
                off += 64;
            }
        } else if (marker == 0xC0) { /* SOF0 */
            if (body_len < 15) return -7;
            if (seg[0] != 8) return -7;
            h = read_be16(seg + 1);
            w = read_be16(seg + 3);
            uint8_t ncomp = seg[5];
            if (ncomp != 3 || w == 0 || h == 0) return -8;
            for (int c = 0; c < 3; c++) {
                comp_id[c] = seg[6 + c * 3];
                uint8_t hv = seg[6 + c * 3 + 1];
                comp_h[c] = hv >> 4;
                comp_v[c] = hv & 0x0F;
                comp_qt[c] = seg[6 + c * 3 + 2];
                if (comp_qt[c] >= 4) return -9;
            }
            saw_sof0 = 1;
        } else if (marker == 0xC4) { /* DHT */
            size_t off = 0;
            while (off + 17 <= body_len) {
                uint8_t tc_th = seg[off++];
                uint8_t tc = tc_th >> 4;
                uint8_t th = tc_th & 0x0F;
                if (th >= 2 || tc >= 2) return -10;
                const uint8_t* bits = seg + off;
                off += 16;
                size_t cnt = 0;
                for (int i = 0; i < 16; i++) cnt += bits[i];
                if (off + cnt > body_len) return -11;
                MjpegHuffDec* target = (tc == 0) ? &dc_tables[th] : &ac_tables[th];
                if (mjpeg_huff_build_dec(target, bits, seg + off, cnt) != 0) return -12;
                if (tc == 0) dc_valid[th] = 1; else ac_valid[th] = 1;
                off += cnt;
            }
        } else if (marker == 0xDA) { /* SOS */
            if (!saw_sof0 || body_len < 10) return -13;
            uint8_t ncomp = seg[0];
            if (ncomp != 3) return -13;
            uint8_t scan_dc[3] = {0, 1, 1};
            uint8_t scan_ac[3] = {0, 1, 1};
            for (int c = 0; c < 3; c++) {
                uint8_t cid = seg[1 + c * 2];
                uint8_t td_ta = seg[1 + c * 2 + 1];
                int idx = (cid == comp_id[0]) ? 0 : ((cid == comp_id[1]) ? 1 : 2);
                scan_dc[idx] = td_ta >> 4;
                scan_ac[idx] = td_ta & 0x0F;
                if (scan_dc[idx] >= 2 || scan_ac[idx] >= 2) return -14;
                if (!dc_valid[scan_dc[idx]] || !ac_valid[scan_ac[idx]] || !q_valid[comp_qt[idx]]) return -15;
            }

            if ((size_t)w * h * 3u > out_cap) return -16;
            const int h_samp = comp_h[0];
            const int v_samp = comp_v[0];
            if (h_samp != 2 || (v_samp != 1 && v_samp != 2) ||
                comp_h[1] != 1 || comp_v[1] != 1 || comp_h[2] != 1 || comp_v[2] != 1) {
                return -17;
            }

            const size_t npix = (size_t)w * h;
            uint8_t* y_plane  = (uint8_t*)glorp_malloc(npix);
            uint8_t* cb_plane = (uint8_t*)glorp_malloc(npix);
            uint8_t* cr_plane = (uint8_t*)glorp_malloc(npix);
            if (!y_plane || !cb_plane || !cr_plane) {
                glorp_free(cr_plane); glorp_free(cb_plane); glorp_free(y_plane);
                return -18;
            }

            MjpegBitReader br;
            mjpeg_br_init(&br, jpeg + pos, jpeg_len - pos);

            const uint16_t mcu_w = (uint16_t)(8 * h_samp);
            const uint16_t mcu_h = (uint16_t)(8 * v_samp);
            const uint16_t mcus_x = (uint16_t)((w + mcu_w - 1) / mcu_w);
            const uint16_t mcus_y = (uint16_t)((h + mcu_h - 1) / mcu_h);

            int16_t prev_dc[3] = {0, 0, 0};
            uint8_t blk_out[64];
            int err = 0;

            for (uint16_t my = 0; my < mcus_y && !err; my++) {
                for (uint16_t mx = 0; mx < mcus_x && !err; mx++) {
                    uint16_t base_x = (uint16_t)(mx * mcu_w);
                    uint16_t base_y = (uint16_t)(my * mcu_h);

                    for (int vy = 0; vy < v_samp && !err; vy++) {
                        for (int hx = 0; hx < h_samp && !err; hx++) {
                            if (decode_block(&br, qtables[comp_qt[0]],
                                             &dc_tables[scan_dc[0]], &ac_tables[scan_ac[0]],
                                             &prev_dc[0], blk_out) != 0) {
                                err = -19;
                                break;
                            }
                            for (int r = 0; r < 8; r++) {
                                uint16_t py = (uint16_t)(base_y + vy * 8 + r);
                                if (py >= h) continue;
                                for (int c = 0; c < 8; c++) {
                                    uint16_t px = (uint16_t)(base_x + hx * 8 + c);
                                    if (px < w) y_plane[(size_t)py * w + px] = blk_out[r * 8 + c];
                                }
                            }
                        }
                    }

                    if (!err && decode_block(&br, qtables[comp_qt[1]],
                                             &dc_tables[scan_dc[1]], &ac_tables[scan_ac[1]],
                                             &prev_dc[1], blk_out) != 0) {
                        err = -20;
                    }
                    if (!err) {
                        for (int r = 0; r < 8; r++) {
                            for (int sy = 0; sy < v_samp; sy++) {
                                uint16_t py = (uint16_t)(base_y + r * v_samp + sy);
                                if (py >= h) continue;
                                for (int c = 0; c < 8; c++) {
                                    for (int sx = 0; sx < h_samp; sx++) {
                                        uint16_t px = (uint16_t)(base_x + c * h_samp + sx);
                                        if (px < w) cb_plane[(size_t)py * w + px] = blk_out[r * 8 + c];
                                    }
                                }
                            }
                        }
                    }

                    if (!err && decode_block(&br, qtables[comp_qt[2]],
                                             &dc_tables[scan_dc[2]], &ac_tables[scan_ac[2]],
                                             &prev_dc[2], blk_out) != 0) {
                        err = -21;
                    }
                    if (!err) {
                        for (int r = 0; r < 8; r++) {
                            for (int sy = 0; sy < v_samp; sy++) {
                                uint16_t py = (uint16_t)(base_y + r * v_samp + sy);
                                if (py >= h) continue;
                                for (int c = 0; c < 8; c++) {
                                    for (int sx = 0; sx < h_samp; sx++) {
                                        uint16_t px = (uint16_t)(base_x + c * h_samp + sx);
                                        if (px < w) cr_plane[(size_t)py * w + px] = blk_out[r * 8 + c];
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if (!err) {
                for (size_t i = 0; i < npix; i++) {
                    int32_t y  = y_plane[i];
                    int32_t cb = (int32_t)cb_plane[i] - 128;
                    int32_t cr = (int32_t)cr_plane[i] - 128;
                    int32_t r = y + ((359 * cr + 128) >> 8);
                    int32_t g = y - (( 88 * cb + 183 * cr + 128) >> 8);
                    int32_t b = y + ((454 * cb + 128) >> 8);
                    out_rgb[i * 3 + 0] = clamp_u8(r);
                    out_rgb[i * 3 + 1] = clamp_u8(g);
                    out_rgb[i * 3 + 2] = clamp_u8(b);
                }
                if (out_width) *out_width = w;
                if (out_height) *out_height = h;
                if (out_subsampling) *out_subsampling = (v_samp == 2) ? MJPEG_420 : MJPEG_422;
            }

            glorp_free(cr_plane); glorp_free(cb_plane); glorp_free(y_plane);
            return err;
        }
    }
    return -22;
}
