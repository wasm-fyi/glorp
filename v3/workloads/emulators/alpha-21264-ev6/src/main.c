#include "alpha.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* Extended-const static sentinel pointer */
static uint8_t s_ev6_sentinel[64];
static uint8_t * const s_ev6_sentinel_ptr = s_ev6_sentinel + 24;

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *raw_cpu = (uint8_t *)glorp_calloc(1, sizeof(AlphaEv6Cpu) + 32u);
    uint8_t *raw_ram = (uint8_t *)glorp_calloc(1, ALPHA_RAM_SIZE + 32u);
    uintptr_t cpu_addr = ((uintptr_t)raw_cpu + 15u) & ~(uintptr_t)15u;
    uintptr_t ram_addr = ((uintptr_t)raw_ram + 15u) & ~(uintptr_t)15u;

    AlphaEv6Cpu *cpu = (AlphaEv6Cpu *)cpu_addr;
    cpu->ram = (uint8_t *)ram_addr;
    cpu->ram_size = ALPHA_RAM_SIZE;

    uint64_t acc = XXH64(s_ev6_sentinel_ptr, 16, 0x21264E602026ULL);

    static const uint64_t seeds[3] = {
        0x21264E6000000001ULL,
        0x9E3779B97F4A7C15ULL,
        0xD1B54A32D192ED03ULL
    };

    for (int r = 0; r < 3; r++) {
        uint64_t sig = run_alpha_programs(cpu, seeds[r]);
        if (cpu->fault_code != 0) {
            return 0xDEAD000000000000ULL | (uint64_t)cpu->fault_code;
        }
        /* Strict runtime invariants: LL/SC retries, inter-cluster bypasses, PAL/TLB, MVI */
        if (cpu->ll_sc_successes == 0ULL || cpu->ll_sc_attempts <= cpu->ll_sc_successes) {
            return 0xDEAD100000000000ULL | cpu->ll_sc_attempts;
        }
        if (cpu->inter_cluster_bypasses == 0ULL || cpu->cluster0_ops == 0ULL || cpu->cluster1_ops == 0ULL) {
            return 0xDEAD200000000000ULL | cpu->inter_cluster_bypasses;
        }
        if (cpu->pal_calls == 0ULL || cpu->tlb_misses == 0ULL || cpu->mvi_ops == 0ULL) {
            return 0xDEAD300000000000ULL | cpu->tlb_misses;
        }

        acc = glorp_fnv1a64_u64(acc, sig);
        uint64_t rh = XXH64(cpu->r, sizeof(cpu->r), acc);
        uint64_t vh = XXH64(cpu->v, sizeof(cpu->v), rh);
        uint64_t m1 = XXH64(cpu->ram + 0x00004400u, 512u, vh);
        uint64_t m2 = XXH64(cpu->ram + 0x00009400u, 1024u, m1);
        uint64_t m3 = XXH64(cpu->ram + 0x00010000u, 4096u, m2);
        acc = glorp_fnv1a64_u64(acc, m3);
    }

    acc = glorp_fnv1a64_u64(acc, cpu->cycle);
    acc = glorp_fnv1a64_u64(acc, cpu->insn_count);
    acc = glorp_fnv1a64_u64(acc, cpu->cluster0_ops);
    acc = glorp_fnv1a64_u64(acc, cpu->cluster1_ops);
    acc = glorp_fnv1a64_u64(acc, cpu->inter_cluster_bypasses);
    acc = glorp_fnv1a64_u64(acc, cpu->ll_sc_attempts);
    acc = glorp_fnv1a64_u64(cpu->ll_sc_successes ? acc : 0ULL, cpu->ll_sc_successes);
    acc = glorp_fnv1a64_u64(acc, cpu->pal_calls);
    acc = glorp_fnv1a64_u64(acc, cpu->tlb_misses);
    acc = glorp_fnv1a64_u64(acc, cpu->mvi_ops);
    return acc;
}
