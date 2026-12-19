#include "gradual_ir.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

extern "C" __attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    gc_blame_reset();

    static const GType t_dyn{GT_DYN, nullptr, nullptr};
    static const GType t_int{GT_INT, nullptr, nullptr};
    static const GType t_bool{GT_BOOL, nullptr, nullptr};
    static const GType t_int_to_int{GT_FN, &t_int, &t_int};
    static const GType t_dyn_to_int{GT_FN, &t_dyn, &t_int};
    static const GType t_bool_to_bool{GT_FN, &t_bool, &t_bool};
    static const GType t_pair_int_bool{GT_PAIR, &t_int, &t_bool};
    static const GType t_pair_dyn_bool{GT_PAIR, &t_dyn, &t_bool};

    uint64_t acc = 0x3c6ef372fe94f82aULL;

    for (int round = 0; round < 64; round++) {
        glorp_heap_reset();
        gc_blame_reset();

        CastPlan plan{};
        GExpr e1{GE_INT, 32 + round, 1, 2, &t_int_to_int, nullptr, nullptr, nullptr, nullptr};
        GExpr *c1 = insert_blame_casts(&e1, &t_dyn_to_int, 10 + round, 20 + round, &plan);

        GExpr e2{GE_BOOL, 1, 3, 4, &t_bool_to_bool, nullptr, nullptr, nullptr, nullptr};
        GExpr *c2 = insert_blame_casts(&e2, &t_dyn, 11, 21, &plan);
        GExpr *c3 = insert_blame_casts(c2, &t_int_to_int, 12, 22, &plan);

        GExpr e3{GE_PAIR, 0, 5, 6, &t_pair_int_bool, nullptr, nullptr, nullptr, nullptr};
        GExpr *c4 = insert_blame_casts(&e3, &t_pair_dyn_bool, 13, 23, &plan);
        GExpr *c5 = insert_blame_casts(c4, &t_pair_int_bool, 14, 24, &plan);

        /* Execute lowered WasmGC ref.test / br_on_cast / call_ref boundary guards */
        int32_t f_add = gc_make_fn(0);
        int32_t f_wrapped_ok = gc_apply_cast(f_add, plan.rules, c1->imm);
        int32_t res_ok = gc_call_wrapped(f_wrapped_ok, gc_make_int(32 + (round & 15)), plan.rules);

        /* Negative-polarity contravariant blame: passing Bool into Int->Int wrapped through Dyn */
        int32_t f_wrapped_neg_blame = gc_apply_cast(f_add, plan.rules, c3->imm);
        int32_t res_neg = gc_call_wrapped(f_wrapped_neg_blame, gc_make_bool(1), plan.rules);
        int32_t blame_neg = gc_last_blame_label();

        /* Positive-polarity codomain blame: dynamic fn returning Bool cast to Int->Int */
        int32_t f_bad = gc_make_fn(2);
        int32_t f_wrapped_pos = gc_apply_cast(f_bad, plan.rules, c3->imm);
        int32_t res_pos = gc_call_wrapped(f_wrapped_pos, gc_make_int(7), plan.rules);
        int32_t blame_pos = gc_last_blame_label();

        /* Pair cast guard */
        int32_t p_val = gc_make_pair(gc_make_int(99), gc_make_bool(1));
        int32_t p_cast = gc_apply_cast(p_val, plan.rules, c5->imm);

        uint32_t stats[8] = {
            (uint32_t)res_ok, (uint32_t)res_neg, (uint32_t)blame_neg,
            (uint32_t)res_pos, (uint32_t)blame_pos, (uint32_t)p_cast,
            (uint32_t)gc_cast_checks_count(), (uint32_t)(plan.casts_inserted ^ plan.ho_wrappers)
        };
        acc = XXH64(plan.rules, static_cast<size_t>(plan.num_rules) * sizeof(CastRule), acc);
        acc = XXH64(stats, sizeof(stats), acc + static_cast<uint64_t>(round));
    }
    return acc;
}
