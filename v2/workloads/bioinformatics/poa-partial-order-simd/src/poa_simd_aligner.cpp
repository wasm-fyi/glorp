#include "poa_simd_aligner.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static constexpr int16_t POA_NEG_INF = -16000;

static inline int16_t sat_add16(int16_t a, int16_t b) {
    int32_t s = (int32_t)a + (int32_t)b;
    if (s < -32768) return -32768;
    if (s > 32767) return 32767;
    return (int16_t)s;
}

static inline int32_t i32_clamp(int32_t v, int32_t lo, int32_t hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

void PoaAlignWorkspace::init() {
    profile = nullptr;
    profile_cap = 0;
    H_slab = nullptr;
    E_slab = nullptr;
    F_slab = nullptr;
    slab_cap = 0;
    node_col_pos = nullptr;
    node_cap = 0;
}

void PoaAlignWorkspace::ensure(int32_t n_nodes, int32_t padded_len, int32_t row_stride) {
    size_t want_prof = (size_t)(4 * padded_len);
    if (want_prof > profile_cap) {
        size_t nc = want_prof * 2;
        if (nc < 2048) nc = 2048;
        glorp_free(profile);
        profile = (int16_t *)glorp_malloc(nc * sizeof(int16_t));
        profile_cap = nc;
    }

    size_t want_slab = (size_t)(n_nodes + 1) * (size_t)row_stride;
    if (want_slab > slab_cap) {
        size_t nc = want_slab * 2;
        if (nc < 262144) nc = 262144;
        glorp_free(H_slab);
        glorp_free(E_slab);
        glorp_free(F_slab);
        H_slab = (int16_t *)glorp_malloc(nc * sizeof(int16_t));
        E_slab = (int16_t *)glorp_malloc(nc * sizeof(int16_t));
        F_slab = (int16_t *)glorp_malloc(nc * sizeof(int16_t));
        slab_cap = nc;
    }

    if (n_nodes > node_cap) {
        int32_t nc = n_nodes * 2;
        if (nc < 1024) nc = 1024;
        glorp_free(node_col_pos);
        node_col_pos = (int32_t *)glorp_malloc((size_t)nc * sizeof(int32_t));
        node_cap = nc;
    }
}

void PoaAlignWorkspace::destroy() {
    glorp_free(profile);
    glorp_free(H_slab);
    glorp_free(E_slab);
    glorp_free(F_slab);
    glorp_free(node_col_pos);
    init();
}

PoaAlignResult poa_align_simd128(
    const PoaGraph &graph,
    const uint8_t *seq,
    int32_t seq_len,
    const PoaAlignParams &params,
    PoaAlignWorkspace &ws,
    int32_t *out_alignment
) {
    PoaAlignResult res{0, 0, 0, 0};
    for (int32_t j = 0; j < seq_len; j++) out_alignment[j] = -1;
    if (seq_len <= 0 || graph.n_nodes == 0) return res;

    const int32_t n_nodes = graph.n_nodes;
    const int32_t num_chunks = (seq_len + 7) >> 3;
    const int32_t padded_len = num_chunks << 3;
    // Row layout: 8 leading int16 slots (index -1 holds column 0), then padded_len slots
    const int32_t row_stride = padded_len + 8;

    ws.ensure(n_nodes, padded_len, row_stride);

    int16_t *profile = ws.profile;
    int16_t *H_slab = ws.H_slab;
    int16_t *E_slab = ws.E_slab;
    int16_t *F_slab = ws.F_slab;
    int32_t *node_col_pos = ws.node_col_pos;

    // 1. Precompute 4-base SIMD sequence profile: profile[base][j]
    for (int32_t b = 0; b < 4; b++) {
        int16_t *pb = profile + b * padded_len;
        for (int32_t j = 0; j < seq_len; j++) {
            pb[j] = (seq[j] == (uint8_t)b) ? params.match : params.mismatch;
        }
        for (int32_t j = seq_len; j < padded_len; j++) {
            pb[j] = params.mismatch;
        }
    }

    // Row `n_nodes` serves as the virtual root predecessor for DAG source nodes (n_in == 0)
    int16_t *H_root = H_slab + (size_t)n_nodes * row_stride + 8;
    int16_t *F_root = F_slab + (size_t)n_nodes * row_stride + 8;
    for (int32_t k = -8; k < padded_len; k++) {
        H_root[k] = POA_NEG_INF;
        F_root[k] = POA_NEG_INF;
    }
    H_root[-1] = 0;
    for (int32_t j = 0; j < padded_len; j++) {
        int32_t v = (int32_t)params.gap_open + j * (int32_t)params.gap_ext;
        H_root[j] = (v < POA_NEG_INF) ? POA_NEG_INF : (int16_t)v;
    }

    // 2. Compute per-node topological column estimate for adaptive banding
    int32_t max_col_pos = 1;
    for (int32_t r = 0; r < n_nodes; r++) {
        uint32_t u = graph.rank_to_node[r];
        const PoaNode &nd = graph.nodes[u];
        int32_t col = 0;
        for (int32_t i = 0; i < nd.n_in; i++) {
            int32_t pr = graph.nodes[graph.edges[nd.in_edges[i]].src].rank;
            if (node_col_pos[pr] + 1 > col) col = node_col_pos[pr] + 1;
        }
        node_col_pos[r] = col;
        if (col + 1 > max_col_pos) max_col_pos = col + 1;
    }

    // SIMD128 constants for affine gap recurrence and 3-step parallel prefix scan
    const v128_t v_neg_inf = wasm_i16x8_splat(POA_NEG_INF);
    const v128_t v_g  = wasm_i16x8_splat(params.gap_open);
    const v128_t v_e1 = wasm_i16x8_splat(params.gap_ext);
    const v128_t v_e2 = wasm_i16x8_splat((int16_t)(params.gap_ext * 2));
    const v128_t v_e4 = wasm_i16x8_splat((int16_t)(params.gap_ext * 4));
    const int32_t band_chunks = (params.band_half + 7) >> 3;

    // 3. Forward topological SIMD128 banded DP pass
    for (int32_t r = 0; r < n_nodes; r++) {
        uint32_t u = graph.rank_to_node[r];
        const PoaNode &nd = graph.nodes[u];
        int16_t *Hr = H_slab + (size_t)r * row_stride + 8;
        int16_t *Er = E_slab + (size_t)r * row_stride + 8;
        int16_t *Fr = F_slab + (size_t)r * row_stride + 8;

        // Initialize entire row to POA_NEG_INF using SIMD128 stores
        for (int32_t k = -8; k < padded_len; k += 8) {
            wasm_v128_store(Hr + k, v_neg_inf);
            wasm_v128_store(Er + k, v_neg_inf);
            wasm_v128_store(Fr + k, v_neg_inf);
        }

        // Compute column -1 (0 query bases consumed: vertical deletion from predecessors)
        if (nd.n_in == 0) {
            Fr[-1] = params.gap_open;
            Hr[-1] = params.gap_open;
        } else {
            int16_t f0 = POA_NEG_INF;
            for (int32_t i = 0; i < nd.n_in; i++) {
                int32_t pr = graph.nodes[graph.edges[nd.in_edges[i]].src].rank;
                const int16_t *Hp = H_slab + (size_t)pr * row_stride + 8;
                const int16_t *Fp = F_slab + (size_t)pr * row_stride + 8;
                int16_t c1 = sat_add16(Hp[-1], params.gap_open);
                int16_t c2 = sat_add16(Fp[-1], params.gap_ext);
                int16_t cm = c1 > c2 ? c1 : c2;
                if (cm > f0) f0 = cm;
            }
            Fr[-1] = f0;
            Hr[-1] = f0;
        }

        // Compute adaptive chunk band [beg_c, end_c] for this DAG column
        int32_t center_j = (node_col_pos[r] * seq_len) / max_col_pos;
        int32_t center_c = center_j >> 3;
        int32_t beg_c = i32_clamp(center_c - band_chunks, 0, num_chunks - 1);
        int32_t end_c = i32_clamp(center_c + band_chunks, 0, num_chunks - 1);
        if (nd.n_in == 0) beg_c = 0;
        if (nd.n_out == 0) end_c = num_chunks - 1;

        const int16_t *prof_b = profile + (size_t)nd.base * (size_t)padded_len;
        int16_t h_prev_lane7 = (beg_c == 0) ? Hr[-1] : POA_NEG_INF;
        int16_t e_prev_lane7 = POA_NEG_INF;

        for (int32_t c = beg_c; c <= end_c; c++) {
            int32_t j0 = c << 3;
            v128_t v_m = v_neg_inf;
            v128_t v_f = v_neg_inf;

            if (nd.n_in == 0) {
                v128_t v_hp_prev = wasm_v128_load(H_root + j0 - 1);
                v128_t v_hp      = wasm_v128_load(H_root + j0);
                v_m = v_hp_prev;
                v_f = wasm_i16x8_add_sat(v_hp, v_g);
            } else {
                for (int32_t i = 0; i < nd.n_in; i++) {
                    int32_t pr = graph.nodes[graph.edges[nd.in_edges[i]].src].rank;
                    const int16_t *Hp = H_slab + (size_t)pr * row_stride + 8;
                    const int16_t *Fp = F_slab + (size_t)pr * row_stride + 8;

                    v128_t v_hp_prev = wasm_v128_load(Hp + j0 - 1);
                    v128_t v_hp      = wasm_v128_load(Hp + j0);
                    v128_t v_fp      = wasm_v128_load(Fp + j0);

                    v_m = wasm_i16x8_max(v_m, v_hp_prev);
                    v128_t f_open = wasm_i16x8_add_sat(v_hp, v_g);
                    v128_t f_ext  = wasm_i16x8_add_sat(v_fp, v_e1);
                    v_f = wasm_i16x8_max(v_f, wasm_i16x8_max(f_open, f_ext));
                }
            }

            // Add sequence match/mismatch profile for node base
            v128_t v_sc = wasm_v128_load(prof_b + j0);
            v_m = wasm_i16x8_add_sat(v_m, v_sc);

            // H_no_E = max(M, F)
            v128_t v_h_no_e = wasm_i16x8_max(v_m, v_f);

            // 3-step SIMD128 parallel prefix-max for horizontal affine gap E
            v128_t v_h_shifted = wasm_i8x16_shuffle(
                v_neg_inf, v_h_no_e,
                0, 1, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29
            );
            v128_t vx = wasm_i16x8_add_sat(v_h_shifted, v_g);
            int16_t e0_open = sat_add16(h_prev_lane7, params.gap_open);
            int16_t e0_ext  = sat_add16(e_prev_lane7, params.gap_ext);
            int16_t e0 = e0_open > e0_ext ? e0_open : e0_ext;
            vx = wasm_i16x8_replace_lane(vx, 0, e0);

            v128_t s1 = wasm_i8x16_shuffle(
                v_neg_inf, vx,
                0, 1, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29
            );
            vx = wasm_i16x8_max(vx, wasm_i16x8_add_sat(s1, v_e1));

            v128_t s2 = wasm_i8x16_shuffle(
                v_neg_inf, vx,
                0, 1, 2, 3, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27
            );
            vx = wasm_i16x8_max(vx, wasm_i16x8_add_sat(s2, v_e2));

            v128_t s4 = wasm_i8x16_shuffle(
                v_neg_inf, vx,
                0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23
            );
            vx = wasm_i16x8_max(vx, wasm_i16x8_add_sat(s4, v_e4));

            v128_t v_h = wasm_i16x8_max(v_h_no_e, vx);

            wasm_v128_store(Fr + j0, v_f);
            wasm_v128_store(Er + j0, vx);
            wasm_v128_store(Hr + j0, v_h);

            h_prev_lane7 = wasm_i16x8_extract_lane(v_h, 7);
            e_prev_lane7 = wasm_i16x8_extract_lane(vx, 7);
        }
    }

    // 4. Select best sink node at final query position (seq_len - 1)
    int32_t best_r = -1;
    int16_t best_score = POA_NEG_INF;
    for (int32_t r = 0; r < n_nodes; r++) {
        uint32_t u = graph.rank_to_node[r];
        if (graph.nodes[u].n_out == 0) {
            int16_t s = H_slab[(size_t)r * row_stride + 8 + (seq_len - 1)];
            if (s > best_score || best_r < 0) {
                best_score = s;
                best_r = r;
            }
        }
    }
    res.score = (int32_t)best_score;

    // 5. Exact multi-state traceback through the POA DAG (strictly decreasing rank or j)
    int32_t r = best_r;
    int32_t j = seq_len - 1;
    int32_t state = 0; // 0=H, 1=E(ins), 2=F(del)

    while (r >= 0 && j >= 0) {
        uint32_t u = graph.rank_to_node[r];
        const PoaNode &nd = graph.nodes[u];
        const int16_t *Hr = H_slab + (size_t)r * row_stride + 8;
        const int16_t *Er = E_slab + (size_t)r * row_stride + 8;
        const int16_t *Fr = F_slab + (size_t)r * row_stride + 8;

        if (state == 0) {
            int16_t hval = Hr[j];
            int16_t sc = (seq[j] == nd.base) ? params.match : params.mismatch;

            bool matched = false;
            if (nd.n_in == 0) {
                if (sat_add16(H_root[j - 1], sc) == hval) {
                    out_alignment[j] = (int32_t)u;
                    res.aligned_bases++;
                    r = -1;
                    j--;
                    matched = true;
                }
            } else {
                for (int32_t i = 0; i < nd.n_in; i++) {
                    int32_t pr = graph.nodes[graph.edges[nd.in_edges[i]].src].rank;
                    const int16_t *Hp = H_slab + (size_t)pr * row_stride + 8;
                    if (sat_add16(Hp[j - 1], sc) == hval) {
                        out_alignment[j] = (int32_t)u;
                        res.aligned_bases++;
                        r = pr;
                        j--;
                        matched = true;
                        break;
                    }
                }
            }
            if (matched) continue;

            if (hval == Fr[j]) {
                state = 2;
            } else {
                state = 1;
            }
        } else if (state == 1) {
            out_alignment[j] = -1;
            res.insertions++;
            int16_t eval = Er[j];
            if (j > 0 && sat_add16(Er[j - 1], params.gap_ext) == eval) {
                state = 1;
            } else {
                state = 0;
            }
            j--;
        } else {
            res.deletions++;
            int16_t fval = Fr[j];
            if (nd.n_in == 0) {
                r = -1;
                state = 0;
            } else {
                int32_t next_r = -1;
                int32_t next_state = 0;
                for (int32_t i = 0; i < nd.n_in; i++) {
                    int32_t pr = graph.nodes[graph.edges[nd.in_edges[i]].src].rank;
                    const int16_t *Hp = H_slab + (size_t)pr * row_stride + 8;
                    const int16_t *Fp = F_slab + (size_t)pr * row_stride + 8;
                    if (sat_add16(Fp[j], params.gap_ext) == fval) {
                        next_r = pr;
                        next_state = 2;
                        break;
                    }
                    if (sat_add16(Hp[j], params.gap_open) == fval) {
                        next_r = pr;
                        next_state = 0;
                        break;
                    }
                }
                if (next_r < 0) {
                    next_r = graph.nodes[graph.edges[nd.in_edges[0]].src].rank;
                    next_state = 0;
                }
                r = next_r;
                state = next_state;
            }
        }
    }

    while (j >= 0) {
        out_alignment[j] = -1;
        res.insertions++;
        j--;
    }

    return res;
}
