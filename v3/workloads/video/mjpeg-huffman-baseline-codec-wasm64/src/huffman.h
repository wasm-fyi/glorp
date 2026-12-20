#ifndef GLORP_MJPEG_HUFFMAN_H
#define GLORP_MJPEG_HUFFMAN_H

#include <stdint.h>
#include <stddef.h>

typedef struct {
    uint16_t code[256];
    uint8_t len[256];
} MjpegHuffEnc;

typedef struct {
    uint8_t fast_sym[256];
    uint8_t fast_len[256]; /* 0 means >8 bits, fall back to canonical slow path */
    int32_t mincode[17];
    int32_t maxcode[17];
    uint8_t valptr[17];
    uint8_t vals[256];
    uint16_t num_vals;
} MjpegHuffDec;

typedef struct {
    const uint8_t* bits; /* 16 bytes: counts for lengths 1..16 */
    const uint8_t* vals;
    uint16_t num_vals;
} MjpegHuffSpec;

extern const MjpegHuffSpec MJPEG_STD_DC_LUMA;
extern const MjpegHuffSpec MJPEG_STD_AC_LUMA;
extern const MjpegHuffSpec MJPEG_STD_DC_CHROMA;
extern const MjpegHuffSpec MJPEG_STD_AC_CHROMA;

void mjpeg_huff_build_enc(MjpegHuffEnc* enc, const uint8_t bits[16], const uint8_t* vals);
int mjpeg_huff_build_dec(MjpegHuffDec* dec, const uint8_t bits[16], const uint8_t* vals, size_t vals_cap);

typedef struct {
    uint8_t* dst;
    size_t cap;
    size_t pos;
    uint32_t bit_buf;
    int bit_cnt;
    int overflow;
} MjpegBitWriter;

typedef struct {
    const uint8_t* src;
    size_t len;
    size_t pos;
    uint32_t bit_buf;
    int bit_cnt;
    int hit_marker;
} MjpegBitReader;

void mjpeg_bw_init(MjpegBitWriter* bw, uint8_t* dst, size_t cap);
void mjpeg_bw_put_bits(MjpegBitWriter* bw, uint32_t bits, int nbits);
void mjpeg_bw_flush(MjpegBitWriter* bw);

void mjpeg_br_init(MjpegBitReader* br, const uint8_t* src, size_t len);
int mjpeg_br_get_bits(MjpegBitReader* br, int nbits);
int mjpeg_br_decode_huff(MjpegBitReader* br, const MjpegHuffDec* dec);

int mjpeg_vli_category(int16_t val);
int16_t mjpeg_vli_extend(int bits, int cat);

#endif
