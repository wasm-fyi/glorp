#ifndef GLORP_DCT_QUANT_H
#define GLORP_DCT_QUANT_H

#include <stdint.h>

extern const uint8_t MJPEG_ZIGZAG[64];

void mjpeg_build_quant_table(uint8_t out_q[64], int is_chroma, int quality);
void mjpeg_fdct_8x8(const int16_t pixels[64], int16_t coeffs[64]);
void mjpeg_idct_8x8(const int16_t coeffs[64], uint8_t out_pixels[64]);
void mjpeg_quantize_zigzag(const int16_t coeffs[64], const uint8_t qtable[64], int16_t zz[64]);
void mjpeg_dequantize_zigzag(const int16_t zz[64], const uint8_t qtable[64], int16_t coeffs[64]);

#endif
