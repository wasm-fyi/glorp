#include "glorp_shim.h"
#include "xxhash.h"
#include "ir.h"
#include "inliner.h"

static uint64_t hash_module(const Module *m) {
    uint64_t acc = 0x9e3779b97f4a7c15ULL;
    for (int f = 0; f < m->n_funcs; f++) {
        const Function *fn = &m->funcs[f];
        if (!fn->alive) continue;
        acc ^= XXH64(&fn->n_blocks, sizeof(fn->n_blocks), acc);
        for (int b = 0; b < fn->n_blocks; b++) {
            const Block *B = &fn->blocks[b];
            if (!B->alive) continue;
            acc ^= XXH64(&B->n_insts, sizeof(B->n_insts), acc);
            for (int i = 0; i < B->n_insts; i++) {
                const Inst *ins = &fn->insts[B->insts[i]];
                if (ins->op == OP_NOP) continue;
                uint64_t w = ((uint64_t)ins->op << 32) ^ (uint64_t)(uint32_t)ins->imm0 ^ ((uint64_t)(uint8_t)ins->imm8 << 48);
                acc = XXH64(&w, sizeof(w), acc);
            }
        }
    }
    return acc;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    Module *m = (Module *)glorp_malloc(sizeof(Module));
    if (!m) return 0xDEAD0001ULL;

    uint64_t h = glorp_fnv1a64_init();
    uint64_t rng = 0x243f6a8885a308d3ULL;

    for (int round = 0; round < 16; round++) {
        for (int kind = 0; kind < 4; kind++) {
            int seed = round * 13 + kind * 5;
            int budgets[2] = { 12, 48 };
            double weights[2] = { 14.0, 4.0 };

            for (int p = 0; p < 2; p++) {
                build_corpus_program(m, kind, seed);

                int entry_fn = m->n_funcs - 1;
                int32_t args0[3] = {
                    (int32_t)(glorp_splitmix64(&rng) & 127) - 64,
                    (int32_t)(glorp_splitmix64(&rng) & 127) - 64,
                    (int32_t)(glorp_splitmix64(&rng) & 127) - 64
                };
                int32_t args1[3] = { args0[0] + 19, args0[1] - 7, args0[2] ^ 23 };

                int32_t before0 = mod_eval(m, entry_fn, args0, 3, 0);
                int32_t before1 = mod_eval(m, entry_fn, args1, 3, 0);

                InlinerStats stats;
                run_inliner(m, budgets[p], weights[p], &stats);

                int32_t after0 = mod_eval(m, entry_fn, args0, 3, 0);
                int32_t after1 = mod_eval(m, entry_fn, args1, 3, 0);

                if (before0 != after0 || before1 != after1) {
                    return 0xDEAD1000ULL | ((uint64_t)kind << 4) | (uint64_t)p;
                }

                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)after0);
                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)after1);
                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)stats.total_inlined);
                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)stats.total_rejected_bloat);
                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)stats.total_dead_branches_pruned);
                h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)stats.final_code_size);
                h = glorp_fnv1a64_u64(h, hash_module(m));
            }
        }
    }

    return h;
}
