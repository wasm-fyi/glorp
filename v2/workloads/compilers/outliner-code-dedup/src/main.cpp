#include "glorp_shim.h"
#include "xxhash.h"
#include "ir.hpp"
#include "suffix_tree.hpp"
#include "outliner.hpp"

/* Helper emitting a repeated 6-instruction Feistel mixing sequence with distinct local SSA IDs */
static int16_t emit_repeated_mixer(Function *f, int16_t a, int16_t b, int32_t seed_k) {
    int16_t c1 = (int16_t)fn_new_val(f);
    int16_t c2 = (int16_t)fn_new_val(f);
    int16_t v0 = (int16_t)fn_new_val(f);
    int16_t v1 = (int16_t)fn_new_val(f);
    int16_t v2 = (int16_t)fn_new_val(f);
    int16_t v3 = (int16_t)fn_new_val(f);
    int16_t v4 = (int16_t)fn_new_val(f);
    fn_emit(f, OP_CONST, c1, -1, -1, -1, -1, 0x9E37 + seed_k, 0, -5);
    fn_emit(f, OP_CONST, c2, -1, -1, -1, -1, 5, 0, 0);
    fn_emit(f, OP_XOR, v0, a, b, -1, -1, 0);
    fn_emit(f, OP_MUL, v1, v0, c1, -1, -1, 0);
    fn_emit(f, OP_SHR, v2, v1, c2, -1, -1, 0);
    fn_emit(f, OP_XOR, v3, v1, v2, -1, -1, 0);
    fn_emit(f, OP_ADD, v4, v3, a, -1, -1, 0);
    return v4;
}

/* Helper emitting a repeated 5-instruction affine polynomial epilogue */
static int16_t emit_repeated_poly(Function *f, int16_t x, int16_t y, int32_t k) {
    int16_t cA = (int16_t)fn_new_val(f);
    int16_t cB = (int16_t)fn_new_val(f);
    int16_t t0 = (int16_t)fn_new_val(f);
    int16_t t1 = (int16_t)fn_new_val(f);
    int16_t t2 = (int16_t)fn_new_val(f);
    fn_emit(f, OP_CONST, cA, -1, -1, -1, -1, 13 + k, 0, 3);
    fn_emit(f, OP_CONST, cB, -1, -1, -1, -1, 29 + k, 0, -7);
    fn_emit(f, OP_MUL, t0, x, cA, -1, -1, 0);
    fn_emit(f, OP_ADD, t1, t0, y, -1, -1, 0);
    fn_emit(f, OP_XOR, t2, t1, cB, -1, -1, 0);
    return t2;
}

static void build_dedup_module(Module *m, int seed) {
    mod_init(m);
    int n_callers = 5 + (seed % 3);
    for (int f_i = 0; f_i < n_callers; f_i++) {
        int fid = mod_new_func(m, 3, false);
        Function *fn = &m->funcs[fid];
        int16_t a0 = (int16_t)fn_new_val(fn);
        int16_t a1 = (int16_t)fn_new_val(fn);
        int16_t a2 = (int16_t)fn_new_val(fn);
        int16_t cu = (int16_t)fn_new_val(fn);
        int16_t u0 = (int16_t)fn_new_val(fn);
        fn_emit(fn, OP_ARG, a0, -1, -1, -1, -1, 0);
        fn_emit(fn, OP_ARG, a1, -1, -1, -1, -1, 1);
        fn_emit(fn, OP_ARG, a2, -1, -1, -1, -1, 2);
        /* Function-specific prefix */
        fn_emit(fn, OP_CONST, cu, -1, -1, -1, -1, (seed + f_i * 11) & 63, 0, (int8_t)((f_i & 7) - 4));
        fn_emit(fn, (f_i & 1) ? OP_ADD : OP_SUB, u0, a0, cu, -1, -1, 0);

        /* Shared repeated sequences across functions */
        int16_t m0 = emit_repeated_mixer(fn, u0, a1, seed & 7);
        int16_t p0 = emit_repeated_poly(fn, m0, a2, seed & 3);
        int16_t m1 = emit_repeated_mixer(fn, p0, u0, seed & 7);
        fn_emit(fn, OP_RET, -1, m1, -1, -1, -1, 0);
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Module *m = (Module *)glorp_malloc(sizeof(Module));
    if (!m) return 0xDEAD0001ULL;

    uint64_t h = glorp_fnv1a64_init();
    uint64_t rng = 0x9e3779b97f4a7c15ULL;

    for (int round = 0; round < 16; round++) {
        build_dedup_module(m, round * 5 + 3);
        int orig_funcs = m->n_funcs;

        int32_t args[3] = {
            (int32_t)(glorp_splitmix64(&rng) & 255) - 128,
            (int32_t)(glorp_splitmix64(&rng) & 255) - 128,
            (int32_t)(glorp_splitmix64(&rng) & 255) - 128
        };

        int32_t before_res[16];
        for (int f = 0; f < orig_funcs; f++) {
            before_res[f] = mod_eval_func(m, f, args, 3);
        }

        OutlinerStats st = run_ir_outliner(m);
        if (st.outlined_helpers == 0 || st.final_insts >= st.initial_insts) {
            return 0xDEAD1000ULL | (uint64_t)round;
        }

        for (int f = 0; f < orig_funcs; f++) {
            int32_t after = mod_eval_func(m, f, args, 3);
            if (after != before_res[f]) {
                return 0xDEAD2000ULL | ((uint64_t)round << 4) | (uint64_t)f;
            }
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)after);
        }

        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)st.outlined_helpers);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)st.call_sites_replaced);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)st.final_insts);
        h = XXH64(m->funcs, (size_t)m->n_funcs * sizeof(Function), h);
    }

    return h;
}
