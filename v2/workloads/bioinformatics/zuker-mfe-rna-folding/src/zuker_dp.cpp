#include "zuker_dp.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static inline int32_t i32_min(int32_t a, int32_t b) { return a < b ? a : b; }
static inline int32_t i32_max(int32_t a, int32_t b) { return a > b ? a : b; }

static inline int32_t ml_close_term(const TurnerParams &tp, const uint8_t *seq, int32_t i, int32_t j, uint8_t ptype) {
    uint8_t rev = BP_REV[ptype];
    return ML_CLOSING + ML_INTERN + terminal_au_penalty(ptype) +
           tp.mismatch_m[rev][seq[i + 1]][seq[j - 1]];
}

static inline int32_t branch_dangle_term(const uint8_t *seq, int32_t n, int32_t i, int32_t j, uint8_t ptype) {
    int32_t d5 = (i > 0) ? DANGLE5_37[ptype][seq[i - 1]] : 0;
    int32_t d3 = (j + 1 < n) ? DANGLE3_37[ptype][seq[j + 1]] : 0;
    return terminal_au_penalty(ptype) + d5 + d3;
}

void ZukerWorkspace::init() {
    cap_n = 0;
    stride = 0;
    V = WM = WM_T = WM2 = W = ext_branch = nullptr;
}

void ZukerWorkspace::ensure(int32_t n) {
    if (n <= cap_n) return;
    destroy();
    cap_n = n < 256 ? 256 : n;
    // Pad stride to multiple of 4 (16 bytes) for clean SIMD128 i32x4 loads/stores
    stride = (cap_n + 7) & ~3;
    size_t mat_elems = (size_t)cap_n * (size_t)stride + 16;
    V = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    WM = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    WM_T = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    WM2 = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    W = (int32_t *)glorp_malloc((size_t)(stride + 16) * sizeof(int32_t));
    ext_branch = (int32_t *)glorp_malloc((size_t)(stride + 16) * sizeof(int32_t));
}

void ZukerWorkspace::destroy() {
    glorp_free(V);
    glorp_free(WM);
    glorp_free(WM_T);
    glorp_free(WM2);
    glorp_free(W);
    glorp_free(ext_branch);
    init();
}

// SIMD128 i32x4 vectorized bifurcation scan: min_{k in [i, j-1]} (WM[i, k] + WM_T[j, k+1])
static inline int32_t simd_min_bifurcation(const int32_t *wm_row_i, const int32_t *wmt_col_j, int32_t i, int32_t j) {
    v128_t v_best = wasm_i32x4_splat(INF_ENERGY);
    int32_t k = i;
    int32_t limit = j - 3;
    for (; k < limit; k += 4) {
        v128_t a = wasm_v128_load(wm_row_i + k);
        v128_t b = wasm_v128_load(wmt_col_j + k + 1);
        v128_t s = wasm_i32x4_add(a, b);
        v_best = wasm_i32x4_min(v_best, s);
    }

    // Horizontal 4-lane min reduction
    int32_t m0 = wasm_i32x4_extract_lane(v_best, 0);
    int32_t m1 = wasm_i32x4_extract_lane(v_best, 1);
    int32_t m2 = wasm_i32x4_extract_lane(v_best, 2);
    int32_t m3 = wasm_i32x4_extract_lane(v_best, 3);
    int32_t best = i32_min(i32_min(m0, m1), i32_min(m2, m3));

    for (; k < j; k++) {
        int32_t cand = wm_row_i[k] + wmt_col_j[k + 1];
        if (cand < best) best = cand;
    }
    return best;
}

// Non-recursive backtracking frame types
enum TraceKind : uint8_t {
    TRACE_W   = 0,
    TRACE_V   = 1,
    TRACE_WM  = 2,
    TRACE_WM2 = 3,
};

struct TraceFrame {
    int16_t i;
    int16_t j;
    TraceKind kind;
};

