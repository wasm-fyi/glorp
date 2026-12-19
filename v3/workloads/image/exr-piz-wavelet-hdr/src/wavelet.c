#include "piz.h"
#include <string.h>

void piz_bitmap_from_data(const uint16_t *data, size_t n, uint8_t *bitmap, uint16_t *min_non_zero, uint16_t *max_non_zero) {
    memset(bitmap, 0, BITMAP_SIZE);
    for (size_t i = 0; i < n; i++) {
        uint16_t v = data[i];
        bitmap[v >> 3] |= (uint8_t)(1u << (v & 7u));
    }
    bitmap[0] &= (uint8_t)~1u; /* zero is implicit */

    uint16_t min_nz = BITMAP_SIZE - 1;
    uint16_t max_nz = 0;
    for (uint16_t i = 0; i < BITMAP_SIZE; i++) {
        if (bitmap[i]) {
            if (min_nz > i) min_nz = i;
            if (max_nz < i) max_nz = i;
        }
    }
    *min_non_zero = min_nz;
    *max_non_zero = max_nz;
}

uint16_t piz_forward_lut_from_bitmap(const uint8_t *bitmap, uint16_t *lut) {
    int k = 0;
    for (int i = 0; i < USHORT_RANGE; i++) {
        if ((i == 0) || (bitmap[i >> 3] & (1u << (i & 7)))) {
            lut[i] = (uint16_t)(k++);
        } else {
            lut[i] = 0;
        }
    }
    return (uint16_t)(k - 1);
}

uint16_t piz_reverse_lut_from_bitmap(const uint8_t *bitmap, uint16_t *lut) {
    int k = 0;
    for (int i = 0; i < USHORT_RANGE; i++) {
        if ((i == 0) || (bitmap[i >> 3] & (1u << (i & 7)))) {
            lut[k++] = (uint16_t)i;
        }
    }
    uint16_t max_val = (uint16_t)(k - 1);
    while (k < USHORT_RANGE) {
        lut[k++] = 0;
    }
    return max_val;
}

void piz_apply_lut(const uint16_t *lut, uint16_t *data, size_t n) {
    for (size_t i = 0; i < n; i++) {
        data[i] = lut[data[i]];
    }
}

/* OpenEXR 14-bit & 16-bit reversible Haar wavelet lifting kernels */
#define NBITS 16
#define A_OFFSET (1 << (NBITS - 1))
#define M_OFFSET (1 << NBITS)
#define MOD_MASK (M_OFFSET - 1)

static inline void wenc14(uint16_t a, uint16_t b, uint16_t *l, uint16_t *h) {
    int16_t as = (int16_t)a;
    int16_t bs = (int16_t)b;
    int16_t ms = (as + bs) >> 1;
    int16_t ds = as - bs;
    *l = (uint16_t)ms;
    *h = (uint16_t)ds;
}

static inline void wdec14(uint16_t l, uint16_t h, uint16_t *a, uint16_t *b) {
    int16_t ls = (int16_t)l;
    int16_t hs = (int16_t)h;
    int hi = hs;
    int ai = ls + (hi & 1) + (hi >> 1);
    int16_t as = (int16_t)ai;
    int16_t bs = (int16_t)(ai - hi);
    *a = (uint16_t)as;
    *b = (uint16_t)bs;
}

static inline void wenc16(uint16_t a, uint16_t b, uint16_t *l, uint16_t *h) {
    int ao = (a + A_OFFSET) & MOD_MASK;
    int m = ((ao + b) >> 1);
    int d = ao - b;
    if (d < 0) m = (m + A_OFFSET) & MOD_MASK;
    d &= MOD_MASK;
    *l = (uint16_t)m;
    *h = (uint16_t)d;
}

static inline void wdec16(uint16_t l, uint16_t h, uint16_t *a, uint16_t *b) {
    int m = l;
    int d = h;
    int bb = (m - (d >> 1)) & MOD_MASK;
    int aa = (d + bb - A_OFFSET) & MOD_MASK;
    *b = (uint16_t)bb;
    *a = (uint16_t)aa;
}

