#include "piz.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    float *channels[PIZ_CH];
    for (int c = 0; c < PIZ_CH; c++) {
        channels[c] = (float *)malloc(PIZ_PIXELS * sizeof(float));
    }

    uint16_t *half_orig = (uint16_t *)malloc(PIZ_CH * PIZ_PIXELS * sizeof(uint16_t));
    uint16_t *half_work = (uint16_t *)malloc(PIZ_CH * PIZ_PIXELS * sizeof(uint16_t));
    uint16_t *half_dec  = (uint16_t *)malloc(PIZ_CH * PIZ_PIXELS * sizeof(uint16_t));
    uint8_t  *bitmap    = (uint8_t *)malloc(BITMAP_SIZE);
    uint16_t *lut_fwd   = (uint16_t *)malloc(USHORT_RANGE * sizeof(uint16_t));
    uint16_t *lut_rev   = (uint16_t *)malloc(USHORT_RANGE * sizeof(uint16_t));
    uint8_t  *comp_buf  = (uint8_t *)malloc(PIZ_CH * PIZ_PIXELS * 3u + 65536u);

    for (uint32_t frame = 0; frame < 2; frame++) {
        generate_hdr_scene(channels, frame);
        for (int c = 0; c < PIZ_CH; c++) {
            float_to_half_simd(channels[c], &half_orig[c * PIZ_PIXELS], PIZ_PIXELS);
        }
        memcpy(half_work, half_orig, PIZ_CH * PIZ_PIXELS * sizeof(uint16_t));

        /* 1. Build 65K sparse bitmap & compact LUT */
        uint16_t min_nz = 0, max_nz = 0;
        piz_bitmap_from_data(half_work, PIZ_CH * PIZ_PIXELS, bitmap, &min_nz, &max_nz);
        uint16_t max_val = piz_forward_lut_from_bitmap(bitmap, lut_fwd);
        piz_apply_lut(lut_fwd, half_work, PIZ_CH * PIZ_PIXELS);

        /* 2. Apply 2D integer Haar wavelet transform per channel */
        for (int c = 0; c < PIZ_CH; c++) {
            piz_wav2_encode(&half_work[c * PIZ_PIXELS], PIZ_W, 1, PIZ_H, PIZ_W, max_val);
        }

        /* 3. Canonical Huffman coding of wavelet coefficients */
        size_t comp_len = piz_huf_compress(half_work, PIZ_CH * PIZ_PIXELS, comp_buf, PIZ_CH * PIZ_PIXELS * 3u + 65536u);

        /* 4. Lossless Decode: Huffman -> Inverse 2D Haar -> Reverse LUT */
        size_t dec_n = piz_huf_decompress(comp_buf, comp_len, half_dec, PIZ_CH * PIZ_PIXELS);
        if (dec_n != PIZ_CH * PIZ_PIXELS) {
            return 0xBAD00001ULL + frame;
        }
        uint16_t dec_max = piz_reverse_lut_from_bitmap(bitmap, lut_rev);
        for (int c = 0; c < PIZ_CH; c++) {
            piz_wav2_decode(&half_dec[c * PIZ_PIXELS], PIZ_W, 1, PIZ_H, PIZ_W, dec_max);
        }
        piz_apply_lut(lut_rev, half_dec, PIZ_CH * PIZ_PIXELS);

        /* Verify exact bit-for-bit lossless HDR roundtrip */
        for (size_t i = 0; i < PIZ_CH * PIZ_PIXELS; i++) {
            if (half_dec[i] != half_orig[i]) {
                return 0xDEAD0000ULL | (uint64_t)i;
            }
        }

        uint64_t h_comp = XXH64(comp_buf, comp_len, 0x50495A00ULL + frame);
        uint64_t h_dec  = XXH64(half_dec, PIZ_CH * PIZ_PIXELS * sizeof(uint16_t), 0x48445200ULL + frame);
        checksum = glorp_fnv1a64_u64(checksum, h_comp);
        checksum = glorp_fnv1a64_u64(checksum, h_dec);
        checksum = glorp_fnv1a64_u64(checksum, (uint64_t)comp_len);
        checksum = glorp_fnv1a64_u64(checksum, (uint64_t)max_val);
        checksum = glorp_fnv1a64_u64(checksum, ((uint64_t)min_nz << 16) | max_nz);
    }

    return checksum;
}
