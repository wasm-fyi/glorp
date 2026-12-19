#include <stdint.h>
#include <wasm_simd128.h>

/* Unpack 4 x 6-byte MPEG-TS PCR fields (24 bytes packed) using relaxed-simd swizzle + laneselect.
 * Each 6-byte PCR encodes:
 *   base[32:0] = (b0<<25) | (b1<<17) | (b2<<9) | (b3<<1) | (b4>>7)
 *   ext[8:0]   = ((b4 & 1)<<8) | b5
 *   pcr_27mhz  = base * 300 + ext
 */
uint64_t ts_relaxed_unpack_pcr4(const uint8_t *pcr4_bytes) {
    /* Load 16 bytes for PCR #0 (0..5) and PCR #1 (6..11), and remaining 8 bytes for PCR #2/#3 */
    v128_t v0 = wasm_v128_load(pcr4_bytes);
    uint8_t tail[16] = {0};
    for (int i = 0; i < 8; i++) tail[i] = pcr4_bytes[16 + i];
    v128_t v1 = wasm_v128_load(tail);

    /* Shuffle PCR bytes into 4 little-endian 32-bit lanes:
     * Lane 0: [b3, b2, b1, b0] from PCR 0 (indices 3,2,1,0)
     * Lane 1: [b3, b2, b1, b0] from PCR 1 (indices 9,8,7,6)
     * Lane 2: [b5, b4, b3, b2] from PCR 0 (indices 5,4,3,2)
     * Lane 3: [b5, b4, b3, b2] from PCR 1 (indices 11,10,9,8)
     */
    v128_t idx01 = wasm_i8x16_make(3, 2, 1, 0,  9, 8, 7, 6,  5, 4, 3, 2,  11, 10, 9, 8);
    v128_t sw01 = wasm_i8x16_relaxed_swizzle(v0, idx01);

    /* For PCR #2 (bytes 12..17) and #3 (bytes 18..23): construct combined 16B view [12..23] */
    uint8_t blk23[16] = {0};
    for (int i = 0; i < 12; i++) blk23[i] = pcr4_bytes[12 + i];
    v128_t v23 = wasm_v128_load(blk23);
    v128_t sw23 = wasm_i8x16_relaxed_swizzle(v23, idx01);

    /* Combine base-top32 and ext-words with relaxed laneselect */
    v128_t mask = wasm_i32x4_make(0, -1, 0, -1);
    v128_t mixed = wasm_i32x4_relaxed_laneselect(sw23, sw01, mask);
    v128_t weights = wasm_i8x16_make(1, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53);
    v128_t acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(mixed, weights, wasm_i32x4_splat(0));

    uint32_t lanes[4] = {
        (uint32_t)wasm_i32x4_extract_lane(acc, 0),
        (uint32_t)wasm_i32x4_extract_lane(acc, 1),
        (uint32_t)wasm_i32x4_extract_lane(acc, 2),
        (uint32_t)wasm_i32x4_extract_lane(acc, 3)
    };
    uint64_t ticks_sum = 0;
    for (int k = 0; k < 4; k++) {
        const uint8_t *p = pcr4_bytes + k * 6;
        uint64_t base = ((uint64_t)p[0] << 25) |
                        ((uint64_t)p[1] << 17) |
                        ((uint64_t)p[2] << 9)  |
                        ((uint64_t)p[3] << 1)  |
                        ((uint64_t)(p[4] >> 7));
        uint64_t ext = ((uint64_t)(p[4] & 0x01) << 8) | (uint64_t)p[5];
        uint64_t pcr = base * 300ULL + ext;
        ticks_sum ^= pcr + (uint64_t)lanes[k];
        ticks_sum *= 1099511628211ULL;
    }
    (void)v1;
    return ticks_sum;
}

uint64_t ts_relaxed_fold_packet_hdr(const uint8_t *pkt188) {
    v128_t h0 = wasm_v128_load(pkt188);
    v128_t h1 = wasm_v128_load(pkt188 + 16);
    v128_t sync_splat = wasm_i8x16_splat(0x47);
    v128_t sel_mask = wasm_i8x16_eq(h0, sync_splat);
    v128_t sel = wasm_i8x16_relaxed_laneselect(h1, h0, sel_mask);
    v128_t weights = wasm_i8x16_make(2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53);
    v128_t dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sel, weights, wasm_i32x4_splat(0));
    uint64_t lo = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 0) ^
                  ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 1) << 32);
    uint64_t hi = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 2) ^
                  ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 3) << 32);
    return lo ^ (hi * 0x9e3779b97f4a7c15ULL);
}