// Independently traverses the base-pair tree and recomputes exact Turner-2004 MFE
static int32_t verify_tree_energy(
    const TurnerParams &tp,
    const uint8_t *seq,
    int32_t n,
    const int16_t *pair_table,
    int32_t i,
    int32_t j,
    bool is_exterior,
    ZukerFoldResult &stats
) {
    if (is_exterior) {
        int32_t total = 0;
        int32_t pos = i;
        while (pos <= j) {
            int16_t partner = pair_table[pos];
            if (partner > pos) {
                uint8_t pt = BP_PAIR[seq[pos]][seq[partner]];
                total += branch_dangle_term(seq, n, pos, partner, pt);
                total += verify_tree_energy(tp, seq, n, pair_table, pos, partner, false, stats);
                pos = partner + 1;
            } else {
                pos++;
            }
        }
        return total;
    }

    // Closed pair (i, j): scan direct child pairs inside (i+1 .. j-1)
    uint8_t ptype = BP_PAIR[seq[i]][seq[j]];
    int32_t child_l[64];
    int32_t child_r[64];
    int32_t n_children = 0;
    int32_t unpaired = 0;

    int32_t pos = i + 1;
    while (pos < j) {
        int16_t partner = pair_table[pos];
        if (partner > pos) {
            child_l[n_children] = pos;
            child_r[n_children] = partner;
            n_children++;
            pos = partner + 1;
        } else {
            unpaired++;
            pos++;
        }
    }

    if (n_children == 0) {
        stats.num_hairpins++;
        return eval_hairpin_energy(tp, seq, i, j, ptype);
    }

    if (n_children == 1) {
        int32_t p = child_l[0];
        int32_t q = child_r[0];
        int32_t n1 = p - i - 1;
        int32_t n2 = j - q - 1;
        if (n1 == 0 && n2 == 0) stats.num_stacks++;
        else if (n1 == 0 || n2 == 0) stats.num_bulges++;
        else stats.num_internals++;

        uint8_t pt_in_rev = BP_REV[BP_PAIR[seq[p]][seq[q]]];
        int32_t loop_e = eval_loop_energy(tp, seq, i, j, p, q, ptype, pt_in_rev);
        return loop_e + verify_tree_energy(tp, seq, n, pair_table, p, q, false, stats);
    }

    // Multibranch loop (n_children >= 2)
    stats.num_multiloops++;
    int32_t energy = ml_close_term(tp, seq, i, j, ptype) + unpaired * ML_BASE;
    for (int32_t c = 0; c < n_children; c++) {
        int32_t p = child_l[c];
        int32_t q = child_r[c];
        uint8_t pt_c = BP_PAIR[seq[p]][seq[q]];
        energy += ML_INTERN + branch_dangle_term(seq, n, p, q, pt_c);
        energy += verify_tree_energy(tp, seq, n, pair_table, p, q, false, stats);
    }
    return energy;
}

