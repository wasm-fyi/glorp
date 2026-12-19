#include "phylo_tree.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline double rng_u01(uint64_t* state) {
    uint64_t r = glorp_splitmix64(state);
    return (double)(r >> 11) * (1.0 / 9007199254740992.0);
}

static inline v128_t iupac_to_clv(uint8_t mask) {
    float a = (mask & 1u) ? 1.0f : 0.0f;
    float c = (mask & 2u) ? 1.0f : 0.0f;
    float g = (mask & 4u) ? 1.0f : 0.0f;
    float t = (mask & 8u) ? 1.0f : 0.0f;
    return wasm_f32x4_make(a, c, g, t);
}

static void dfs_post(PhyloWorkspace* ws, int u) {
    if (!ws->nodes[u].is_tip) {
        dfs_post(ws, ws->nodes[u].left);
        dfs_post(ws, ws->nodes[u].right);
    }
    ws->post_order[ws->post_len++] = u;
}

void build_post_order(PhyloWorkspace* ws) {
    ws->post_len = 0;
    dfs_post(ws, ws->root);
}

PhyloWorkspace* create_phylo_workspace(uint64_t seed, const GtrGammaModel& true_model) {
    PhyloWorkspace* ws = (PhyloWorkspace*)glorp_calloc(1, sizeof(PhyloWorkspace));
    ws->clv = (v128_t*)glorp_calloc((size_t)NUM_NODES * 4u * (size_t)NUM_SITES, sizeof(v128_t));
    ws->scale_exp = (int32_t*)glorp_calloc((size_t)NUM_NODES * 4u * (size_t)NUM_SITES, sizeof(int32_t));

    // Build a balanced-with-random-jitter rooted binary tree over NUM_TAXA leaves (0..NUM_TAXA-1)
    // Internal nodes are NUM_TAXA .. NUM_NODES-1
    int active[NUM_TAXA];
    for (int i = 0; i < NUM_TAXA; ++i) {
        ws->nodes[i].left = -1;
        ws->nodes[i].right = -1;
        ws->nodes[i].parent = -1;
        ws->nodes[i].is_tip = true;
        ws->nodes[i].branch = 0.04 + 0.22 * rng_u01(&seed);
        active[i] = i;
    }

    int count = NUM_TAXA;
    int next_internal = NUM_TAXA;
    while (count > 1) {
        int i1 = (int)(glorp_splitmix64(&seed) % (uint64_t)count);
        int n1 = active[i1];
        active[i1] = active[count - 1];
        --count;

        int i2 = (int)(glorp_splitmix64(&seed) % (uint64_t)count);
        int n2 = active[i2];
        active[i2] = active[count - 1];
        --count;

        int p = next_internal++;
        ws->nodes[p].left = n1;
        ws->nodes[p].right = n2;
        ws->nodes[p].parent = -1;
        ws->nodes[p].is_tip = false;
        ws->nodes[p].branch = 0.03 + 0.18 * rng_u01(&seed);
        ws->nodes[n1].parent = p;
        ws->nodes[n2].parent = p;
        active[count++] = p;
    }
    ws->root = active[0];
    ws->nodes[ws->root].branch = 0.0;
    build_post_order(ws);

    // Simulate DNA sequence evolution down the true tree from root -> tips
    uint8_t node_state[NUM_NODES][NUM_SITES];
    for (int s = 0; s < NUM_SITES; ++s) {
        double u = rng_u01(&seed);
        double cum = 0.0;
        uint8_t base = 3;
        for (int b = 0; b < 4; ++b) {
            cum += true_model.pi[b];
            if (u <= cum) { base = (uint8_t)b; break; }
        }
        node_state[ws->root][s] = base;
        ws->site_weights[s] = 1 + (int32_t)(glorp_splitmix64(&seed) % 5u);
    }

    // Pre-order simulation (reverse post-order excluding root)
    for (int idx = ws->post_len - 2; idx >= 0; --idx) {
        int v = ws->post_order[idx];
        int p = ws->nodes[v].parent;
        TransMatrices4Cat tm;
        compute_transition_4cat(ws->nodes[v].branch, true_model, tm);

        for (int s = 0; s < NUM_SITES; ++s) {
            int cat = s & 3;
            uint8_t parent_base = node_state[p][s];
            // Row parent_base of P: extract P[parent_base][0..3]
            float p_row[4];
            for (int b = 0; b < 4; ++b) {
                float col_arr[4];
                wasm_v128_store(col_arr, tm.col[cat][b]);
                p_row[b] = col_arr[parent_base];
            }
            double u = rng_u01(&seed);
            double cum = 0.0;
            uint8_t child_base = 3;
            for (int b = 0; b < 4; ++b) {
                cum += (double)p_row[b];
                if (u <= cum) { child_base = (uint8_t)b; break; }
            }
            node_state[v][s] = child_base;
        }
    }

    // Populate tip IUPAC masks with ~3% ambiguity codes (R, Y, N)
    for (int t = 0; t < NUM_TAXA; ++t) {
        for (int s = 0; s < NUM_SITES; ++s) {
            uint8_t mask = (uint8_t)(1u << node_state[t][s]);
            uint64_t r = glorp_splitmix64(&seed) & 127u;
            if (r == 0) mask = 0x0Fu;       // N
            else if (r == 1) mask = 0x05u;  // R (A|G)
            else if (r == 2) mask = 0x0Au;  // Y (C|T)
            ws->tips[t][s] = mask;
        }
    }

    // Initialize tip CLVs once (scale_exp stays 0 for tips)
    for (int t = 0; t < NUM_TAXA; ++t) {
        for (int c = 0; c < 4; ++c) {
            size_t base_off = ((size_t)t * 4u + (size_t)c) * (size_t)NUM_SITES;
            for (int s = 0; s < NUM_SITES; ++s) {
                ws->clv[base_off + (size_t)s] = iupac_to_clv(ws->tips[t][s]);
                ws->scale_exp[base_off + (size_t)s] = 0;
            }
        }
    }

    // Perturb branch lengths away from true tree so optimization has real work to do
    for (int i = 0; i < NUM_NODES; ++i) {
        if (i != ws->root) {
            ws->nodes[i].branch *= (0.75 + 0.55 * rng_u01(&seed));
        }
    }
    return ws;
}

