#include "krb5.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    KrbContext *ctx = (KrbContext *)glorp_malloc(sizeof(KrbContext));
    ctx->now_epoch = 1766100000LL; /* 2025-12-19T... */

    uint64_t rng = 0x4B52423541505251ULL;
    for (int k = 0; k < 4; k++) {
        ctx->keytab[k].kvno = 10 + k;
        for (int w = 0; w < 2; w++) {
            uint64_t v = glorp_splitmix64(&rng);
            for (int b = 0; b < 8; b++) {
                ctx->keytab[k].key[w * 8 + b] = (uint8_t)(v >> (b * 8));
            }
        }
    }

    uint64_t digest = glorp_fnv1a64_init();
    int32_t status = 0;

    for (int32_t i = 0; i < 65; i++) {
        uint64_t h = krb5_guarded_exchange((uint32_t)(uintptr_t)ctx, i, (uint32_t)(uintptr_t)&status);
        digest = glorp_fnv1a64_u64(digest, h);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)status);
    }

    return digest;
}