ZukerFoldResult zuker_fold_mfe_simd128(
    const TurnerParams &tp,
    const uint8_t *seq,
    int32_t n,
    ZukerWorkspace &ws
) {
    ZukerFoldResult res{};
    res.seq_len = n;
    res.pair_table = (int16_t *)glorp_malloc((size_t)n * sizeof(int16_t));
    res.dot_bracket = (char *)glorp_malloc((size_t)(n + 1));
    for (int32_t i = 0; i < n; i++) {
        res.pair_table[i] = -1;
        res.dot_bracket[i] = '.';
    }
    res.dot_bracket[n] = '\0';
    if (n < MIN_HAIRPIN_LOOP + 2) return res;

    ws.ensure(n);
    const int32_t S = ws.stride;
    int32_t *V = ws.V;
    int32_t *WM = ws.WM;
    int32_t *WM_T = ws.WM_T;
    int32_t *WM2 = ws.WM2;
    int32_t *W = ws.W;

    // 1. Initialize V, WM, WM_T, WM2 matrices to INF_ENERGY using SIMD128 stores
    const v128_t v_inf = wasm_i32x4_splat(INF_ENERGY);
    const int32_t total_cells = n * S;
    for (int32_t idx = 0; idx < total_cells; idx += 4) {
        wasm_v128_store(V + idx, v_inf);
        wasm_v128_store(WM + idx, v_inf);
        wasm_v128_store(WM_T + idx, v_inf);
        wasm_v128_store(WM2 + idx, v_inf);
    }

    // 2. Bottom-up Zuker DP in increasing span length `span = j - i`
    for (int32_t span = MIN_HAIRPIN_LOOP + 1; span < n; span++) {
        for (int32_t i = 0; i + span < n; i++) {
            const int32_t j = i + span;
            const uint8_t ptype = BP_PAIR[seq[i]][seq[j]];

            // A. Evaluate closed-pair energy V(i, j) if (i, j) forms a canonical pair
            int32_t v_best = INF_ENERGY;
            if (ptype != 0) {
                // (1) Hairpin loop
                v_best = eval_hairpin_energy(tp, seq, i, j, ptype);

                // (2) Stack, Bulge, and Internal loops up to MAX_INTERNAL_LOOP
                if (span >= MIN_HAIRPIN_LOOP + 3) {
                    int32_t max_p = i32_min(j - MIN_HAIRPIN_LOOP - 2, i + MAX_INTERNAL_LOOP + 1);
                    for (int32_t p = i + 1; p <= max_p; p++) {
                        int32_t n1 = p - i - 1;
                        int32_t min_q = i32_max(p + MIN_HAIRPIN_LOOP + 1, j - 1 - (MAX_INTERNAL_LOOP - n1));
                        const int32_t *V_row_p = V + p * S;
                        for (int32_t q = min_q; q < j; q++) {
                            int32_t v_in = V_row_p[q];
                            if (v_in >= INF_ENERGY) continue;
                            uint8_t pt_in = BP_PAIR[seq[p]][seq[q]];
                            int32_t cand = v_in + eval_loop_energy(tp, seq, i, j, p, q, ptype, BP_REV[pt_in]);
                            if (cand < v_best) v_best = cand;
                        }
                    }

                    // (3) Multibranch loop closed by (i, j) containing >= 2 inner stems
                    int32_t wm2_in = WM2[(i + 1) * S + (j - 1)];
                    if (wm2_in < INF_ENERGY) {
                        int32_t cand = wm2_in + ml_close_term(tp, seq, i, j, ptype);
                        if (cand < v_best) v_best = cand;
                    }
                }
                V[i * S + j] = v_best;
            }

            // B. Evaluate WM2(i, j) via SIMD128 i32x4 bifurcation scan
            int32_t wm2_val = INF_ENERGY;
            if (span >= 2 * (MIN_HAIRPIN_LOOP + 1) + 1) {
                wm2_val = simd_min_bifurcation(WM + i * S, WM_T + j * S, i, j);
            }
            WM2[i * S + j] = wm2_val;

            // C. Evaluate WM(i, j) (multibranch fragment with >= 1 stem)
            int32_t wm_val = wm2_val;
            if (v_best < INF_ENERGY) {
                int32_t single_stem = v_best + ML_INTERN + branch_dangle_term(seq, n, i, j, ptype);
                if (single_stem < wm_val) wm_val = single_stem;
            }
            int32_t left_u = WM[(i + 1) * S + j] + ML_BASE;
            if (left_u < wm_val) wm_val = left_u;
            int32_t right_u = WM[i * S + (j - 1)] + ML_BASE;
            if (right_u < wm_val) wm_val = right_u;

            WM[i * S + j] = wm_val;
            WM_T[j * S + i] = wm_val;
        }
    }

    // 3. Exterior loop 1D MFE array W[0..n-1] with SIMD128 vectorized scan
    for (int32_t j = 0; j < n; j++) {
        int32_t best = (j > 0) ? W[j - 1] : 0;
        if (j >= MIN_HAIRPIN_LOOP + 1) {
            int32_t max_k = j - MIN_HAIRPIN_LOOP - 1;
            int32_t *ext_b = ws.ext_branch;
            for (int32_t k = 0; k <= max_k; k++) {
                int32_t vkj = V[k * S + j];
                if (vkj < INF_ENERGY) {
                    uint8_t pt = BP_PAIR[seq[k]][seq[j]];
                    int32_t pref = (k > 0) ? W[k - 1] : 0;
                    ext_b[k] = pref + vkj + branch_dangle_term(seq, n, k, j, pt);
                } else {
                    ext_b[k] = INF_ENERGY;
                }
            }
            // SIMD128 i32x4 min reduction across k = 0..max_k
            v128_t v_min = wasm_i32x4_splat(best);
            int32_t k = 0;
            for (; k + 4 <= max_k + 1; k += 4) {
                v128_t vc = wasm_v128_load(ext_b + k);
                v_min = wasm_i32x4_min(v_min, vc);
            }
            int32_t m0 = wasm_i32x4_extract_lane(v_min, 0);
            int32_t m1 = wasm_i32x4_extract_lane(v_min, 1);
            int32_t m2 = wasm_i32x4_extract_lane(v_min, 2);
            int32_t m3 = wasm_i32x4_extract_lane(v_min, 3);
            best = i32_min(i32_min(m0, m1), i32_min(m2, m3));
            for (; k <= max_k; k++) {
                if (ext_b[k] < best) best = ext_b[k];
            }
        }
        W[j] = best;
    }

    res.mfe = W[n - 1];

    // 4. Non-recursive stack-based exact Zuker backtracking over W, V, WM, WM2
    TraceFrame stack[1024];
    int32_t sp = 0;
    stack[sp++] = TraceFrame{0, (int16_t)(n - 1), TRACE_W};

    while (sp > 0) {
        TraceFrame f = stack[--sp];
        int32_t i = f.i;
        int32_t j = f.j;
        if (i >= j) continue;

        if (f.kind == TRACE_W) {
            if (W[j] == 0) continue;
            if (j > 0 && W[j] == W[j - 1]) {
                stack[sp++] = TraceFrame{0, (int16_t)(j - 1), TRACE_W};
                continue;
            }
            int32_t max_k = j - MIN_HAIRPIN_LOOP - 1;
            for (int32_t k = 0; k <= max_k; k++) {
                int32_t vkj = V[k * S + j];
                if (vkj >= INF_ENERGY) continue;
                uint8_t pt = BP_PAIR[seq[k]][seq[j]];
                int32_t pref = (k > 0) ? W[k - 1] : 0;
                if (pref + vkj + branch_dangle_term(seq, n, k, j, pt) == W[j]) {
                    if (k > 0) stack[sp++] = TraceFrame{0, (int16_t)(k - 1), TRACE_W};
                    stack[sp++] = TraceFrame{(int16_t)k, (int16_t)j, TRACE_V};
                    break;
                }
            }
        } else if (f.kind == TRACE_V) {
            res.pair_table[i] = (int16_t)j;
            res.pair_table[j] = (int16_t)i;
            res.dot_bracket[i] = '(';
            res.dot_bracket[j] = ')';
            res.num_pairs++;

            int32_t vval = V[i * S + j];
            uint8_t ptype = BP_PAIR[seq[i]][seq[j]];

            // Check Hairpin
            if (eval_hairpin_energy(tp, seq, i, j, ptype) == vval) {
                continue;
            }

            // Check Stack / Bulge / Internal loop
            bool found = false;
            int32_t max_p = i32_min(j - MIN_HAIRPIN_LOOP - 2, i + MAX_INTERNAL_LOOP + 1);
            for (int32_t p = i + 1; p <= max_p && !found; p++) {
                int32_t n1 = p - i - 1;
                int32_t min_q = i32_max(p + MIN_HAIRPIN_LOOP + 1, j - 1 - (MAX_INTERNAL_LOOP - n1));
                const int32_t *V_row_p = V + p * S;
                for (int32_t q = min_q; q < j; q++) {
                    int32_t v_in = V_row_p[q];
                    if (v_in >= INF_ENERGY) continue;
                    uint8_t pt_in = BP_PAIR[seq[p]][seq[q]];
                    if (v_in + eval_loop_energy(tp, seq, i, j, p, q, ptype, BP_REV[pt_in]) == vval) {
                        stack[sp++] = TraceFrame{(int16_t)p, (int16_t)q, TRACE_V};
                        found = true;
                        break;
                    }
                }
            }
            if (found) continue;

            // Otherwise Multibranch loop closing (i, j)
            stack[sp++] = TraceFrame{(int16_t)(i + 1), (int16_t)(j - 1), TRACE_WM2};
        } else if (f.kind == TRACE_WM2) {
            int32_t target = WM2[i * S + j];
            for (int32_t k = i; k < j; k++) {
                if (WM[i * S + k] + WM[(k + 1) * S + j] == target) {
                    stack[sp++] = TraceFrame{(int16_t)(k + 1), (int16_t)j, TRACE_WM};
                    stack[sp++] = TraceFrame{(int16_t)i, (int16_t)k, TRACE_WM};
                    break;
                }
            }
        } else { // TRACE_WM
            int32_t target = WM[i * S + j];
            uint8_t ptype = BP_PAIR[seq[i]][seq[j]];
            if (ptype != 0 && V[i * S + j] < INF_ENERGY) {
                if (V[i * S + j] + ML_INTERN + branch_dangle_term(seq, n, i, j, ptype) == target) {
                    stack[sp++] = TraceFrame{(int16_t)i, (int16_t)j, TRACE_V};
                    continue;
                }
            }
            if (WM[(i + 1) * S + j] + ML_BASE == target) {
                stack[sp++] = TraceFrame{(int16_t)(i + 1), (int16_t)j, TRACE_WM};
                continue;
            }
            if (WM[i * S + (j - 1)] + ML_BASE == target) {
                stack[sp++] = TraceFrame{(int16_t)i, (int16_t)(j - 1), TRACE_WM};
                continue;
            }
            stack[sp++] = TraceFrame{(int16_t)i, (int16_t)j, TRACE_WM2};
        }
    }

    // 5. Independent Turner-2004 energy verification from reconstructed dot-bracket pair tree
    res.verified_energy = verify_tree_energy(tp, seq, n, res.pair_table, 0, n - 1, true, res);
    return res;
}

void zuker_free_result(ZukerFoldResult &res) {
    glorp_free(res.pair_table);
    glorp_free(res.dot_bracket);
    res.pair_table = nullptr;
    res.dot_bracket = nullptr;
}
