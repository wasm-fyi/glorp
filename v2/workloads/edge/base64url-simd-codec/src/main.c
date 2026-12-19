#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "glorp_shim.h"
#include "xxhash.h"
#include "base64_simd.h"

#define MAX_RAW_LEN 4096
#define MAX_ENC_LEN (((MAX_RAW_LEN + 2) / 3) * 4 + 16)

static uint8_t g_raw_buf[MAX_RAW_LEN + 16];
static uint8_t g_enc_buf[MAX_ENC_LEN];
static uint8_t g_dec_buf[MAX_RAW_LEN + 16];

static int verify_rfc4648_and_strict_checks(void) {
    /* RFC 4648 Section 10 test vectors */
    static const char *const inputs[7] = {
        "", "f", "fo", "foo", "foob", "fooba", "foobar"
    };
    static const char *const expected_std[7] = {
        "", "Zg==", "Zm8=", "Zm9v", "Zm9vYg==", "Zm9vYmE=", "Zm9vYmFy"
    };
    static const char *const expected_url[7] = {
        "", "Zg", "Zm8", "Zm9v", "Zm9vYg", "Zm9vYmE", "Zm9vYmFy"
    };

    for (size_t k = 0; k < 7; k++) {
        size_t in_len = strlen(inputs[k]);
        size_t enc_len = b64_encode_simd((const uint8_t *)inputs[k], in_len, g_enc_buf, B64_MODE_STD_PADDED);
        if (enc_len != strlen(expected_std[k])) return 0;
        if (memcmp(g_enc_buf, expected_std[k], enc_len) != 0) return 0;

        size_t dec_len = b64_decode_simd(g_enc_buf, enc_len, g_dec_buf, B64_MODE_STD_PADDED);
        if (dec_len != in_len) return 0;
        if (in_len > 0 && memcmp(g_dec_buf, inputs[k], in_len) != 0) return 0;

        enc_len = b64_encode_simd((const uint8_t *)inputs[k], in_len, g_enc_buf, B64_MODE_URL_UNPADDED);
        if (enc_len != strlen(expected_url[k])) return 0;
        if (memcmp(g_enc_buf, expected_url[k], enc_len) != 0) return 0;

        dec_len = b64_decode_simd(g_enc_buf, enc_len, g_dec_buf, B64_MODE_URL_UNPADDED);
        if (dec_len != in_len) return 0;
        if (in_len > 0 && memcmp(g_dec_buf, inputs[k], in_len) != 0) return 0;
    }

    /* Non-canonical trailing bits MUST be rejected */
    if (b64_decode_simd((const uint8_t *)"Zh==", 4, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;
    if (b64_decode_simd((const uint8_t *)"YWJ=", 4, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;
    if (b64_decode_simd((const uint8_t *)"Zh", 2, g_dec_buf, B64_MODE_URL_UNPADDED) != (size_t)-1) return 0;
    if (b64_decode_simd((const uint8_t *)"YWJ", 3, g_dec_buf, B64_MODE_URL_UNPADDED) != (size_t)-1) return 0;

    /* Invalid lengths & misplaced padding */
    if (b64_decode_simd((const uint8_t *)"A", 1, g_dec_buf, B64_MODE_URL_UNPADDED) != (size_t)-1) return 0;
    if (b64_decode_simd((const uint8_t *)"Zg==", 4, g_dec_buf, B64_MODE_URL_UNPADDED) != (size_t)-1) return 0;
    if (b64_decode_simd((const uint8_t *)"AA=A", 4, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;
    if (b64_decode_simd((const uint8_t *)"====", 4, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;

    /* Alphabet separation in 16-byte SIMD lane across every position 0..15 */
    uint8_t lane_test[16];
    for (int pos = 0; pos < 16; pos++) {
        memset(lane_test, 'A', 16);
        lane_test[pos] = '-';
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_URL_UNPADDED) != 12) return 0;

        lane_test[pos] = '_';
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_URL_UNPADDED) != 12) return 0;

        lane_test[pos] = '+';
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_URL_UNPADDED) != (size_t)-1) return 0;
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_STD_PADDED) != 12) return 0;

        lane_test[pos] = 0x80;
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_STD_PADDED) != (size_t)-1) return 0;
        if (b64_decode_simd(lane_test, 16, g_dec_buf, B64_MODE_URL_UNPADDED) != (size_t)-1) return 0;
    }

    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_rfc4648_and_strict_checks()) {
        return 0xDEAD0001ULL;
    }

    uint64_t rng = 0x243F6A8885A308D3ULL;
    uint64_t acc = glorp_fnv1a64_init();

    static const size_t lengths[20] = {
        31, 32, 33, 47, 48, 64, 95, 128, 255, 256,
        384, 511, 768, 1023, 1536, 2047, 2560, 3071, 3584, 4096
    };

    for (int iter = 0; iter < 60; iter++) {
        size_t raw_len = lengths[iter % 20];
        b64_mode_t mode = (b64_mode_t)(iter % 3);

        for (size_t i = 0; i < raw_len; i += 8) {
            uint64_t r = glorp_splitmix64(&rng);
            size_t rem = raw_len - i;
            size_t chunk = rem < 8 ? rem : 8;
            memcpy(g_raw_buf + i, &r, chunk);
        }

        size_t enc_len = b64_encode_simd(g_raw_buf, raw_len, g_enc_buf, mode);
        if (enc_len != b64_encoded_len(raw_len, mode)) {
            return 0xDEAD0002ULL;
        }

        size_t dec_len = b64_decode_simd(g_enc_buf, enc_len, g_dec_buf, mode);
        if (dec_len != raw_len) {
            return 0xDEAD0003ULL;
        }
        if (memcmp(g_raw_buf, g_dec_buf, raw_len) != 0) {
            return 0xDEAD0004ULL;
        }

        /* Corrupt a byte in encoded stream and confirm rejection */
        if (enc_len >= 16) {
            size_t bad_pos = (size_t)(glorp_splitmix64(&rng) % enc_len);
            if (g_enc_buf[bad_pos] != '=') {
                uint8_t saved = g_enc_buf[bad_pos];
                g_enc_buf[bad_pos] = (uint8_t)'$';
                if (b64_decode_simd(g_enc_buf, enc_len, g_dec_buf, mode) != (size_t)-1) {
                    return 0xDEAD0005ULL;
                }
                g_enc_buf[bad_pos] = saved;
            }
        }

        uint64_t eh = XXH64(g_enc_buf, enc_len, 0x9E3779B97F4A7C15ULL);
        uint64_t dh = XXH64(g_dec_buf, dec_len, 0xBF58476D1CE4E5B9ULL);
        acc = glorp_fnv1a64_u64(acc, eh ^ (dh << 1));
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)enc_len << 32) | (uint64_t)dec_len);
    }

    return acc;
}
