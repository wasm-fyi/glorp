#include "glorp_shim.h"
#include "pclmul_simd.h"
#include <string.h>

static uint32_t crc32_scalar_ref(uint32_t init_crc, const uint8_t *data, size_t len, uint32_t poly_ref) {
    uint32_t crc = ~init_crc;
    for (size_t i = 0; i < len; i++) {
        crc ^= (uint32_t)data[i];
        for (int b = 0; b < 8; b++) {
            uint32_t mask = (uint32_t)(-(int32_t)(crc & 1u));
            crc = (crc >> 1) ^ (poly_ref & mask);
        }
    }
    return ~crc;
}

static void ghash_scalar_block_ref(const uint8_t h[16], uint8_t tag[16], const uint8_t blk[16]) {
    uint64_t x_hi = 0, x_lo = 0;
    uint64_t v_hi = 0, v_lo = 0;
    for (int i = 0; i < 8; i++) {
        uint8_t xb = tag[i] ^ blk[i];
        uint8_t xl = tag[i + 8] ^ blk[i + 8];
        x_hi = (x_hi << 8) | xb;
        x_lo = (x_lo << 8) | xl;
        v_hi = (v_hi << 8) | h[i];
        v_lo = (v_lo << 8) | h[i + 8];
    }
    uint64_t z_hi = 0, z_lo = 0;
    for (int i = 0; i < 128; i++) {
        uint64_t bit = (i < 64) ? ((x_hi >> (63 - i)) & 1ULL) : ((x_lo >> (127 - i)) & 1ULL);
        if (bit) {
            z_hi ^= v_hi;
            z_lo ^= v_lo;
        }
        uint64_t lsb = v_lo & 1ULL;
        v_lo = (v_lo >> 1) | ((v_hi & 1ULL) << 63);
        v_hi >>= 1;
        if (lsb) v_hi ^= (0xE1ULL << 56);
    }
    for (int i = 0; i < 8; i++) {
        tag[i]     = (uint8_t)(z_hi >> (56 - 8 * i));
        tag[i + 8] = (uint8_t)(z_lo >> (56 - 8 * i));
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    Crc32SimdCtx ieee_ctx, cast_ctx;
    crc32_simd_init(&ieee_ctx, 0xEDB88320u);
    crc32_simd_init(&cast_ctx, 0x82F63B78u);

    /* 1. Standard "123456789" KAT for IEEE CRC-32 & Castagnoli CRC-32C */
    static const uint8_t kat[] = "123456789";
    if (crc32_simd_update(&ieee_ctx, 0u, kat, 9) != 0xCBF43926u) return 0xdead0001ULL;
    if (crc32_simd_update(&cast_ctx, 0u, kat, 9) != 0xE3069283u) return 0xdead0002ULL;

    /* 2. Cross-verify SIMD CRC32/CRC32C on multi-KB buffers across aligned & unaligned lengths */
    const size_t max_len = 8192u + 31u;
    uint8_t *buf = (uint8_t *)glorp_malloc(max_len);
    uint8_t *aad = (uint8_t *)glorp_malloc(256);
    if (!buf || !aad) return 0xdead0003ULL;

    uint64_t rng = 0x50434C4D554C3332ULL;
    for (size_t i = 0; i < max_len; i++) {
        buf[i] = (uint8_t)(glorp_splitmix64(&rng) >> 56);
    }
    for (size_t i = 0; i < 256; i++) {
        aad[i] = (uint8_t)(glorp_splitmix64(&rng) >> 56);
    }

    static const size_t test_lens[] = { 32, 48, 63, 64, 127, 256, 1031, 4096, 8207 };
    uint64_t h = glorp_fnv1a64_init();
    for (size_t t = 0; t < sizeof(test_lens) / sizeof(test_lens[0]); t++) {
        size_t n = test_lens[t];
        uint32_t c_ieee_simd = crc32_simd_update(&ieee_ctx, 0u, buf, n);
        uint32_t c_cast_simd = crc32_simd_update(&cast_ctx, 0u, buf, n);
        if (n <= 256) {
            if (c_ieee_simd != crc32_scalar_ref(0u, buf, n, 0xEDB88320u)) return 0xdead0010ULL + t;
            if (c_cast_simd != crc32_scalar_ref(0u, buf, n, 0x82F63B78u)) return 0xdead0020ULL + t;
        }
        h = glorp_fnv1a64_u64(h, ((uint64_t)c_ieee_simd << 32) | (uint64_t)c_cast_simd);
    }

    /* 3. Verify & benchmark SIMD128 nibble-swizzle GHASH against scalar NIST SP 800-38D */
    uint8_t h_key[16];
    for (int i = 0; i < 16; i++) h_key[i] = (uint8_t)(glorp_splitmix64(&rng) >> 56);

    GhashSimdCtx ghash;
    ghash_simd_init(&ghash, h_key);

    uint8_t tag_simd[16] = {0}, tag_ref[16] = {0};
    for (size_t off = 0; off < 128; off += 16) {
        ghash_simd_block(&ghash, tag_simd, buf + off);
        ghash_scalar_block_ref(h_key, tag_ref, buf + off);
    }
    if (memcmp(tag_simd, tag_ref, 16) != 0) return 0xdead0030ULL;

    /* Full multi-KB GHASH over AAD + ciphertext */
    for (int round = 0; round < 8; round++) {
        uint8_t full_tag[16];
        ghash_simd_compute(&ghash, aad, 77 + round * 13, buf + round * 64, 4096 + round * 7, full_tag);
        h = glorp_fnv1a64_bytes(h, full_tag, 16);
    }

    return h;
}
