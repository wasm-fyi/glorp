#include "huffman.h"

#include <string.h>

/* ITU-T T.81 Annex K.3.1 / K.3.2 standard Huffman specifications */
static const uint8_t DC_LUMA_BITS[16] = { 0,1,5,1,1,1,1,1,1,0,0,0,0,0,0,0 };
static const uint8_t DC_LUMA_VALS[12] = { 0,1,2,3,4,5,6,7,8,9,10,11 };

static const uint8_t DC_CHROMA_BITS[16] = { 0,3,1,1,1,1,1,1,1,1,1,0,0,0,0,0 };
static const uint8_t DC_CHROMA_VALS[12] = { 0,1,2,3,4,5,6,7,8,9,10,11 };

static const uint8_t AC_LUMA_BITS[16] = { 0,2,1,3,3,2,4,3,5,5,4,4,0,0,1,125 };
static const uint8_t AC_LUMA_VALS[162] = {
    0x01,0x02,0x03,0x00,0x04,0x11,0x05,0x12,0x21,0x31,0x41,0x06,0x13,0x51,0x61,0x07,
    0x22,0x71,0x14,0x32,0x81,0x91,0xa1,0x08,0x23,0x42,0xb1,0xc1,0x15,0x52,0xd1,0xf0,
    0x24,0x33,0x62,0x72,0x82,0x09,0x0a,0x16,0x17,0x18,0x19,0x1a,0x25,0x26,0x27,0x28,
    0x29,0x2a,0x34,0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,0x46,0x47,0x48,0x49,
    0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,0x65,0x66,0x67,0x68,0x69,
    0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x83,0x84,0x85,0x86,0x87,0x88,0x89,
    0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,0x9a,0xa2,0xa3,0xa4,0xa5,0xa6,0xa7,
    0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,0xb7,0xb8,0xb9,0xba,0xc2,0xc3,0xc4,0xc5,
    0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,0xd5,0xd6,0xd7,0xd8,0xd9,0xda,0xe1,0xe2,
    0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,0xf1,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,
    0xf9,0xfa
};

static const uint8_t AC_CHROMA_BITS[16] = { 0,2,1,2,4,4,3,4,7,5,4,4,0,1,2,119 };
static const uint8_t AC_CHROMA_VALS[162] = {
    0x00,0x01,0x02,0x03,0x11,0x04,0x05,0x21,0x31,0x06,0x12,0x41,0x51,0x07,0x61,0x71,
    0x13,0x22,0x32,0x81,0x08,0x14,0x42,0x91,0xa1,0xb1,0xc1,0x09,0x23,0x33,0x52,0xf0,
    0x15,0x62,0x72,0xd1,0x0a,0x16,0x24,0x34,0xe1,0x25,0xf1,0x17,0x18,0x19,0x1a,0x26,
    0x27,0x28,0x29,0x2a,0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,0x46,0x47,0x48,
    0x49,0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,0x65,0x66,0x67,0x68,
    0x69,0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x82,0x83,0x84,0x85,0x86,0x87,
    0x88,0x89,0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,0x9a,0xa2,0xa3,0xa4,0xa5,
    0xa6,0xa7,0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,0xb7,0xb8,0xb9,0xba,0xc2,0xc3,
    0xc4,0xc5,0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,0xd5,0xd6,0xd7,0xd8,0xd9,0xda,
    0xe2,0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,
    0xf9,0xfa
};

const MjpegHuffSpec MJPEG_STD_DC_LUMA   = { DC_LUMA_BITS, DC_LUMA_VALS, 12 };
const MjpegHuffSpec MJPEG_STD_AC_LUMA   = { AC_LUMA_BITS, AC_LUMA_VALS, 162 };
const MjpegHuffSpec MJPEG_STD_DC_CHROMA = { DC_CHROMA_BITS, DC_CHROMA_VALS, 12 };
const MjpegHuffSpec MJPEG_STD_AC_CHROMA = { AC_CHROMA_BITS, AC_CHROMA_VALS, 162 };

void mjpeg_huff_build_enc(MjpegHuffEnc* enc, const uint8_t bits[16], const uint8_t* vals) {
    memset(enc, 0, sizeof(*enc));
    uint32_t code = 0;
    size_t idx = 0;
    for (int len = 1; len <= 16; len++) {
        uint8_t cnt = bits[len - 1];
        for (uint8_t i = 0; i < cnt; i++) {
            uint8_t sym = vals[idx++];
            enc->code[sym] = (uint16_t)code;
            enc->len[sym] = (uint8_t)len;
            code++;
        }
        code <<= 1;
    }
}

