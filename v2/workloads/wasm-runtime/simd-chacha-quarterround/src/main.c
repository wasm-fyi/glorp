#include "glorp_shim.h"
#include "chacha_simd.h"
#include "monocypher.h"
#include "xxhash.h"
#include <string.h>

/* RFC 8439 Section 2.4.2 test vector */
static const uint8_t RFC8439_KEY[32] = {
    0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
    0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
    0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17,
    0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f
};
static const uint8_t RFC8439_NONCE[12] = {
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x4a, 0x00, 0x00, 0x00, 0x00
};
static const char RFC8439_PT[] =
    "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
static const uint8_t RFC8439_EXPECTED_HEAD[16] = {
    0x6e, 0x2e, 0x35, 0x9a, 0x25, 0x68, 0xf9, 0x80,
    0x41, 0xba, 0x07, 0x28, 0xdd, 0x0d, 0x69, 0x81
};

#define STREAM_LEN 16384u
#define NUM_STREAMS 8u

uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 1. Verify RFC 8439 Section 2.4.2 vector & cross-check against Monocypher */
    size_t rfc_len = sizeof(RFC8439_PT) - 1;
    uint8_t *simd_ct = (uint8_t *)glorp_malloc(STREAM_LEN);
    uint8_t *ref_ct  = (uint8_t *)glorp_malloc(STREAM_LEN);
    uint8_t *pt      = (uint8_t *)glorp_malloc(STREAM_LEN);
    uint8_t *dec     = (uint8_t *)glorp_malloc(STREAM_LEN);
    if (!simd_ct || !ref_ct || !pt || !dec) return 0xdead0001ULL;

    chacha20_ietf_simd4_xor(simd_ct, (const uint8_t *)RFC8439_PT, rfc_len, RFC8439_KEY, RFC8439_NONCE, 1);
    crypto_chacha20_ietf(ref_ct, (const uint8_t *)RFC8439_PT, rfc_len, RFC8439_KEY, RFC8439_NONCE, 1);
    if (memcmp(simd_ct, RFC8439_EXPECTED_HEAD, 16) != 0) return 0xdead0002ULL;
    if (memcmp(simd_ct, ref_ct, rfc_len) != 0) return 0xdead0003ULL;

    /* 2. Multi-block (4+ blocks + tail) cross-verification against Monocypher */
    uint64_t rng = 0x4348414348413230ULL;
    for (size_t i = 0; i < 600; i++) {
        pt[i] = (uint8_t)(glorp_splitmix64(&rng) >> 56);
    }
    chacha20_ietf_simd4_xor(simd_ct, pt, 600, RFC8439_KEY, RFC8439_NONCE, 0);
    crypto_chacha20_ietf(ref_ct, pt, 600, RFC8439_KEY, RFC8439_NONCE, 0);
    if (memcmp(simd_ct, ref_ct, 600) != 0) return 0xdead0004ULL;

    /* 3. Throughput AEAD-style stream encryption + Poly1305 MAC + round-trip decrypt */
    uint64_t acc_hash = 14695981039346656037ULL;
    for (uint32_t s = 0; s < NUM_STREAMS; s++) {
        uint8_t key[32], nonce[12], poly_key[32], mac[16];
        for (int i = 0; i < 32; i++) key[i] = (uint8_t)(glorp_splitmix64(&rng) >> 56);
        for (int i = 0; i < 12; i++) nonce[i] = (uint8_t)(glorp_splitmix64(&rng) >> 56);
        for (size_t i = 0; i < STREAM_LEN; i += 8) {
            uint64_t w = glorp_splitmix64(&rng);
            memcpy(pt + i, &w, 8);
        }

        chacha20_poly1305_key_simd4(poly_key, key, nonce);
        chacha20_ietf_simd4_xor(simd_ct, pt, STREAM_LEN, key, nonce, 1);
        crypto_poly1305(mac, simd_ct, STREAM_LEN, poly_key);

        /* Decrypt and verify lossless round-trip */
        chacha20_ietf_simd4_xor(dec, simd_ct, STREAM_LEN, key, nonce, 1);
        if (memcmp(dec, pt, STREAM_LEN) != 0) return 0xdead0005ULL;

        uint64_t h_ct = XXH64(simd_ct, STREAM_LEN, s + 1u);
        uint64_t h_mac = XXH64(mac, 16, s + 101u);
        acc_hash = glorp_fnv1a64_u64(acc_hash, h_ct ^ h_mac);
    }

    return acc_hash;
}