static inline v128_t mul_mat4_clv(const v128_t col[4], v128_t clv) {
    v128_t c0 = wasm_f32x4_mul(col[0], wasm_i32x4_shuffle(clv, clv, 0, 0, 0, 0));
    v128_t c1 = wasm_f32x4_mul(col[1], wasm_i32x4_shuffle(clv, clv, 1, 1, 1, 1));
    v128_t c2 = wasm_f32x4_mul(col[2], wasm_i32x4_shuffle(clv, clv, 2, 2, 2, 2));
    v128_t c3 = wasm_f32x4_mul(col[3], wasm_i32x4_shuffle(clv, clv, 3, 3, 3, 3));
    return wasm_f32x4_add(wasm_f32x4_add(c0, c1), wasm_f32x4_add(c2, c3));
}

__attribute__((noinline))
PruneSummary felsenstein_log_likelihood(PhyloWorkspace* ws, const GtrGammaModel& model) {
    uint32_t rescale_events = 0;
    const v128_t scale_up = wasm_f32x4_splat(1048576.0f); // 2^20
    const float rescale_thresh = 9.53674316e-7f;           // 2^-20

    // Precompute transition matrices for every non-root node
    TransMatrices4Cat tm_cache[NUM_NODES];
    for (int i = 0; i < NUM_NODES; ++i) {
        if (i != ws->root) {
            compute_transition_4cat(ws->nodes[i].branch, model, tm_cache[i]);
        }
    }

    for (int idx = 0; idx < ws->post_len; ++idx) {
        int u = ws->post_order[idx];
        if (ws->nodes[u].is_tip) continue;

        int L = ws->nodes[u].left;
        int R = ws->nodes[u].right;
        const TransMatrices4Cat& tmL = tm_cache[L];
        const TransMatrices4Cat& tmR = tm_cache[R];

        for (int c = 0; c < 4; ++c) {
            size_t offU = ((size_t)u * 4u + (size_t)c) * (size_t)NUM_SITES;
            size_t offL = ((size_t)L * 4u + (size_t)c) * (size_t)NUM_SITES;
            size_t offR = ((size_t)R * 4u + (size_t)c) * (size_t)NUM_SITES;

            v128_t* __restrict__ clvU = ws->clv + offU;
            const v128_t* __restrict__ clvL = ws->clv + offL;
            const v128_t* __restrict__ clvR = ws->clv + offR;

            int32_t* __restrict__ expU = ws->scale_exp + offU;
            const int32_t* __restrict__ expL = ws->scale_exp + offL;
            const int32_t* __restrict__ expR = ws->scale_exp + offR;

            for (int s = 0; s < NUM_SITES; ++s) {
                v128_t pL = mul_mat4_clv(tmL.col[c], clvL[s]);
                v128_t pR = mul_mat4_clv(tmR.col[c], clvR[s]);
                v128_t prod = wasm_f32x4_mul(pL, pR);

                int32_t e = expL[s] + expR[s];

                // Horizontal max across 4 nucleotide states
                v128_t m1 = wasm_f32x4_max(prod, wasm_i32x4_shuffle(prod, prod, 2, 3, 0, 1));
                v128_t m2 = wasm_f32x4_max(m1, wasm_i32x4_shuffle(m1, m1, 1, 0, 3, 2));
                float max_val = wasm_f32x4_extract_lane(m2, 0);

                if (max_val > 0.0f && max_val < rescale_thresh) {
                    prod = wasm_f32x4_mul(prod, scale_up);
                    e += 20;
                    ++rescale_events;
                }
                clvU[s] = prod;
                expU[s] = e;
            }
        }
    }

    // Root likelihood across 4 Gamma categories
    const v128_t pi_vec = wasm_f32x4_make(
        (float)model.pi[0], (float)model.pi[1], (float)model.pi[2], (float)model.pi[3]);
    const double ln2 = 0.69314718055994530942;
    const double log_025 = -1.38629436111989061883; // ln(1/4)

    double total_ll = 0.0;
    v128_t site_score_acc = wasm_i32x4_splat(0);

    for (int s = 0; s < NUM_SITES; ++s) {
        double cat_ll[4];
        double max_cat_ll = -1e300;
        for (int c = 0; c < 4; ++c) {
            size_t offRoot = ((size_t)ws->root * 4u + (size_t)c) * (size_t)NUM_SITES + (size_t)s;
            v128_t weighted = wasm_f32x4_mul(ws->clv[offRoot], pi_vec);
            v128_t sum1 = wasm_f32x4_add(weighted, wasm_i32x4_shuffle(weighted, weighted, 2, 3, 0, 1));
            v128_t sum2 = wasm_f32x4_add(sum1, wasm_i32x4_shuffle(sum1, sum1, 1, 0, 3, 2));
            double L_sc = (double)wasm_f32x4_extract_lane(sum2, 0);
            int32_t e = ws->scale_exp[offRoot];
            double ll_c = (L_sc > 1e-38) ? (log(L_sc) - (double)e * ln2) : -120.0;
            cat_ll[c] = ll_c;
            if (ll_c > max_cat_ll) max_cat_ll = ll_c;
        }
        double sum_exp = 0.0;
        for (int c = 0; c < 4; ++c) {
            sum_exp += exp(cat_ll[c] - max_cat_ll);
        }
        double site_ll = max_cat_ll + log(sum_exp) + log_025;
        total_ll += (double)ws->site_weights[s] * site_ll;

        // Exercise saturating float-to-int SIMD (nontrapping-fptoint)
        v128_t scaled = wasm_f32x4_make(
            (float)(-cat_ll[0] * 100.0), (float)(-cat_ll[1] * 100.0),
            (float)(-cat_ll[2] * 100.0), (float)(-cat_ll[3] * 100.0));
        v128_t q = wasm_i32x4_trunc_sat_f32x4(scaled);
        site_score_acc = wasm_i32x4_add(site_score_acc, q);
    }

    int32_t qsum = wasm_i32x4_extract_lane(site_score_acc, 0)
                 + wasm_i32x4_extract_lane(site_score_acc, 1)
                 + wasm_i32x4_extract_lane(site_score_acc, 2)
                 + wasm_i32x4_extract_lane(site_score_acc, 3);

    return PruneSummary{ total_ll, rescale_events, qsum };
}