void piz_wav2_encode(uint16_t *in, int nx, int ox, int ny, int oy, uint16_t mx) {
    int w14 = (mx < (1 << 14)) ? 1 : 0;
    int n = (nx > ny) ? ny : nx;
    int p = 1;
    int p2 = 2;

    while (p2 <= n) {
        uint16_t *py = in;
        uint16_t *ey = in + oy * (ny - p2);
        int oy1 = oy * p;
        int oy2 = oy * p2;
        int ox1 = ox * p;
        int ox2 = ox * p2;
        uint16_t i00, i01, i10, i11;

        for (; py <= ey; py += oy2) {
            uint16_t *px = py;
            uint16_t *ex = py + ox * (nx - p2);

            for (; px <= ex; px += ox2) {
                uint16_t *p01 = px + ox1;
                uint16_t *p10 = px + oy1;
                uint16_t *p11 = p10 + ox1;

                if (w14) {
                    wenc14(*px, *p01, &i00, &i01);
                    wenc14(*p10, *p11, &i10, &i11);
                    wenc14(i00, i10, px, p10);
                    wenc14(i01, i11, p01, p11);
                } else {
                    wenc16(*px, *p01, &i00, &i01);
                    wenc16(*p10, *p11, &i10, &i11);
                    wenc16(i00, i10, px, p10);
                    wenc16(i01, i11, p01, p11);
                }
            }

            if (nx & p) {
                uint16_t *p10 = px + oy1;
                if (w14) wenc14(*px, *p10, &i00, p10);
                else     wenc16(*px, *p10, &i00, p10);
                *px = i00;
            }
        }

        if (ny & p) {
            uint16_t *px = py;
            uint16_t *ex = py + ox * (nx - p2);
            for (; px <= ex; px += ox2) {
                uint16_t *p01 = px + ox1;
                if (w14) wenc14(*px, *p01, &i00, p01);
                else     wenc16(*px, *p01, &i00, p01);
                *px = i00;
            }
        }

        p = p2;
        p2 <<= 1;
    }
}

void piz_wav2_decode(uint16_t *in, int nx, int ox, int ny, int oy, uint16_t mx) {
    int w14 = (mx < (1 << 14)) ? 1 : 0;
    int n = (nx > ny) ? ny : nx;
    int p = 1;
    int p2;

    while (p <= n) p <<= 1;
    p >>= 1;
    p2 = p;
    p >>= 1;

    while (p >= 1) {
        uint16_t *py = in;
        uint16_t *ey = in + oy * (ny - p2);
        int oy1 = oy * p;
        int oy2 = oy * p2;
        int ox1 = ox * p;
        int ox2 = ox * p2;
        uint16_t i00, i01, i10, i11;

        for (; py <= ey; py += oy2) {
            uint16_t *px = py;
            uint16_t *ex = py + ox * (nx - p2);

            for (; px <= ex; px += ox2) {
                uint16_t *p01 = px + ox1;
                uint16_t *p10 = px + oy1;
                uint16_t *p11 = p10 + ox1;

                if (w14) {
                    wdec14(*px, *p10, &i00, &i10);
                    wdec14(*p01, *p11, &i01, &i11);
                    wdec14(i00, i01, px, p01);
                    wdec14(i10, i11, p10, p11);
                } else {
                    wdec16(*px, *p10, &i00, &i10);
                    wdec16(*p01, *p11, &i01, &i11);
                    wdec16(i00, i01, px, p01);
                    wdec16(i10, i11, p10, p11);
                }
            }

            if (nx & p) {
                uint16_t *p10 = px + oy1;
                if (w14) wdec14(*px, *p10, &i00, p10);
                else     wdec16(*px, *p10, &i00, p10);
                *px = i00;
            }
        }

        if (ny & p) {
            uint16_t *px = py;
            uint16_t *ex = py + ox * (nx - p2);
            for (; px <= ex; px += ox2) {
                uint16_t *p01 = px + ox1;
                if (w14) wdec14(*px, *p01, &i00, p01);
                else     wdec16(*px, *p01, &i00, p01);
                *px = i00;
            }
        }

        p2 = p;
        p >>= 1;
    }
}