int mjpeg_huff_build_dec(MjpegHuffDec* dec, const uint8_t bits[16], const uint8_t* vals, size_t vals_cap) {
    memset(dec, 0, sizeof(*dec));
    size_t total = 0;
    for (int i = 0; i < 16; i++) total += bits[i];
    if (total > 256 || total > vals_cap) return -1;

    dec->num_vals = (uint16_t)total;
    memcpy(dec->vals, vals, total);

    int32_t code = 0;
    size_t val_idx = 0;
    for (int len = 1; len <= 16; len++) {
        uint8_t cnt = bits[len - 1];
        if (cnt == 0) {
            dec->mincode[len] = 0;
            dec->maxcode[len] = -1;
            dec->valptr[len] = 0;
        } else {
            dec->valptr[len] = (uint8_t)val_idx;
            dec->mincode[len] = code;
            for (uint8_t i = 0; i < cnt; i++) {
                uint8_t sym = vals[val_idx++];
                if (len <= 8) {
                    int shift = 8 - len;
                    int base = code << shift;
                    int span = 1 << shift;
                    for (int k = 0; k < span; k++) {
                        dec->fast_sym[base + k] = sym;
                        dec->fast_len[base + k] = (uint8_t)len;
                    }
                }
                code++;
            }
            dec->maxcode[len] = code - 1;
        }
        code <<= 1;
    }
    return 0;
}

static inline void bw_emit_byte(MjpegBitWriter* bw, uint8_t b) {
    if (bw->pos >= bw->cap) {
        bw->overflow = 1;
        return;
    }
    bw->dst[bw->pos++] = b;
    if (b == 0xFFu) {
        if (bw->pos >= bw->cap) {
            bw->overflow = 1;
            return;
        }
        bw->dst[bw->pos++] = 0x00u; /* JPEG byte stuffing */
    }
}

void mjpeg_bw_init(MjpegBitWriter* bw, uint8_t* dst, size_t cap) {
    bw->dst = dst;
    bw->cap = cap;
    bw->pos = 0;
    bw->bit_buf = 0;
    bw->bit_cnt = 0;
    bw->overflow = 0;
}

void mjpeg_bw_put_bits(MjpegBitWriter* bw, uint32_t bits, int nbits) {
    if (nbits <= 0) return;
    bw->bit_buf = (bw->bit_buf << nbits) | (bits & ((1u << nbits) - 1u));
    bw->bit_cnt += nbits;
    while (bw->bit_cnt >= 8) {
        bw->bit_cnt -= 8;
        uint8_t b = (uint8_t)((bw->bit_buf >> bw->bit_cnt) & 0xFFu);
        bw_emit_byte(bw, b);
    }
}

void mjpeg_bw_flush(MjpegBitWriter* bw) {
    if (bw->bit_cnt > 0) {
        int pad = 8 - bw->bit_cnt;
        mjpeg_bw_put_bits(bw, (1u << pad) - 1u, pad);
    }
}

void mjpeg_br_init(MjpegBitReader* br, const uint8_t* src, size_t len) {
    br->src = src;
    br->len = len;
    br->pos = 0;
    br->bit_buf = 0;
    br->bit_cnt = 0;
    br->hit_marker = 0;
}

static void br_fill(MjpegBitReader* br, int needed) {
    while (br->bit_cnt < needed) {
        if (br->pos >= br->len || br->hit_marker) {
            br->bit_buf <<= 8;
            br->bit_cnt += 8;
            continue;
        }
        uint8_t b = br->src[br->pos++];
        if (b == 0xFFu) {
            if (br->pos < br->len && br->src[br->pos] == 0x00u) {
                br->pos++;
            } else {
                br->hit_marker = 1;
                b = 0;
            }
        }
        br->bit_buf = (br->bit_buf << 8) | b;
        br->bit_cnt += 8;
    }
}

int mjpeg_br_get_bits(MjpegBitReader* br, int nbits) {
    if (nbits == 0) return 0;
    br_fill(br, nbits);
    br->bit_cnt -= nbits;
    return (int)((br->bit_buf >> br->bit_cnt) & ((1u << nbits) - 1u));
}

int mjpeg_br_decode_huff(MjpegBitReader* br, const MjpegHuffDec* dec) {
    br_fill(br, 8);
    uint8_t peek = (uint8_t)((br->bit_buf >> (br->bit_cnt - 8)) & 0xFFu);
    uint8_t fl = dec->fast_len[peek];
    if (fl != 0) {
        br->bit_cnt -= fl;
        return dec->fast_sym[peek];
    }

    int32_t code = mjpeg_br_get_bits(br, 1);
    int len = 1;
    while (len <= 16) {
        if (dec->maxcode[len] >= 0 && code <= dec->maxcode[len]) {
            uint8_t idx = (uint8_t)(dec->valptr[len] + (code - dec->mincode[len]));
            return dec->vals[idx];
        }
        len++;
        if (len > 16) break;
        code = (code << 1) | mjpeg_br_get_bits(br, 1);
    }
    return -1;
}

int mjpeg_vli_category(int16_t val) {
    int v = val < 0 ? -val : val;
    int cat = 0;
    while (v > 0) {
        cat++;
        v >>= 1;
    }
    return cat;
}

int16_t mjpeg_vli_extend(int bits, int cat) {
    if (cat == 0) return 0;
    int half = 1 << (cat - 1);
    if (bits < half) {
        return (int16_t)(bits - ((1 << cat) - 1));
    }
    return (int16_t)bits;
}