static double optimize_single_branch(PhyloWorkspace* ws, const GtrGammaModel& model, int node) {
    double a = 0.002;
    double b = 0.65;
    const double phi = 0.6180339887498949;
    double c = b - phi * (b - a);
    double d = a + phi * (b - a);

    ws->nodes[node].branch = c;
    double fc = felsenstein_log_likelihood(ws, model).log_likelihood;
    ws->nodes[node].branch = d;
    double fd = felsenstein_log_likelihood(ws, model).log_likelihood;

    for (int it = 0; it < 6; ++it) {
        if (fc > fd) {
            b = d;
            d = c;
            fd = fc;
            c = b - phi * (b - a);
            ws->nodes[node].branch = c;
            fc = felsenstein_log_likelihood(ws, model).log_likelihood;
        } else {
            a = c;
            c = d;
            fc = fd;
            d = a + phi * (b - a);
            ws->nodes[node].branch = d;
            fd = felsenstein_log_likelihood(ws, model).log_likelihood;
        }
    }
    if (fc > fd) {
        ws->nodes[node].branch = c;
        return fc;
    } else {
        ws->nodes[node].branch = d;
        return fd;
    }
}

double optimize_branches_and_nni(PhyloWorkspace* ws, const GtrGammaModel& model, int rounds) {
    double best_ll = felsenstein_log_likelihood(ws, model).log_likelihood;

    // Optimize subset of branches via golden-section search
    for (int r = 0; r < rounds; ++r) {
        for (int i = 0; i < NUM_NODES; i += 6) {
            if (i != ws->root) {
                best_ll = optimize_single_branch(ws, model, i);
            }
        }
    }

    // Evaluate NNI moves on internal edges (child u of parent p, swapping u's child with u's sibling)
    for (int u = NUM_TAXA; u < NUM_NODES; ++u) {
        int p = ws->nodes[u].parent;
        if (p < 0) continue;
        int sibling = (ws->nodes[p].left == u) ? ws->nodes[p].right : ws->nodes[p].left;
        int uL = ws->nodes[u].left;
        int uR = ws->nodes[u].right;

        // NNI Move 1: swap uL with sibling
        ws->nodes[u].left = sibling;
        ws->nodes[sibling].parent = u;
        if (ws->nodes[p].left == sibling) ws->nodes[p].left = uL;
        else ws->nodes[p].right = uL;
        ws->nodes[uL].parent = p;
        build_post_order(ws);
        double ll1 = felsenstein_log_likelihood(ws, model).log_likelihood;

        // NNI Move 2: restore uL, swap uR with sibling
        if (ws->nodes[p].left == uL) ws->nodes[p].left = uR;
        else ws->nodes[p].right = uR;
        ws->nodes[uR].parent = p;
        ws->nodes[u].left = uL;
        ws->nodes[uL].parent = u;
        ws->nodes[u].right = sibling;
        ws->nodes[sibling].parent = u;
        build_post_order(ws);
        double ll2 = felsenstein_log_likelihood(ws, model).log_likelihood;

        if (ll1 > best_ll && ll1 >= ll2) {
            // Apply Move 1
            ws->nodes[u].right = uR;
            ws->nodes[uR].parent = u;
            ws->nodes[u].left = sibling;
            ws->nodes[sibling].parent = u;
            if (ws->nodes[p].left == uR) ws->nodes[p].left = uL;
            else ws->nodes[p].right = uL;
            ws->nodes[uL].parent = p;
            build_post_order(ws);
            best_ll = ll1;
        } else if (ll2 > best_ll) {
            // Keep Move 2
            best_ll = ll2;
        } else {
            // Revert to original topology
            ws->nodes[u].right = uR;
            ws->nodes[uR].parent = u;
            if (ws->nodes[p].left == uR) ws->nodes[p].left = sibling;
            else ws->nodes[p].right = sibling;
            ws->nodes[sibling].parent = p;
            build_post_order(ws);
        }
    }
    return best_ll;
}
