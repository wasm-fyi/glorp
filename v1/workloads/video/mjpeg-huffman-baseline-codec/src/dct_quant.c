#include "dct_quant.h"

/* ITU-T T.81 Figure A.6 zigzag scan order */
const uint8_t MJPEG_ZIGZAG[64] = {
     0,  1,  8, 16,  9,  2,  3, 10,
    17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63
};

/* ITU-T T.81 Annex K.1 luminance & chrominance base quantization tables */
static const uint8_t STD_LUMA_Q[64] = {
    16, 11, 10, 16,  24,  40,  51,  61,
    12, 12, 14, 19,  26,  58,  60,  55,
    14, 13, 16, 24,  40,  57,  69,  56,
    14, 17, 22, 29,  51,  87,  80,  62,
    18, 22, 37, 56,  68, 109, 103,  77,
    24, 35, 55, 64,  81, 104, 113,  92,
    49, 64, 78, 87, 103, 121, 120, 101,
    72, 92, 95, 98, 112, 100, 103,  99
};

static const uint8_t STD_CHROMA_Q[64] = {
    17, 18, 24, 47, 99, 99, 99, 99,
    18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99,
    47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99
};

void mjpeg_build_quant_table(uint8_t out_q[64], int is_chroma, int quality) {
    if (quality < 1) quality = 1;
    if (quality > 100) quality = 100;
    int scale = (quality < 50) ? (5000 / quality) : (200 - quality * 2);
    const uint8_t* base = is_chroma ? STD_CHROMA_Q : STD_LUMA_Q;
    for (int i = 0; i < 64; i++) {
        int v = ((int)base[i] * scale + 50) / 100;
        if (v < 1) v = 1;
        if (v > 255) v = 255;
        out_q[i] = (uint8_t)v;
    }
}

/* Fixed-point scaled Loeffler 8-point 1D DCT constants (Q12) */
#define W1 2841 /* 2048 * sqrt(2) * cos(1*pi/16) -> scaled */
#define W2 2676 /* 2048 * sqrt(2) * cos(2*pi/16) */
#define W3 2408
#define W5 1609
#define W6 1108
#define W7 565

/* Exact Q13 integer cosine table: round(cos((2*n+1)*k*pi/16) * c(k) * 8192) */
/* c(0) = 1/sqrt(2), c(k>0) = 1; overall 1D scale factor = 0.5 * 8192 */
static const int16_t DCT_COS_Q13[8][8] = {
    {  2896,  2896,  2896,  2896,  2896,  2896,  2896,  2896 },
    {  4017,  3406,  2276,   799,  -799, -2276, -3406, -4017 },
    {  3784,  1567, -1567, -3784, -3784, -1567,  1567,  3784 },
    {  3406,  -799, -4017, -2276,  2276,  4017,   799, -3406 },
    {  2896, -2896, -2896,  2896,  2896, -2896, -2896,  2896 },
    {  2276, -4017,   799,  3406, -3406,  -799,  4017, -2276 },
    {  1567, -3784,  3784, -1567, -1567,  3784, -3784,  1567 },
    {   799, -2276,  3406, -4017,  4017, -3406,  2276,  -799 }
};

void mjpeg_fdct_8x8(const int16_t pixels[64], int16_t coeffs[64]) {
    int32_t tmp[64];

    /* 1D DCT along rows (level shifted pixels in [-128, 127]) */
    for (int r = 0; r < 8; r++) {
        const int16_t* row = pixels + r * 8;
        for (int k = 0; k < 8; k++) {
            int32_t sum = 0;
            for (int n = 0; n < 8; n++) {
                sum += (int32_t)row[n] * (int32_t)DCT_COS_Q13[k][n];
            }
            /* Keep Q4 intermediate precision for column pass */
            tmp[r * 8 + k] = (sum + (1 << 8)) >> 9;
        }
    }

    /* 1D DCT along columns */
    for (int c = 0; c < 8; c++) {
        for (int k = 0; k < 8; k++) {
            int32_t sum = 0;
            for (int n = 0; n < 8; n++) {
                sum += tmp[n * 8 + c] * (int32_t)DCT_COS_Q13[k][n];
            }
            int32_t val = (sum >= 0) ? ((sum + (1 << 16)) >> 17) : -((-sum + (1 << 16)) >> 17);
            coeffs[k * 8 + c] = (int16_t)val;
        }
    }
}

void mjpeg_idct_8x8(const int16_t coeffs[64], uint8_t out_pixels[64]) {
    int32_t tmp[64];

    /* 1D IDCT along columns */
    for (int c = 0; c < 8; c++) {
        for (int n = 0; n < 8; n++) {
            int32_t sum = 0;
            for (int k = 0; k < 8; k++) {
                sum += (int32_t)coeffs[k * 8 + c] * (int32_t)DCT_COS_Q13[k][n];
            }
            tmp[n * 8 + c] = (sum + (1 << 8)) >> 9;
        }
    }

    /* 1D IDCT along rows + level shift +128 & clamp [0, 255] */
    for (int r = 0; r < 8; r++) {
        for (int n = 0; n < 8; n++) {
            int32_t sum = 0;
            for (int k = 0; k < 8; k++) {
                sum += tmp[r * 8 + k] * (int32_t)DCT_COS_Q13[k][n];
            }
            int32_t val = ((sum + (1 << 16)) >> 17) + 128;
            if (val < 0) val = 0;
            if (val > 255) val = 255;
            out_pixels[r * 8 + n] = (uint8_t)val;
        }
    }
}

void mjpeg_quantize_zigzag(const int16_t coeffs[64], const uint8_t qtable[64], int16_t zz[64]) {
    for (int i = 0; i < 64; i++) {
        uint8_t idx = MJPEG_ZIGZAG[i];
        int32_t c = coeffs[idx];
        int32_t q = qtable[idx];
        int32_t v = (c >= 0) ? ((c + (q >> 1)) / q) : -((-c + (q >> 1)) / q);
        zz[i] = (int16_t)v;
    }
}

void mjpeg_dequantize_zigzag(const int16_t zz[64], const uint8_t qtable[64], int16_t coeffs[64]) {
    for (int i = 0; i < 64; i++) {
        uint8_t idx = MJPEG_ZIGZAG[i];
        coeffs[idx] = (int16_t)((int32_t)zz[i] * (int32_t)qtable[idx]);
    }
}
