#ifndef CRC32C_SIMD_H
#define CRC32C_SIMD_H

#include <stddef.h>
#include <stdint.h>

// Scalar reference Castagnoli CRC32C (polynomial 0x82F63B78 reflected)
uint32_t crc32c_scalar(uint32_t crc, const uint8_t *data, size_t len);

// Initialize precomputed 128-bit polynomial folding tables
void crc32c_simd_init(void);

// SIMD128 128-bit polynomial-folded CRC32C Castagnoli
uint32_t crc32c_simd(uint32_t crc, const uint8_t *data, size_t len);

#endif /* CRC32C_SIMD_H */
