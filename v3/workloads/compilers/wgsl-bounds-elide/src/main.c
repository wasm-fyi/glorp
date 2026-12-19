#include "wgsl_ir.h"
#include "glorp_shim.h"
#include "xxhash.h"

extern uint32_t benchmark(void) {
    glorp_heap_reset();
    mm_reset();

    const uint32_t N_KERNELS = 32u;
    WgslKernel* kernels = (WgslKernel*)glorp_calloc(N_KERNELS, sizeof(WgslKernel));
    uint32_t n_k = build_wgsl_kernels(kernels, N_KERNELS);

    uint32_t total_proofs = 0;
    uint32_t total_elided = 0;
    uint64_t acc = 0x517cc1b727220a95ULL;

    for (uint32_t i = 0; i < n_k; i++) {
        uint32_t elided = run_bounds_elision_pass(&kernels[i], total_proofs);
        total_elided += elided;
        total_proofs += kernels[i].n_accesses;

        uint64_t kh = XXH64(kernels[i].accesses, sizeof(BufferAccess) * kernels[i].n_accesses, acc ^ (uint64_t)elided);
        acc ^= kh;
    }

    uint64_t mm_digest = mm_verify_all(total_proofs);
    uint32_t pkt[2] = {total_proofs, total_elided};
    uint64_t final_h = XXH64(pkt, sizeof(pkt), acc ^ mm_digest);
    return (uint32_t)(final_h ^ (final_h >> 32));
}
