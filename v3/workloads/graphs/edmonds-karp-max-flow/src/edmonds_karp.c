#include "ek_flow.h"
#include <wasm_simd128.h>
#include "xxhash.h"

EkNetwork *ek_net_create(int32_t n, int32_t s, int32_t t) {
    flow_arena_reset();
    EkNetwork *net = (EkNetwork *)glorp_malloc(sizeof(EkNetwork));
    net->n = n;
    net->s = s;
    net->t = t;
    net->edge_cnt = 0;
    net->head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; ++i) {
        net->head[i] = -1;
    }
    return net;
}

void ek_net_add_edge(EkNetwork *net, int32_t u, int32_t v, int64_t raw_cap) {
    int32_t fwd = net->edge_cnt++;
    int32_t rev = net->edge_cnt++;
    int64_t cap = flow_guard_cap_exn(raw_cap, fwd);

    flow_edge_write(fwd, v, net->head[u], cap, cap);
    net->head[u] = fwd;

    flow_edge_write(rev, u, net->head[v], 0, 0);
    net->head[v] = rev;
}

static int64_t trace_bottleneck_tail(
    int32_t v, int32_t s, const int32_t *pv, const int32_t *pe, int64_t cur_bn
) {
    if (v == s) return cur_bn;
    int32_t eid = pe[v];
    int64_t cap = flow_edge_cap(eid);
    int64_t nb = cap < cur_bn ? cap : cur_bn;
    __attribute__((musttail)) return trace_bottleneck_tail(pv[v], s, pv, pe, nb);
}

static void augment_path_tail(
    int32_t v, int32_t s, const int32_t *pv, const int32_t *pe, int64_t bn
) {
    if (v == s) return;
    int32_t eid = pe[v];
    flow_edge_add_cap(eid, -bn);
    flow_edge_add_cap(eid ^ 1, bn);
    __attribute__((musttail)) return augment_path_tail(pv[v], s, pv, pe, bn);
}

EkResult ek_solve_and_verify(EkNetwork *net, uint64_t seed) {
    int32_t n = net->n;
    int32_t *queue = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pv = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pe = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *vis_stamp = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));

    EkResult res = {0, 0, 0, 0, 0, 0};
    int32_t stamp = 0;

    for (;;) {
        stamp++;
        int32_t qh = 0, qt = 0;
        vis_stamp[net->s] = stamp;
        pv[net->s] = -1;
        pe[net->s] = -1;
        queue[qt++] = net->s;
        int found = 0;

        while (qh < qt && !found) {
            int32_t u = queue[qh++];
            res.bfs_visits++;
            for (int32_t e = net->head[u]; e != -1; e = flow_edge_next(e)) {
                int32_t v = flow_edge_to(e);
                if (vis_stamp[v] != stamp && flow_edge_cap(e) > 0) {
                    vis_stamp[v] = stamp;
                    pv[v] = u;
                    pe[v] = e;
                    if (v == net->t) {
                        found = 1;
                        break;
                    }
                    queue[qt++] = v;
                }
            }
        }

        if (!found) break;
        int64_t bn = trace_bottleneck_tail(net->t, net->s, pv, pe, 0x7FFFFFFFFFFFFFFFLL);
        augment_path_tail(net->t, net->s, pv, pe, bn);
        res.max_flow += bn;
        res.augmentations++;
    }

    // Min-cut verification: vertices reachable in residual graph on final failed BFS
    // have vis_stamp[v] == stamp! Verify S-T cut capacity equals max_flow and
    // verify flow conservation at every intermediate vertex.
    uint32_t s_cnt = 0;
    for (int32_t u = 0; u < n; ++u) {
        int32_t in_s = (vis_stamp[u] == stamp);
        if (in_s) s_cnt++;
        int64_t net_out = 0;
        for (int32_t e = net->head[u]; e != -1; e = flow_edge_next(e)) {
            int32_t v = flow_edge_to(e);
            int64_t orig = flow_edge_orig_cap(e);
            int64_t rem = flow_edge_cap(e);
            if ((e & 1) == 0) {
                int64_t f = orig - rem;
                if (f < 0 || f > orig) __builtin_trap();
                net_out += f;
                if (in_s && vis_stamp[v] != stamp) {
                    res.min_cut += orig;
                }
            } else {
                // Reverse edge residual cap == flow sent on forward edge (e ^ 1)
                net_out -= rem;
            }
        }
        if (u != net->s && u != net->t && net_out != 0) {
            __builtin_trap();
        }
    }
    if (res.min_cut != res.max_flow) {
        __builtin_trap();
    }
    res.s_side_count = s_cnt;

    // Gather residual flows into contiguous buffer for xxHash64 + relaxed-simd digest
    int32_t fwd_cnt = net->edge_cnt / 2;
    int32_t *flows32 = (int32_t *)glorp_malloc((size_t)(fwd_cnt + 4) * sizeof(int32_t));
    for (int32_t k = 0; k < fwd_cnt; ++k) {
        int32_t eid = k * 2;
        flows32[k] = (int32_t)((flow_edge_orig_cap(eid) - flow_edge_cap(eid)) & 0x7FFFFFFFLL);
    }
    for (int32_t k = fwd_cnt; k < fwd_cnt + 4; ++k) flows32[k] = 0;

    v128_t acc_i = wasm_i32x4_const(0x243f6a88, 0x85a308d3, 0x13198a2e, 0x03707344);
    v128_t acc_f = wasm_f32x4_const(1.0f, 1.0f, 1.0f, 1.0f);
    const v128_t zero_v = wasm_i32x4_splat(0);
    const v128_t scale_f = wasm_f32x4_const(0.001953125f, 0.00390625f, 0.0078125f, 0.015625f);
    for (int32_t k = 0; k + 4 <= fwd_cnt; k += 4) {
        v128_t f4 = wasm_v128_load(&flows32[k]);
        v128_t nz = wasm_i32x4_gt(f4, zero_v);
        v128_t chosen = wasm_i32x4_relaxed_laneselect(f4, wasm_i32x4_splat(1), nz);
        acc_i = wasm_i32x4_add(wasm_i32x4_shl(acc_i, 1), chosen);
        acc_f = wasm_f32x4_relaxed_madd(wasm_f32x4_convert_i32x4(chosen), scale_f, acc_f);
    }

    uint64_t xxh = XXH64(flows32, (size_t)fwd_cnt * sizeof(int32_t), seed);
    uint64_t simd_mix = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc_i, 0)
                      ^ ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(acc_i, 1) << 32)
                      ^ ((uint64_t)(uint32_t)wasm_f32x4_extract_lane(acc_f, 2) << 16);
    res.simd_digest = xxh ^ simd_mix;
    return res;
}
