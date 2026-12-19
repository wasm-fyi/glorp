#include "mkp_types.hpp"

namespace mkp {

// Chu-Beasley / Pirkul style greedy drop-add repair + 1-opt / 2-opt local polish.
double repair_and_improve(
    const MkpInstance &inst,
    const double *lambda,
    const uint8_t *initial_x,
    uint8_t *out_x,
    int &repairs_done,
    int &swaps_accepted) {
    const int n = inst.n_vars;
    const int mp = inst.m_pad;

    double usage[kMaxCons]{};
    double pseudo_util[kMaxVars]{};
    int order[kMaxVars]{};

    repairs_done++;

    // Normalize pseudo-utility: p_j / sum_i (lambda_i + eps) * (w_{i,j} / max(1, b_i))
    double eff_mult[kMaxCons]{};
    for (int i = 0; i < inst.m_cons; i++) {
        double cap = inst.caps[i] > 1.0 ? inst.caps[i] : 1.0;
        eff_mult[i] = (lambda[i] + 0.05) / cap;
    }

    for (int j = 0; j < n; j++) {
        out_x[j] = initial_x[j];
        if (out_x[j]) {
            simd_axpy_f64(usage, &inst.w_col[j * mp], 1.0, mp);
        }
        double denom = simd_dot_f64(eff_mult, &inst.w_col[j * mp], mp);
        pseudo_util[j] = (denom > 1e-12) ? (inst.profits[j] / denom) : (inst.profits[j] * 1e6);
        order[j] = j;
    }

    // Sort indices by descending pseudo-utility
    for (int a = 1; a < n; a++) {
        int key = order[a];
        double ku = pseudo_util[key];
        int b = a - 1;
        while (b >= 0 && pseudo_util[order[b]] < ku) {
            order[b + 1] = order[b];
            b--;
        }
        order[b + 1] = key;
    }

    // DROP phase: walk from lowest pseudo-utility to highest until all constraints are satisfied
    for (int k = n - 1; k >= 0; k--) {
        if (simd_check_feasible(usage, inst.caps, mp)) break;
        int j = order[k];
        if (!out_x[j]) continue;
        // Prefer dropping items that actually contribute to a violated constraint
        bool helps = false;
        for (int i = 0; i < inst.m_cons; i++) {
            if (usage[i] > inst.caps[i] + 1e-9 && inst.w_col[j * mp + i] > 0.0) {
                helps = true;
                break;
            }
        }
        if (helps) {
            out_x[j] = 0;
            simd_axpy_f64(usage, &inst.w_col[j * mp], -1.0, mp);
        }
    }

    // ADD phase: walk from highest pseudo-utility to lowest, inserting if feasible
    for (int k = 0; k < n; k++) {
        int j = order[k];
        if (out_x[j]) continue;
        double cand_usage[kMaxCons]{};
        for (int i = 0; i < mp; i += 2) {
            v128_t vu = wasm_v128_load(usage + i);
            v128_t vw = wasm_v128_load(&inst.w_col[j * mp + i]);
            wasm_v128_store(cand_usage + i, wasm_f64x2_add(vu, vw));
        }
        if (simd_check_feasible(cand_usage, inst.caps, mp)) {
            out_x[j] = 1;
            for (int i = 0; i < mp; i++) usage[i] = cand_usage[i];
        }
    }

    // 1-drop / 1-or-2-add local search
    for (int pass = 0; pass < 2; pass++) {
        bool improved = false;
        for (int ka = n - 1; ka >= 0; ka--) {
            int j_drop = order[ka];
            if (!out_x[j_drop]) continue;

            double base_usage[kMaxCons]{};
            for (int i = 0; i < mp; i += 2) {
                v128_t vu = wasm_v128_load(usage + i);
                v128_t vw = wasm_v128_load(&inst.w_col[j_drop * mp + i]);
                wasm_v128_store(base_usage + i, wasm_f64x2_sub(vu, vw));
            }

            // Try adding up to 2 highest-utility excluded items that fit in freed slack
            int best_add1 = -1;
            int best_add2 = -1;
            double best_gain = 1e-9;

            for (int kb = 0; kb < n; kb++) {
                int j1 = order[kb];
                if (out_x[j1] || j1 == j_drop) continue;

                double u1[kMaxCons]{};
                for (int i = 0; i < mp; i += 2) {
                    v128_t vu = wasm_v128_load(base_usage + i);
                    v128_t vw = wasm_v128_load(&inst.w_col[j1 * mp + i]);
                    wasm_v128_store(u1 + i, wasm_f64x2_add(vu, vw));
                }
                if (!simd_check_feasible(u1, inst.caps, mp)) continue;

                double g1 = inst.profits[j1] - inst.profits[j_drop];
                if (g1 > best_gain) {
                    best_gain = g1;
                    best_add1 = j1;
                    best_add2 = -1;
                }

                for (int kc = kb + 1; kc < n && kc < kb + 20; kc++) {
                    int j2 = order[kc];
                    if (out_x[j2] || j2 == j_drop) continue;
                    double u2[kMaxCons]{};
                    for (int i = 0; i < mp; i += 2) {
                        v128_t vu = wasm_v128_load(u1 + i);
                        v128_t vw = wasm_v128_load(&inst.w_col[j2 * mp + i]);
                        wasm_v128_store(u2 + i, wasm_f64x2_add(vu, vw));
                    }
                    if (!simd_check_feasible(u2, inst.caps, mp)) continue;
                    double g2 = g1 + inst.profits[j2];
                    if (g2 > best_gain) {
                        best_gain = g2;
                        best_add1 = j1;
                        best_add2 = j2;
                    }
                }
            }

            if (best_add1 >= 0) {
                out_x[j_drop] = 0;
                out_x[best_add1] = 1;
                if (best_add2 >= 0) out_x[best_add2] = 1;
                for (int i = 0; i < mp; i++) usage[i] = base_usage[i];
                simd_axpy_f64(usage, &inst.w_col[best_add1 * mp], 1.0, mp);
                if (best_add2 >= 0) simd_axpy_f64(usage, &inst.w_col[best_add2 * mp], 1.0, mp);
                swaps_accepted++;
                improved = true;
            }
        }
        if (!improved) break;
    }

    double total = 0.0;
    for (int j = 0; j < n; j++) {
        if (out_x[j]) total += inst.profits[j];
    }
    return total;
}

} // namespace mkp
