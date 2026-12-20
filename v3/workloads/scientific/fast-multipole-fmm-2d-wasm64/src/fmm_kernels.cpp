#include "fmm_kernels.hpp"
#include <string.h>
#include <math.h>

namespace fmm {

// 1. P2M: Particle-to-Multipole on every leaf node
static void pass_p2m(QuadTree &tree, const Particle *particles, const FmmTables &tables) {
    for (int32_t idx = 0; idx < tree.num_nodes; ++idx) {
        QuadNode &nd = tree.nodes[idx];
        if (!nd.is_leaf) continue;

        v128_t Mv[FMM_TERMS];
        for (int k = 0; k < FMM_TERMS; ++k) Mv[k] = wasm_f64x2_splat(0.0);

        double q_sum = 0.0;
        for (int32_t i = nd.p_begin; i < nd.p_begin + nd.p_count; ++i) {
            double q = particles[i].q;
            q_sum += q;
            v128_t dz = wasm_f64x2_make(particles[i].x - nd.cx, particles[i].y - nd.cy);
            v128_t zpow = wasm_f64x2_make(q, 0.0);
            for (int k = 1; k <= FMM_ORDER; ++k) {
                zpow = simd_cmul(zpow, dz);
                Mv[k] = wasm_f64x2_sub(Mv[k], simd_cscale(zpow, tables.inv_k[k]));
            }
        }
        Mv[0] = wasm_f64x2_make(q_sum, 0.0);
        for (int k = 0; k < FMM_TERMS; ++k) {
            v_store_c(nd.M[k], Mv[k]);
        }
    }
}

// 2. M2M: Upward pass translating child multipoles to parent multipoles
static void pass_m2m(QuadTree &tree, const FmmTables &tables) {
    for (int lvl = tree.max_level; lvl >= 1; --lvl) {
        int32_t off = tree.level_offsets[lvl];
        int32_t cnt = tree.level_counts[lvl];
        for (int32_t t = 0; t < cnt; ++t) {
            int32_t c_idx = tree.level_nodes[off + t];
            const QuadNode &child = tree.nodes[c_idx];
            QuadNode &parent = tree.nodes[child.parent];

            v128_t d = wasm_f64x2_make(child.cx - parent.cx, child.cy - parent.cy);
            v128_t dpow[FMM_TERMS];
            dpow[0] = wasm_f64x2_make(1.0, 0.0);
            for (int k = 1; k <= FMM_ORDER; ++k) {
                dpow[k] = simd_cmul(dpow[k - 1], d);
            }

            v128_t a0 = v_load_c(child.M[0]);
            v128_t pM0 = wasm_f64x2_add(v_load_c(parent.M[0]), a0);
            v_store_c(parent.M[0], pM0);

            v128_t cM[FMM_TERMS];
            for (int k = 1; k <= FMM_ORDER; ++k) cM[k] = v_load_c(child.M[k]);

            for (int l = 1; l <= FMM_ORDER; ++l) {
                // -a0 * d^l / l
                v128_t acc = simd_cscale(simd_cmul(a0, dpow[l]), -tables.inv_k[l]);
                for (int k = 1; k <= l; ++k) {
                    double bin = tables.binom[l - 1][k - 1];
                    v128_t term = simd_cmul(cM[k], dpow[l - k]);
                    acc = wasm_f64x2_add(acc, simd_cscale(term, bin));
                }
                v128_t pMl = wasm_f64x2_add(v_load_c(parent.M[l]), acc);
                v_store_c(parent.M[l], pMl);
            }
        }
    }
}

// 3. M2L (List 2) + P2L (List 4): Far-field translations into local Taylor expansions
static void pass_m2l_and_p2l(QuadTree &tree, const Particle *particles, const FmmTables &tables) {
    for (int32_t t_idx = 0; t_idx < tree.num_nodes; ++t_idx) {
        QuadNode &target = tree.nodes[t_idx];
        if (target.list2.count == 0 && target.list4.count == 0) continue;

        v128_t Lacc[FMM_TERMS];
        for (int l = 0; l < FMM_TERMS; ++l) Lacc[l] = v_load_c(target.L[l]);

        // List 2: M2L from well-separated source boxes
        for (int32_t m = 0; m < target.list2.count; ++m) {
            const QuadNode &src = tree.nodes[target.list2.items[m]];
            Complex D_c(target.cx - src.cx, target.cy - src.cy);
            Complex invD1_c = c_inv(D_c);
            Complex logD_c = c_log(D_c);

            v128_t invD1 = v_load_c(invD1_c);
            v128_t invD[FMM_TERMS];
            invD[0] = wasm_f64x2_make(1.0, 0.0);
            for (int k = 1; k <= FMM_ORDER; ++k) {
                invD[k] = simd_cmul(invD[k - 1], invD1);
            }

            v128_t a0 = v_load_c(src.M[0]);
            v128_t scaled_a[FMM_TERMS];
            v128_t sum_c0 = simd_cmul(a0, v_load_c(logD_c));
            for (int k = 1; k <= FMM_ORDER; ++k) {
                scaled_a[k] = simd_cmul(v_load_c(src.M[k]), invD[k]);
                sum_c0 = wasm_f64x2_add(sum_c0, scaled_a[k]);
            }
            Lacc[0] = wasm_f64x2_add(Lacc[0], sum_c0);

            for (int l = 1; l <= FMM_ORDER; ++l) {
                v128_t s = wasm_f64x2_splat(0.0);
                for (int k = 1; k <= FMM_ORDER; ++k) {
                    double bin = tables.binom[k + l - 1][l];
                    s = wasm_f64x2_add(s, simd_cscale(scaled_a[k], bin));
                }
                double sgn = tables.alt_sign[l];
                v128_t combined = wasm_f64x2_sub(
                    simd_cscale(s, sgn),
                    simd_cscale(a0, sgn * tables.inv_k[l])
                );
                Lacc[l] = wasm_f64x2_add(Lacc[l], simd_cmul(combined, invD[l]));
            }
        }

        // List 4: P2L from well-separated small source leaves
        for (int32_t m = 0; m < target.list4.count; ++m) {
            const QuadNode &src = tree.nodes[target.list4.items[m]];
            for (int32_t j = src.p_begin; j < src.p_begin + src.p_count; ++j) {
                double q = particles[j].q;
                Complex D_c(target.cx - particles[j].x, target.cy - particles[j].y);
                Complex invD1_c = c_inv(D_c);
                Complex logD_c = c_log(D_c);

                Lacc[0] = wasm_f64x2_add(Lacc[0], simd_cscale(v_load_c(logD_c), q));

                v128_t invD1 = v_load_c(invD1_c);
                v128_t pwr = wasm_f64x2_make(q, 0.0);
                for (int l = 1; l <= FMM_ORDER; ++l) {
                    pwr = simd_cmul(pwr, invD1);
                    double coeff = -tables.alt_sign[l] * tables.inv_k[l];
                    Lacc[l] = wasm_f64x2_add(Lacc[l], simd_cscale(pwr, coeff));
                }
            }
        }

        for (int l = 0; l < FMM_TERMS; ++l) v_store_c(target.L[l], Lacc[l]);
    }
}

// 4. L2L: Downward pass shifting parent local Taylor expansions to children
static void pass_l2l(QuadTree &tree, const FmmTables &tables) {
    for (int lvl = 0; lvl < tree.max_level; ++lvl) {
        int32_t off = tree.level_offsets[lvl];
        int32_t cnt = tree.level_counts[lvl];
        for (int32_t t = 0; t < cnt; ++t) {
            int32_t p_idx = tree.level_nodes[off + t];
            const QuadNode &parent = tree.nodes[p_idx];
            if (parent.is_leaf) continue;

            v128_t pL[FMM_TERMS];
            for (int k = 0; k < FMM_TERMS; ++k) pL[k] = v_load_c(parent.L[k]);

            for (int q = 0; q < 4; ++q) {
                int32_t c_idx = parent.children[q];
                if (c_idx < 0) continue;
                QuadNode &child = tree.nodes[c_idx];

                v128_t d = wasm_f64x2_make(child.cx - parent.cx, child.cy - parent.cy);
                v128_t dpow[FMM_TERMS];
                dpow[0] = wasm_f64x2_make(1.0, 0.0);
                for (int k = 1; k <= FMM_ORDER; ++k) {
                    dpow[k] = simd_cmul(dpow[k - 1], d);
                }

                for (int l = 0; l <= FMM_ORDER; ++l) {
                    v128_t acc = v_load_c(child.L[l]);
                    for (int k = l; k <= FMM_ORDER; ++k) {
                        double bin = tables.binom[k][l];
                        v128_t term = simd_cmul(pL[k], dpow[k - l]);
                        acc = wasm_f64x2_add(acc, simd_cscale(term, bin));
                    }
                    v_store_c(child.L[l], acc);
                }
            }
        }
    }
}

// 5. L2P + M2P (List 3) + P2P (List 1): Evaluate local, far-multipole, and direct near-field
static void pass_evaluate_leaves(const QuadTree &tree, const Particle *particles, PotentialField *out) {
    for (int32_t idx = 0; idx < tree.num_nodes; ++idx) {
        const QuadNode &leaf = tree.nodes[idx];
        if (!leaf.is_leaf) continue;

        v128_t cL[FMM_TERMS];
        for (int l = 0; l < FMM_TERMS; ++l) cL[l] = v_load_c(leaf.L[l]);

        // L2P via Horner's method for both psi(u) and psi'(u)
        for (int32_t i = leaf.p_begin; i < leaf.p_begin + leaf.p_count; ++i) {
            v128_t u = wasm_f64x2_make(particles[i].x - leaf.cx, particles[i].y - leaf.cy);
            v128_t val = cL[FMM_ORDER];
            v128_t drv = simd_cscale(cL[FMM_ORDER], static_cast<double>(FMM_ORDER));
            for (int l = FMM_ORDER - 1; l >= 1; --l) {
                val = wasm_f64x2_add(simd_cmul(val, u), cL[l]);
                drv = wasm_f64x2_add(simd_cmul(drv, u), simd_cscale(cL[l], static_cast<double>(l)));
            }
            val = wasm_f64x2_add(simd_cmul(val, u), cL[0]);

            out[i].phi += wasm_f64x2_extract_lane(val, 0);
            out[i].fx  += wasm_f64x2_extract_lane(drv, 0);
            out[i].fy  -= wasm_f64x2_extract_lane(drv, 1);
        }

        // List 3: M2P from well-separated small source boxes
        for (int32_t m = 0; m < leaf.list3.count; ++m) {
            const QuadNode &src = tree.nodes[leaf.list3.items[m]];
            v128_t sM[FMM_TERMS];
            for (int k = 0; k < FMM_TERMS; ++k) sM[k] = v_load_c(src.M[k]);
            double a0 = src.M[0].re;

            for (int32_t i = leaf.p_begin; i < leaf.p_begin + leaf.p_count; ++i) {
                Complex w(particles[i].x - src.cx, particles[i].y - src.cy);
                Complex invw_c = c_inv(w);
                Complex logw_c = c_log(w);

                v128_t invw = v_load_c(invw_c);
                v128_t pwr = invw;
                v128_t val = simd_cscale(v_load_c(logw_c), a0);
                v128_t drv = simd_cscale(invw, a0);

                for (int k = 1; k <= FMM_ORDER; ++k) {
                    val = wasm_f64x2_add(val, simd_cmul(sM[k], pwr));
                    pwr = simd_cmul(pwr, invw);
                    drv = wasm_f64x2_sub(drv, simd_cscale(simd_cmul(sM[k], pwr), static_cast<double>(k)));
                }

                out[i].phi += wasm_f64x2_extract_lane(val, 0);
                out[i].fx  += wasm_f64x2_extract_lane(drv, 0);
                out[i].fy  -= wasm_f64x2_extract_lane(drv, 1);
            }
        }

        // List 1: P2P direct near-field summation (2 target particles at a time via f64x2 SIMD128)
        for (int32_t m = 0; m < leaf.list1.count; ++m) {
            const QuadNode &src = tree.nodes[leaf.list1.items[m]];
            bool self_box = (leaf.list1.items[m] == idx);
            int32_t i = leaf.p_begin;
            int32_t i_end = leaf.p_begin + leaf.p_count;

            if (!self_box) {
                for (; i + 1 < i_end; i += 2) {
                    v128_t tx = wasm_f64x2_make(particles[i].x, particles[i + 1].x);
                    v128_t ty = wasm_f64x2_make(particles[i].y, particles[i + 1].y);
                    v128_t fx_acc = wasm_f64x2_splat(0.0);
                    v128_t fy_acc = wasm_f64x2_splat(0.0);
                    double phi0 = 0.0, phi1 = 0.0;

                    for (int32_t j = src.p_begin; j < src.p_begin + src.p_count; ++j) {
                        v128_t dx = wasm_f64x2_sub(tx, wasm_f64x2_splat(particles[j].x));
                        v128_t dy = wasm_f64x2_sub(ty, wasm_f64x2_splat(particles[j].y));
                        v128_t r2 = wasm_f64x2_add(wasm_f64x2_mul(dx, dx), wasm_f64x2_mul(dy, dy));
                        double r2_0 = wasm_f64x2_extract_lane(r2, 0);
                        double r2_1 = wasm_f64x2_extract_lane(r2, 1);
                        double qj = particles[j].q;
                        phi0 += 0.5 * qj * log(r2_0);
                        phi1 += 0.5 * qj * log(r2_1);

                        v128_t q_over_r2 = wasm_f64x2_div(wasm_f64x2_splat(qj), r2);
                        fx_acc = wasm_f64x2_add(fx_acc, wasm_f64x2_mul(dx, q_over_r2));
                        fy_acc = wasm_f64x2_add(fy_acc, wasm_f64x2_mul(dy, q_over_r2));
                    }
                    out[i].phi     += phi0;
                    out[i + 1].phi += phi1;
                    out[i].fx      += wasm_f64x2_extract_lane(fx_acc, 0);
                    out[i + 1].fx  += wasm_f64x2_extract_lane(fx_acc, 1);
                    out[i].fy      += wasm_f64x2_extract_lane(fy_acc, 0);
                    out[i + 1].fy  += wasm_f64x2_extract_lane(fy_acc, 1);
                }
            }

            // Remainder or self-box (skipping i == j)
            for (; i < i_end; ++i) {
                double xi = particles[i].x;
                double yi = particles[i].y;
                double phi = 0.0, fx = 0.0, fy = 0.0;
                for (int32_t j = src.p_begin; j < src.p_begin + src.p_count; ++j) {
                    if (i == j) continue;
                    double dx = xi - particles[j].x;
                    double dy = yi - particles[j].y;
                    double r2 = dx * dx + dy * dy;
                    if (r2 < 1e-28) continue;
                    double qj = particles[j].q;
                    double inv_r2 = qj / r2;
                    phi += 0.5 * qj * log(r2);
                    fx  += dx * inv_r2;
                    fy  += dy * inv_r2;
                }
                out[i].phi += phi;
                out[i].fx  += fx;
                out[i].fy  += fy;
            }
        }
    }
}

void fmm_solve(QuadTree &tree, const Particle *particles, int32_t n,
               const FmmTables &tables, PotentialField *out) {
    memset(out, 0, static_cast<size_t>(n) * sizeof(PotentialField));
    pass_p2m(tree, particles, tables);
    pass_m2m(tree, tables);
    pass_m2l_and_p2l(tree, particles, tables);
    pass_l2l(tree, tables);
    pass_evaluate_leaves(tree, particles, out);
}

void fmm_direct_subset(const Particle *particles, int32_t n,
                       const int32_t *sample_indices, int32_t num_samples,
                       PotentialField *out_exact) {
    for (int32_t s = 0; s < num_samples; ++s) {
        int32_t i = sample_indices[s];
        double xi = particles[i].x;
        double yi = particles[i].y;
        double phi = 0.0, fx = 0.0, fy = 0.0;
        for (int32_t j = 0; j < n; ++j) {
            if (i == j) continue;
            double dx = xi - particles[j].x;
            double dy = yi - particles[j].y;
            double r2 = dx * dx + dy * dy;
            if (r2 < 1e-28) continue;
            double qj = particles[j].q;
            double inv_r2 = qj / r2;
            phi += 0.5 * qj * log(r2);
            fx  += dx * inv_r2;
            fy  += dy * inv_r2;
        }
        out_exact[s] = {phi, fx, fy};
    }
}

} // namespace fmm
