#include "oracle.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

uint64_t evaluate_oracle_and_spanner(const GraphCSR &g, int32_t k, uint64_t seed, bool audit_exact) {
    TZOracle oracle;
    oracle.build(g, k, seed);

    const int32_t max_stretch = 2 * k - 1;
    const int32_t n_sources = audit_exact ? 16 : 8;
    int32_t *exact_dist = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));
    int32_t *span_dist = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(g.n) * sizeof(int32_t)));

    v128_t simd_acc_f = wasm_f32x4_const(0.0f, 0.0f, 0.0f, 0.0f);
    v128_t simd_acc_i = wasm_i32x4_splat(0);
    const v128_t fscale = wasm_f32x4_splat(0.001953125f);

    int32_t valid_queries = 0;
    int32_t stretch_ok = 0;
    int32_t spanner_ok = 0;
    int32_t guard_sum = 0;

    uint64_t rng = seed ^ 0x517cc1b727220a95ULL;
    for (int32_t si = 0; si < n_sources; ++si) {
        int32_t src = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(g.n));
        single_source_dijkstra(g, src, nullptr, exact_dist);
        single_source_dijkstra(g, src, oracle.spanner_mask(), span_dist);

        for (int32_t v = 0; v + 3 < g.n; v += 4) {
            int32_t qbuf[4];
            int32_t ebuf[4];
            int32_t sbuf[4];
            for (int32_t lane = 0; lane < 4; ++lane) {
                int32_t dst = v + lane;
                int32_t qd = oracle.query(src, dst);
                int32_t ed = exact_dist[dst];
                int32_t sd = span_dist[dst];
                guard_sum += tz_guard_query(src, dst, g.n, qd);
                qbuf[lane] = qd;
                ebuf[lane] = ed;
                sbuf[lane] = sd;
                if (ed > 0 && ed < 0x30000000) {
                    valid_queries++;
                    if (qd >= ed && qd <= max_stretch * ed) {
                        stretch_ok++;
                    } else {
                        __builtin_trap();
                    }
                    if (sd >= ed && sd <= max_stretch * ed) {
                        spanner_ok++;
                    } else {
                        __builtin_trap();
                    }
                }
            }
            v128_t vq = wasm_v128_load(qbuf);
            v128_t ve = wasm_v128_load(ebuf);
            v128_t vs = wasm_v128_load(sbuf);
            v128_t cmp = wasm_i32x4_le(vq, vs);
            simd_acc_i = wasm_i32x4_add(simd_acc_i, wasm_i32x4_relaxed_laneselect(vq, vs, cmp));
            v128_t fv = wasm_f32x4_convert_i32x4(wasm_i32x4_sub(vq, ve));
            simd_acc_f = wasm_f32x4_relaxed_madd(fv, fscale, simd_acc_f);
        }
    }

    // Exercise exception guard on synthetic invalid / unreachable probes
    guard_sum += tz_guard_query(-1, 0, g.n, 0);
    guard_sum += tz_guard_query(0, 1, g.n, -1);

    int32_t lanes_i[4];
    float lanes_f[4];
    wasm_v128_store(lanes_i, simd_acc_i);
    wasm_v128_store(lanes_f, simd_acc_f);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(oracle.bunch_entries()));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(oracle.spanner_edge_count()));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(valid_queries));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(stretch_ok));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(spanner_ok));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(guard_sum));
    h = glorp_fnv1a64_u64(h, XXH64(lanes_i, sizeof(lanes_i), seed));
    h = glorp_fnv1a64_u64(h, XXH64(lanes_f, sizeof(lanes_f), seed ^ 1ULL));

    glorp_free(exact_dist);
    glorp_free(span_dist);
    return h;
}
