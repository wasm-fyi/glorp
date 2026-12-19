#include "glorp_shim.h"
#include "shake256.h"
#include "gf448.h"
#include "ed448.h"

static uint8_t g_msg[512];

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x8032ed448ULL;
    uint64_t h = glorp_fnv1a64_init();

    // 1. Curve equation & Goldilocks field sanity check
    h = glorp_fnv1a64_u64(h, (uint64_t)ed448_self_check_curve());

    // 2. Sign and verify across 3 deterministic keypairs and multiple message lengths
    for (int k = 0; k < 3; k++) {
        uint8_t sk[57], pk[57], sig[114];
        for (int i = 0; i < 57; i++) {
            sk[i] = (uint8_t)(glorp_splitmix64(&rng) >> 16);
        }
        ed448_pubkey(pk, sk);
        h = glorp_fnv1a64_bytes(h, pk, 57);

        size_t mlen = (size_t)(k == 0 ? 0 : (k == 1 ? 64 : 257));
        for (size_t i = 0; i < mlen; i++) {
            g_msg[i] = (uint8_t)(glorp_splitmix64(&rng) >> 24);
        }

        ed448_sign(sig, sk, pk, g_msg, mlen);
        h = glorp_fnv1a64_bytes(h, sig, 114);

        int ok = ed448_verify(pk, g_msg, mlen, sig);
        h = glorp_fnv1a64_u64(h, (uint64_t)ok);

        // Tamper signature and verify rejection
        sig[10] ^= 0x01;
        int bad = ed448_verify(pk, g_msg, mlen, sig);
        h = glorp_fnv1a64_u64(h, (uint64_t)(bad == 0 ? 1 : 0));
    }

    return h;
}
