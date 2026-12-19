#include "odoh.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    OdohContext *ctx = (OdohContext *)glorp_malloc(sizeof(OdohContext));
    odoh_context_init(ctx, 0x92300D0412345678ULL);

    uint64_t digest = glorp_fnv1a64_init();
    int32_t status = 0;

    for (int32_t i = 0; i < 48; i++) {
        uint64_t h = odoh_guarded_exchange((uint32_t)(uintptr_t)ctx, i, (uint32_t)(uintptr_t)&status);
        digest = glorp_fnv1a64_u64(digest, h);
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)status);
    }

    return digest;
}
