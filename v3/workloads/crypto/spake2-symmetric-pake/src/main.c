#include "spake2.h"
#include "sha256.h"
#include "glorp_shim.h"
#include <stdint.h>
#include <string.h>

/* Imported from src/pake_v3.wat (typed-function-references + extended-const) */
__attribute__((import_module("pake_v3"), import_name("pake_dispatch_digest")))
extern int32_t pake_dispatch_digest(int32_t kind, const void *ptr, int32_t len, int32_t seed);

static void derive_seed(uint8_t out[32], const char *tag, uint32_t idx) {
    sha256_ctx ctx;
    sha256_init(&ctx);
    sha256_update(&ctx, (const uint8_t *)tag, strlen(tag));
    sha256_update(&ctx, (const uint8_t *)&idx, sizeof(idx));
    sha256_final(&ctx, out);
}

/* Order-8 Ed25519 torsion point (0, 1) is order 1; (0, -1) is order 2:
   p - 1 = 0x7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffec */
static const uint8_t ORDER2_POINT[32] = {
    0xec, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f
};

/* Identity point (0, 1) */
static const uint8_t IDENTITY_POINT[32] = {
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00
};

uint32_t benchmark(void) {
    glorp_heap_reset();

    if (spake2_self_test_blinding_points() != 0) {
        return 0xdead0001u;
    }

    uint32_t acc = 0x50414b45u;
    const uint8_t id_a[] = "client.alice@glorp.wasm";
    const uint8_t id_b[] = "server.bob@glorp.wasm";

    for (uint32_t round = 0; round < 6; round++) {
        uint8_t pw[24];
        for (size_t i = 0; i < sizeof(pw); i++) {
            pw[i] = (uint8_t)(0x41 + ((round * 7 + i * 13) % 57));
        }

        uint8_t sx[32], sy[32];
        derive_seed(sx, "spake2-x", round);
        derive_seed(sy, "spake2-y", round);

        spake2_result ra, rb;
        int rc = spake2_run_exchange(
            id_a, sizeof(id_a) - 1,
            id_b, sizeof(id_b) - 1,
            pw, sizeof(pw),
            pw, sizeof(pw),
            sx, sy,
            NULL, NULL,
            &ra, &rb
        );
        if (rc != 0 || !ra.valid) {
            return 0xdead0002u;
        }

        uint32_t d0 = (uint32_t)pake_dispatch_digest(0, ra.ke, 16, (int32_t)acc);
        uint32_t d1 = (uint32_t)pake_dispatch_digest(1, ra.mac_a, 32, (int32_t)d0);
        acc = (acc * 16777619u) ^ d1 ^ ((uint32_t)ra.mac_b[0] << 24);

        /* Negative test 1: mismatched password must fail confirmation */
        uint8_t wrong_pw[24];
        memcpy(wrong_pw, pw, sizeof(wrong_pw));
        wrong_pw[round % sizeof(wrong_pw)] ^= 0x20u;
        if (spake2_run_exchange(
                id_a, sizeof(id_a) - 1,
                id_b, sizeof(id_b) - 1,
                pw, sizeof(pw),
                wrong_pw, sizeof(wrong_pw),
                sx, sy,
                NULL, NULL,
                &ra, &rb) == 0) {
            return 0xdead0003u;
        }
        acc ^= 0x13579bdfu;
    }

    /* Negative test 2: explicit small-subgroup & identity checks */
    uint8_t sx0[32], sy0[32];
    derive_seed(sx0, "spake2-x", 99);
    derive_seed(sy0, "spake2-y", 99);
    spake2_result ra, rb;
    const uint8_t pw0[] = "correct-horse-battery";
    if (spake2_run_exchange(id_a, sizeof(id_a) - 1, id_b, sizeof(id_b) - 1,
                            pw0, sizeof(pw0) - 1, pw0, sizeof(pw0) - 1,
                            sx0, sy0, ORDER2_POINT, NULL, &ra, &rb) != -2) {
        return 0xdead0004u;
    }
    if (spake2_run_exchange(id_a, sizeof(id_a) - 1, id_b, sizeof(id_b) - 1,
                            pw0, sizeof(pw0) - 1, pw0, sizeof(pw0) - 1,
                            sx0, sy0, NULL, IDENTITY_POINT, &ra, &rb) != -1) {
        return 0xdead0005u;
    }

    acc ^= (uint32_t)pake_dispatch_digest(0, &acc, sizeof(acc), 0x42424242);
    return acc;
}
