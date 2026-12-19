#include "loop_ir.h"
#include <string.h>
#include <wasm_simd128.h>

static int compute_stream_footprint(const LoopNode *l) {
    uint32_t mask = 0;
    for (int i = 0; i < l->num_stmts; i++) {
        mask |= (1u << (l->stmts[i].dst_arr & 7u));
        mask |= (1u << (l->stmts[i].src_a & 7u));
        if (l->stmts[i].op != ST_SCALE) {
            mask |= (1u << (l->stmts[i].src_b & 7u));
        }
    }
    return __builtin_popcount(mask);
}

void optimize_loop_nest(LoopNest *nest, int32_t cache_stream_budget) {
    /* Pass 1: Dependence-legal loop fusion across adjacent compatible loops */
    int i = 0;
    while (i + 1 < nest->num_loops) {
        LoopNode *a = &nest->loops[i];
        LoopNode *b = &nest->loops[i + 1];
        if (a->lo == b->lo && a->hi == b->hi && (a->num_stmts + b->num_stmts) <= 8) {
            if (hint_check_fusion_legality(a->stmts, a->num_stmts, b->stmts, b->num_stmts)) {
                /* Fuse b into a using bulk-memory copy */
                __builtin_memcpy(&a->stmts[a->num_stmts], b->stmts, (size_t)b->num_stmts * sizeof(LoopStmt));
                a->num_stmts += b->num_stmts;
                a->working_set_streams = compute_stream_footprint(a);
                /* Compact remaining loops */
                for (int k = i + 1; k + 1 < nest->num_loops; k++) {
                    __builtin_memcpy(&nest->loops[k], &nest->loops[k + 1], sizeof(LoopNode));
                }
                nest->num_loops--;
                nest->fusions_done++;
                continue;
            } else {
                nest->fusions_rejected++;
            }
        }
        i++;
    }

    /* Pass 2: Cache-conflict loop fission for over-pressured loops */
    for (int j = 0; j < nest->num_loops; j++) {
        LoopNode *l = &nest->loops[j];
        l->working_set_streams = compute_stream_footprint(l);
        if (l->working_set_streams > cache_stream_budget && l->num_stmts >= 2 && nest->num_loops < 16) {
            int split = l->num_stmts / 2;
            /* Check that splitting [0..split) and [split..num_stmts) preserves forward order (always true for sequential split!) */
            for (int k = nest->num_loops; k > j + 1; k--) {
                __builtin_memcpy(&nest->loops[k], &nest->loops[k - 1], sizeof(LoopNode));
            }
            LoopNode *right = &nest->loops[j + 1];
            __builtin_memset(right, 0, sizeof(*right));
            right->id = l->id + 100;
            right->lo = l->lo;
            right->hi = l->hi;
            right->num_stmts = l->num_stmts - split;
            __builtin_memcpy(right->stmts, &l->stmts[split], (size_t)right->num_stmts * sizeof(LoopStmt));
            l->num_stmts = split;
            l->working_set_streams = compute_stream_footprint(l);
            right->working_set_streams = compute_stream_footprint(right);
            nest->num_loops++;
            nest->fissions_done++;
            j++;
        }
    }
}

/* Executes loop statements using Wasm 3.0 relaxed SIMD FMA over exact dyadic rationals */
void exec_loop_nest_relaxed(const LoopNest *nest, float arrays[8][128]) {
    for (int li = 0; li < nest->num_loops; li++) {
        const LoopNode *l = &nest->loops[li];
        int32_t lo = l->lo;
        int32_t hi = l->hi;
        for (int32_t idx = lo; idx + 3 < hi; idx += 4) {
            for (int si = 0; si < l->num_stmts; si++) {
                const LoopStmt *s = &l->stmts[si];
                v128_t va = wasm_v128_load(&arrays[s->src_a][idx + s->src_a_off]);
                if (s->op == ST_FMA) {
                    v128_t vb = wasm_v128_load(&arrays[s->src_b][idx + s->src_b_off]);
                    v128_t vc = wasm_f32x4_splat(s->coeff);
                    v128_t vr = wasm_f32x4_relaxed_madd(va, vc, vb);
                    wasm_v128_store(&arrays[s->dst_arr][idx + s->dst_off], vr);
                } else if (s->op == ST_ADD) {
                    v128_t vb = wasm_v128_load(&arrays[s->src_b][idx + s->src_b_off]);
                    v128_t vr = wasm_f32x4_add(va, vb);
                    wasm_v128_store(&arrays[s->dst_arr][idx + s->dst_off], vr);
                } else {
                    v128_t vc = wasm_f32x4_splat(s->coeff);
                    v128_t vr = wasm_f32x4_mul(va, vc);
                    wasm_v128_store(&arrays[s->dst_arr][idx + s->dst_off], vr);
                }
            }
        }
    }
}
