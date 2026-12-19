#include "warp.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint32_t *shared_mem = (uint32_t *)glorp_calloc(SHARED_WORDS, sizeof(uint32_t));
    uint32_t *global_mem = (uint32_t *)glorp_calloc(GLOBAL_WORDS, sizeof(uint32_t));
    SimtInsn *prog       = (SimtInsn *)glorp_calloc(256, sizeof(SimtInsn));

    /* Deterministic input tensor seed in global_mem */
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    for (uint32_t i = 0; i < GLOBAL_WORDS; i++) {
        global_mem[i] = (uint32_t)(glorp_splitmix64(&rng) & 0xFFFFu);
    }

    SimtSm sm;
    sm_init(&sm, shared_mem, global_mem);

    /* 1. Bitonic / Butterfly Reduction + Bank-Conflicted Shared SRAM */
    uint32_t n1 = build_kernel_bitonic_scan(prog, 256);
    sm_launch(&sm, prog, n1);

    /* 2. Tiled SGEMM + ReLU using Relaxed-SIMD FFMA/FNMA/FMAX */
    uint32_t n2 = build_kernel_sgemm_tile(prog, 256);
    sm_launch(&sm, prog, n2);

    /* 3. Nested 2-level Divergent Collatz IPDOM Kernel */
    uint32_t n3 = build_kernel_divergent_collatz(prog, 256);
    sm_launch(&sm, prog, n3);

    /* Strict verification invariants */
    if (sm.insn_issued < 500 ||
        sm.divergent_branches < 20 ||
        sm.ipdom_pushes < 20 ||
        sm.ipdom_pops < 20 ||
        sm.shfl_ops < 20 ||
        sm.relaxed_simd_ops < 200 ||
        sm.bank_conflicts < 4 ||
        sm.barrier_events < 8 ||
        sm.atomic_ops < 4)
    {
        __builtin_trap();
    }

    XXH64_state_t h;
    XXH64_reset(&h, 0xCAFEBABE12345678ULL);
    XXH64_update(&h, shared_mem, SHARED_WORDS * sizeof(uint32_t));
    XXH64_update(&h, global_mem, GLOBAL_WORDS * sizeof(uint32_t));
    for (uint32_t w = 0; w < NUM_WARPS; w++) {
        XXH64_update(&h, sm.warps[w].vreg, sizeof(sm.warps[w].vreg));
    }
    uint64_t counters[8] = {
        sm.insn_issued,
        sm.active_thread_ops,
        sm.divergent_branches,
        sm.ipdom_pushes,
        sm.ipdom_pops,
        sm.bank_conflicts,
        sm.barrier_events,
        sm.atomic_ops
    };
    XXH64_update(&h, counters, sizeof(counters));
    return XXH64_digest(&h);
}
