#ifndef GLORP_PIZ_H
#define GLORP_PIZ_H

#include <stdint.h>
#include <stddef.h>

#define PIZ_W 64
#define PIZ_H 64
#define PIZ_CH 4
#define PIZ_PIXELS (PIZ_W * PIZ_H)
#define BITMAP_SIZE 8192
#define USHORT_RANGE 65536
#define HUF_MAX_SYM 65537
#define HUF_MAX_CLEN 16

void generate_hdr_scene(float *channels[PIZ_CH], uint32_t frame_seed);
void float_to_half_simd(const float *src, uint16_t *dst, size_t count);

/* 65536-entry sparse value bitmap & LUT remapping */
void piz_bitmap_from_data(const uint16_t *data, size_t n, uint8_t *bitmap, uint16_t *min_non_zero, uint16_t *max_non_zero);
uint16_t piz_forward_lut_from_bitmap(const uint8_t *bitmap, uint16_t *lut);
uint16_t piz_reverse_lut_from_bitmap(const uint8_t *bitmap, uint16_t *lut);
void piz_apply_lut(const uint16_t *lut, uint16_t *data, size_t n);

/* OpenEXR 2D integer Haar wavelet (14-bit & 16-bit modes) */
void piz_wav2_encode(uint16_t *in, int nx, int ox, int ny, int oy, uint16_t mx);
void piz_wav2_decode(uint16_t *in, int nx, int ox, int ny, int oy, uint16_t mx);

/* Canonical Huffman codec with RLE code-length header */
size_t piz_huf_compress(const uint16_t *raw, size_t n_raw, uint8_t *out, size_t out_cap);
size_t piz_huf_decompress(const uint8_t *comp, size_t comp_len, uint16_t *out, size_t n_raw);

#endif
