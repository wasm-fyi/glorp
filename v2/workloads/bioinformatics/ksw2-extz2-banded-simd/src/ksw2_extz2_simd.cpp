#include "ksw2_types.hpp"
#include "glorp_shim.h"
#include <string.h>
#include <wasm_simd128.h>

static inline int32_t i32_min(int32_t a, int32_t b) { return a < b ? a : b; }
static inline int32_t i32_max(int32_t a, int32_t b) { return a > b ? a : b; }
static inline int32_t i32_abs(int32_t a) { return a < 0 ? -a : a; }

static inline int32_t gap_penalty_dual(int32_t len, const Ksw2Params &p) {
    if (len <= 0) return 0;
    int32_t g1 = (int32_t)p.q + len * (int32_t)p.e;
    int32_t g2 = (int32_t)p.q2 + len * (int32_t)p.e2;
    return g1 < g2 ? g1 : g2;
}

void ksw2_build_dna_matrix(Ksw2Params &p) {
    for (int i = 0; i < 5; i++) {
        for (int j = 0; j < 5; j++) {
            if (i == 4 || j == 4) {
                p.mat[i * 5 + j] = p.ambig;
            } else {
                p.mat[i * 5 + j] = (i == j) ? p.match : p.mismatch;
            }
        }
    }
}

static inline void push_cigar(KswExtzResult *ez, uint32_t op, uint32_t len) {
    if (len == 0) return;
    if (ez->n_cigar > 0 && (ez->cigar[ez->n_cigar - 1] & 0xFu) == op) {
        ez->cigar[ez->n_cigar - 1] += (len << 4);
        return;
    }
    if (ez->n_cigar >= ez->m_cigar) {
        int32_t new_m = ez->m_cigar ? ez->m_cigar * 2 : 64;
        uint32_t *nc = (uint32_t *)glorp_realloc(ez->cigar, (size_t)new_m * sizeof(uint32_t));
        ez->cigar = nc;
        ez->m_cigar = new_m;
    }
    ez->cigar[ez->n_cigar++] = (len << 4) | (op & 0xFu);
}

static void ksw2_backtrack(
    KswExtzResult *ez,
    const uint8_t *p_buf,
    const int32_t *st_arr,
    const int32_t *en_arr,
    const int32_t *off_arr,
    int32_t i0,
    int32_t j0
) {
    ez->n_cigar = 0;
    int32_t i = i0;
    int32_t j = j0;
    int32_t state = 0; // 0=H/M, 1=E(del), 2=F(ins), 3=E2(long del), 4=F2(long ins)

    while (i >= 0 && j >= 0) {
        int32_t r = i + j;
        int32_t st = st_arr[r];
        int32_t en = en_arr[r];
        uint8_t d = 0;
        if (j >= st && j <= en) {
            d = p_buf[off_arr[r] + (j - st)];
        }
        if (state == 0) {
            uint8_t src = d & 0x07u;
            if (src == 0) {
                push_cigar(ez, KSW_CIGAR_M, 1);
                i--;
                j--;
            } else {
                state = (int32_t)src;
            }
        } else if (state == 1) {
            // E: deletion from reference (consumes target j)
            push_cigar(ez, KSW_CIGAR_D, 1);
            j--;
            if (j >= 0) {
                int32_t r2 = i + j;
                uint8_t d2 = (j >= st_arr[r2] && j <= en_arr[r2])
                                 ? p_buf[off_arr[r2] + (j - st_arr[r2])]
                                 : 0;
                state = (d2 & 0x08u) ? 1 : 0;
            } else {
                state = 0;
            }
        } else if (state == 2) {
            // F: insertion to reference (consumes query i)
            push_cigar(ez, KSW_CIGAR_I, 1);
            i--;
            if (i >= 0) {
                int32_t r2 = i + j;
                uint8_t d2 = (j >= st_arr[r2] && j <= en_arr[r2])
                                 ? p_buf[off_arr[r2] + (j - st_arr[r2])]
                                 : 0;
                state = (d2 & 0x10u) ? 2 : 0;
            } else {
                state = 0;
            }
        } else if (state == 3) {
            // E2: long deletion (consumes target j)
            push_cigar(ez, KSW_CIGAR_D, 1);
            j--;
            if (j >= 0) {
                int32_t r2 = i + j;
                uint8_t d2 = (j >= st_arr[r2] && j <= en_arr[r2])
                                 ? p_buf[off_arr[r2] + (j - st_arr[r2])]
                                 : 0;
                state = (d2 & 0x20u) ? 3 : 0;
            } else {
                state = 0;
            }
        } else {
            // F2: long insertion (consumes query i)
            push_cigar(ez, KSW_CIGAR_I, 1);
            i--;
            if (i >= 0) {
                int32_t r2 = i + j;
                uint8_t d2 = (j >= st_arr[r2] && j <= en_arr[r2])
                                 ? p_buf[off_arr[r2] + (j - st_arr[r2])]
                                 : 0;
                state = (d2 & 0x40u) ? 4 : 0;
            } else {
                state = 0;
            }
        }
    }

    if (i >= 0) push_cigar(ez, KSW_CIGAR_I, (uint32_t)(i + 1));
    if (j >= 0) push_cigar(ez, KSW_CIGAR_D, (uint32_t)(j + 1));

    // Reverse CIGAR operations into forward alignment order
    for (int32_t a = 0, b = ez->n_cigar - 1; a < b; a++, b--) {
        uint32_t tmp = ez->cigar[a];
        ez->cigar[a] = ez->cigar[b];
        ez->cigar[b] = tmp;
    }
}

void ksw2_extz2_simd128(
    int32_t qlen, const uint8_t *query,
    int32_t tlen, const uint8_t *target,
    const Ksw2Params &p,
    KswExtzResult *ez
) {
    ez->max = 0;
    ez->max_q = -1;
    ez->max_t = -1;
    ez->mqe = KSW_NEG_INF;
    ez->mqe_t = -1;
    ez->mte = KSW_NEG_INF;
    ez->mte_q = -1;
    ez->score = KSW_NEG_INF;
    ez->zdropped = 0;
    ez->reach_end = 0;
    ez->n_cigar = 0;

    if (qlen <= 0 || tlen <= 0) return;

    const int8_t q = p.q;
    const int8_t e = p.e;
    const int8_t q2 = p.q2;
    const int8_t e2 = p.e2;
    const int8_t qe = (int8_t)(q + e);
    const int8_t qe2 = (int8_t)(q2 + e2);
    const int32_t w = p.w > 0 ? p.w : i32_max(qlen, tlen);
    const int32_t n_diag = qlen + tlen - 1;
    const int32_t with_cigar = !(p.flag & KSW_EZ_SCORE_ONLY);

    // Padded query-reversed and target buffers for safe 16-byte SIMD loads
    const int32_t t_pad = tlen + 64;
    const int32_t q_pad = qlen + 64;
    uint8_t *t_buf = (uint8_t *)glorp_calloc((size_t)t_pad, 1);
    uint8_t *qr_buf = (uint8_t *)glorp_calloc((size_t)q_pad, 1);
    memcpy(t_buf + 16, target, (size_t)tlen);
    for (int32_t i = 0; i < qlen; i++) {
        qr_buf[16 + i] = query[qlen - 1 - i];
    }
    const uint8_t *t_ptr = t_buf + 16;
    const uint8_t *qr_ptr = qr_buf + 16;

    // Anti-diagonal difference buffers (ping-pong, offset +16 for safe index -1 access)
    const size_t vec_bytes = (size_t)(tlen + 64);
    int8_t *u_a = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *u_b = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *v_a = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *v_b = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *x_a = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *x_b = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *y_a = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *y_b = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *x2_a = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *x2_b = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *y2_a = (int8_t *)glorp_malloc(vec_bytes);
    int8_t *y2_b = (int8_t *)glorp_malloc(vec_bytes);

    int8_t *u_prev = u_a + 16, *u_cur = u_b + 16;
    int8_t *v_prev = v_a + 16, *v_cur = v_b + 16;
    int8_t *x_prev = x_a + 16, *x_cur = x_b + 16;
    int8_t *y_prev = y_a + 16, *y_cur = y_b + 16;
    int8_t *x2_prev = x2_a + 16, *x2_cur = x2_b + 16;
    int8_t *y2_prev = y2_a + 16, *y2_cur = y2_b + 16;

    // Exact 32-bit H scores along current anti-diagonal
    int32_t *H = (int32_t *)glorp_malloc((size_t)(tlen + 16) * sizeof(int32_t));
    for (int32_t j = 0; j < tlen; j++) {
        // Initialized to top-row border score H(0, j+1) for when diagonal r == j first hits column j
        H[j] = -gap_penalty_dual(j + 1, p);
    }

    // Backtracking table (packed per diagonal with 16-byte SIMD alignment per row)
    int32_t *st_arr = nullptr;
    int32_t *en_arr = nullptr;
    int32_t *off_arr = nullptr;
    uint8_t *p_buf = nullptr;
    if (with_cigar) {
        st_arr = (int32_t *)glorp_malloc((size_t)n_diag * sizeof(int32_t));
        en_arr = (int32_t *)glorp_malloc((size_t)n_diag * sizeof(int32_t));
        off_arr = (int32_t *)glorp_malloc((size_t)n_diag * sizeof(int32_t));
        int32_t total_p = 0;
        for (int32_t r = 0; r < n_diag; r++) {
            int32_t st = i32_max(0, r - qlen + 1);
            int32_t bw_st = (r - w + 1) >> 1;
            if (bw_st > st) st = bw_st;
            int32_t en = i32_min(tlen - 1, r);
            int32_t bw_en = (r + w) >> 1;
            if (bw_en < en) en = bw_en;
            st_arr[r] = st;
            en_arr[r] = en;
            off_arr[r] = total_p;
            if (st <= en) {
                int32_t span = ((en - st + 1) + 15) & ~15;
                total_p += span;
            }
        }
        p_buf = (uint8_t *)glorp_calloc((size_t)(total_p + 32), 1);
    }

    // SIMD128 constant vectors
    const v128_t v_mch = wasm_i8x16_splat(p.match);
    const v128_t v_mis = wasm_i8x16_splat(p.mismatch);
    const v128_t v_amb = wasm_i8x16_splat(p.ambig);
    const v128_t v_n4  = wasm_i8x16_splat(4);
    const v128_t v_neg_qe  = wasm_i8x16_splat((int8_t)(-qe));
    const v128_t v_neg_qe2 = wasm_i8x16_splat((int8_t)(-qe2));
    const v128_t v_e  = wasm_i8x16_splat(e);
    const v128_t v_e2 = wasm_i8x16_splat(e2);
    const v128_t v_zero = wasm_i8x16_splat(0);
    const v128_t v_d1 = wasm_i8x16_splat(1);
    const v128_t v_d2 = wasm_i8x16_splat(2);
    const v128_t v_d3 = wasm_i8x16_splat(3);
    const v128_t v_d4 = wasm_i8x16_splat(4);
    const v128_t v_b3 = wasm_i8x16_splat(0x08);
    const v128_t v_b4 = wasm_i8x16_splat(0x10);
    const v128_t v_b5 = wasm_i8x16_splat(0x20);
    const v128_t v_b6 = wasm_i8x16_splat(0x40);

    static constexpr int8_t SENTINEL = -60;
    int32_t st0 = 0, en0 = -1;
    int32_t last_r = -1;

    for (int32_t r = 0; r < n_diag; r++) {
        int32_t st = i32_max(0, r - qlen + 1);
        int32_t bw_st = (r - w + 1) >> 1;
        if (bw_st > st) st = bw_st;
        int32_t en = i32_min(tlen - 1, r);
        int32_t bw_en = (r + w) >> 1;
        if (bw_en < en) en = bw_en;

        if (st > en) break;
        last_r = r;

        // 1. Set top-row / right-band boundary values for u_prev, y_prev, y2_prev
        if (en == r) {
            // Cell (r, r) is on top row i == 0: up neighbor is (0, r+1)
            int32_t h_curr = -gap_penalty_dual(r + 1, p);
            int32_t h_prev = -gap_penalty_dual(r, p);
            u_prev[r] = (int8_t)(h_curr - h_prev);
            y_prev[r] = (int8_t)(-qe);
            y2_prev[r] = (int8_t)(-qe2);
        } else if (en > en0) {
            // Right band expansion: (r-1, en) was outside the previous band
            for (int32_t k = i32_max(st, en0 + 1); k <= en; k++) {
                u_prev[k] = SENTINEL;
                y_prev[k] = SENTINEL;
                y2_prev[k] = SENTINEL;
            }
        }

        // 2. Set left-column / left-band boundary values for v_prev, x_prev, x2_prev
        if (st == 0) {
            // Cell (r, 0) is on left column j == 0: left neighbor is (r+1, 0)
            int32_t h_curr = -gap_penalty_dual(r + 1, p);
            int32_t h_prev = -gap_penalty_dual(r, p);
            v_prev[-1] = (int8_t)(h_curr - h_prev);
            x_prev[-1] = (int8_t)(-qe);
            x2_prev[-1] = (int8_t)(-qe2);
        } else if (st - 1 < st0) {
            // Left band boundary: (r-1, st-1) was outside the previous band
            v_prev[st - 1] = SENTINEL;
            x_prev[st - 1] = SENTINEL;
            x2_prev[st - 1] = SENTINEL;
        }

        // 3. Vectorized SIMD128 Suzuki-Kasahara dual-piecewise affine DP kernel (16 cells/iter)
        uint8_t *p_row = with_cigar ? (p_buf + off_arr[r]) : nullptr;
        const uint8_t *qr_base = qr_ptr + (qlen - 1 - r);

        for (int32_t t = st; t <= en; t += 16) {
            // Load 16 target & query bases and compute 5x5 DNA match/mismatch/ambig scores
            v128_t vt = wasm_v128_load(t_ptr + t);
            v128_t vq = wasm_v128_load(qr_base + t);
            v128_t eq_mask = wasm_i8x16_eq(vt, vq);
            v128_t amb_mask = wasm_v128_or(wasm_i8x16_eq(vt, v_n4), wasm_i8x16_eq(vq, v_n4));
            v128_t sc = wasm_v128_bitselect(v_mch, v_mis, eq_mask);
            sc = wasm_v128_bitselect(v_amb, sc, amb_mask);

            // Load previous anti-diagonal difference vectors
            v128_t vu = wasm_v128_load(u_prev + t);
            v128_t vv = wasm_v128_load(v_prev + t - 1);
            v128_t vx = wasm_v128_load(x_prev + t - 1);
            v128_t vy = wasm_v128_load(y_prev + t);
            v128_t vx2 = wasm_v128_load(x2_prev + t - 1);
            v128_t vy2 = wasm_v128_load(y2_prev + t);

            // Candidate gap transitions relative to H(i-1, j-1)
            v128_t a  = wasm_i8x16_add_sat(vx, vv);
            v128_t b  = wasm_i8x16_add_sat(vy, vu);
            v128_t a2 = wasm_i8x16_add_sat(vx2, vv);
            v128_t b2 = wasm_i8x16_add_sat(vy2, vu);

            // z = max(sc, a, b, a2, b2) while tracking winning state (0..4) in d
            v128_t z = sc;
            v128_t d = v_zero;

            v128_t gt = wasm_i8x16_gt(a, z);
            z = wasm_v128_bitselect(a, z, gt);
            d = wasm_v128_bitselect(v_d1, d, gt);

            gt = wasm_i8x16_gt(b, z);
            z = wasm_v128_bitselect(b, z, gt);
            d = wasm_v128_bitselect(v_d2, d, gt);

            gt = wasm_i8x16_gt(a2, z);
            z = wasm_v128_bitselect(a2, z, gt);
            d = wasm_v128_bitselect(v_d3, d, gt);

            gt = wasm_i8x16_gt(b2, z);
            z = wasm_v128_bitselect(b2, z, gt);
            d = wasm_v128_bitselect(v_d4, d, gt);

            // New horizontal/vertical H differences:
            // u_cur[t] = z - v_prev[t-1] = H(i, j) - H(i, j-1)
            // v_cur[t] = z - u_prev[t]   = H(i, j) - H(i-1, j)
            v128_t nu = wasm_i8x16_sub_sat(z, vv);
            v128_t nv = wasm_i8x16_sub_sat(z, vu);
            wasm_v128_store(u_cur + t, nu);
            wasm_v128_store(v_cur + t, nv);

            // Update short & long affine gap differences relative to H(i, j):
            // x_cur = max(-qe, a - z - e), setting bit 3 if extending E
            v128_t ax_ext = wasm_i8x16_sub_sat(wasm_i8x16_sub_sat(a, z), v_e);
            v128_t e_ext_m = wasm_i8x16_gt(ax_ext, v_neg_qe);
            v128_t nx = wasm_v128_bitselect(ax_ext, v_neg_qe, e_ext_m);
            d = wasm_v128_or(d, wasm_v128_and(e_ext_m, v_b3));
            wasm_v128_store(x_cur + t, nx);

            // y_cur = max(-qe, b - z - e), setting bit 4 if extending F
            v128_t by_ext = wasm_i8x16_sub_sat(wasm_i8x16_sub_sat(b, z), v_e);
            v128_t f_ext_m = wasm_i8x16_gt(by_ext, v_neg_qe);
            v128_t ny = wasm_v128_bitselect(by_ext, v_neg_qe, f_ext_m);
            d = wasm_v128_or(d, wasm_v128_and(f_ext_m, v_b4));
            wasm_v128_store(y_cur + t, ny);

            // x2_cur = max(-qe2, a2 - z - e2), setting bit 5 if extending E2
            v128_t ax2_ext = wasm_i8x16_sub_sat(wasm_i8x16_sub_sat(a2, z), v_e2);
            v128_t e2_ext_m = wasm_i8x16_gt(ax2_ext, v_neg_qe2);
            v128_t nx2 = wasm_v128_bitselect(ax2_ext, v_neg_qe2, e2_ext_m);
            d = wasm_v128_or(d, wasm_v128_and(e2_ext_m, v_b5));
            wasm_v128_store(x2_cur + t, nx2);

            // y2_cur = max(-qe2, b2 - z - e2), setting bit 6 if extending F2
            v128_t by2_ext = wasm_i8x16_sub_sat(wasm_i8x16_sub_sat(b2, z), v_e2);
            v128_t f2_ext_m = wasm_i8x16_gt(by2_ext, v_neg_qe2);
            v128_t ny2 = wasm_v128_bitselect(by2_ext, v_neg_qe2, f2_ext_m);
            d = wasm_v128_or(d, wasm_v128_and(f2_ext_m, v_b6));
            wasm_v128_store(y2_cur + t, ny2);

            if (p_row) {
                wasm_v128_store(p_row + (t - st), d);
            }
        }

        // 4. Reconstruct exact 32-bit H[t] along [st, en] & track max / mqe / mte / Z-drop
        int32_t max_h = KSW_NEG_INF;
        int32_t max_t = -1;

        // Handle right-expanded cell first (needs previous H[en-1] before H[en-1] is updated!)
        int32_t t_end_v = en;
        if (en > en0 && en < r) {
            H[en] = H[en - 1] + (int32_t)u_cur[en];
            if (H[en] > max_h) {
                max_h = H[en];
                max_t = en;
            }
            t_end_v = en - 1;
        }
        for (int32_t t = t_end_v; t >= st; t--) {
            int32_t hv = H[t] + (int32_t)v_cur[t];
            H[t] = hv;
            if (hv > max_h) {
                max_h = hv;
                max_t = t;
            }
        }

        // Update end-of-query (i == qlen - 1 => t == r - qlen + 1) and end-of-target (t == tlen - 1)
        int32_t q_end_t = r - (qlen - 1);
        if (q_end_t >= st && q_end_t <= en) {
            int32_t hq = H[q_end_t];
            if (hq > ez->mqe) {
                ez->mqe = hq;
                ez->mqe_t = q_end_t;
            }
        }
        if (tlen - 1 >= st && tlen - 1 <= en) {
            int32_t ht = H[tlen - 1];
            int32_t q_pos = r - (tlen - 1);
            if (ht > ez->mte) {
                ez->mte = ht;
                ez->mte_q = q_pos;
            }
        }

        // Update global extension maximum & apply minimap2 Z-drop termination test
        if (max_t >= 0) {
            int32_t max_q = r - max_t;
            if (max_h > ez->max) {
                ez->max = max_h;
                ez->max_t = max_t;
                ez->max_q = max_q;
            } else if (p.zdrop >= 0 && ez->max_t >= 0) {
                int32_t dt = max_t - ez->max_t;
                int32_t dq = max_q - ez->max_q;
                if (dt >= 0 && dq >= 0) {
                    int32_t diff = i32_abs(dt - dq);
                    if (ez->max - max_h > p.zdrop + (int32_t)e2 * diff) {
                        ez->zdropped = 1;
                        break;
                    }
                }
            }
        }

        // Swap ping-pong buffers
        int8_t *tmp;
        tmp = u_prev; u_prev = u_cur; u_cur = tmp;
        tmp = v_prev; v_prev = v_cur; v_cur = tmp;
        tmp = x_prev; x_prev = x_cur; x_cur = tmp;
        tmp = y_prev; y_prev = y_cur; y_cur = tmp;
        tmp = x2_prev; x2_prev = x2_cur; x2_cur = tmp;
        tmp = y2_prev; y2_prev = y2_cur; y2_cur = tmp;
        st0 = st;
        en0 = en;
    }

    // 5. Determine final endpoint & run multi-state CIGAR traceback
    if (!ez->zdropped && last_r == n_diag - 1 && (tlen - 1) >= st0 && (tlen - 1) <= en0) {
        ez->score = H[tlen - 1];
        ez->reach_end = 1;
    }

    if (with_cigar) {
        int32_t end_q = -1, end_t = -1;
        if (ez->zdropped || (p.flag & KSW_EZ_EXTZ_ONLY)) {
            // Extension mode: prefer reaching end with end_bonus if competitive, else max
            int32_t best = ez->max;
            int32_t sel_score = ez->max;
            end_q = ez->max_q;
            end_t = ez->max_t;
            if (!ez->zdropped && ez->mqe != KSW_NEG_INF && ez->mqe + p.end_bonus >= best) {
                best = ez->mqe + p.end_bonus;
                sel_score = ez->mqe;
                end_q = qlen - 1;
                end_t = ez->mqe_t;
            }
            if (!ez->zdropped && ez->mte != KSW_NEG_INF && ez->mte + p.end_bonus > best) {
                sel_score = ez->mte;
                end_q = ez->mte_q;
                end_t = tlen - 1;
            }
            ez->score = sel_score;
        } else if (ez->reach_end) {
            end_q = qlen - 1;
            end_t = tlen - 1;
        } else if (ez->max_q >= 0 && ez->max_t >= 0) {
            end_q = ez->max_q;
            end_t = ez->max_t;
            ez->score = ez->max;
        }

        if (end_q >= 0 && end_t >= 0) {
            ksw2_backtrack(ez, p_buf, st_arr, en_arr, off_arr, end_q, end_t);
        }
    }

    // Free temporary workspace
    glorp_free(t_buf);
    glorp_free(qr_buf);
    glorp_free(u_a); glorp_free(u_b);
    glorp_free(v_a); glorp_free(v_b);
    glorp_free(x_a); glorp_free(x_b);
    glorp_free(y_a); glorp_free(y_b);
    glorp_free(x2_a); glorp_free(x2_b);
    glorp_free(y2_a); glorp_free(y2_b);
    glorp_free(H);
    if (with_cigar) {
        glorp_free(st_arr);
        glorp_free(en_arr);
        glorp_free(off_arr);
        glorp_free(p_buf);
    }
}

int32_t ksw2_verify_cigar_score(
    int32_t qlen, const uint8_t *query,
    int32_t tlen, const uint8_t *target,
    const Ksw2Params &p,
    const uint32_t *cigar, int32_t n_cigar,
    int32_t *out_q_consumed, int32_t *out_t_consumed
) {
    int32_t qi = 0, ti = 0;
    int32_t total = 0;
    for (int32_t c = 0; c < n_cigar; c++) {
        uint32_t op = cigar[c] & 0xFu;
        int32_t len = (int32_t)(cigar[c] >> 4);
        if (op == KSW_CIGAR_M) {
            for (int32_t k = 0; k < len; k++) {
                if (qi < qlen && ti < tlen) {
                    total += (int32_t)p.mat[query[qi] * 5 + target[ti]];
                }
                qi++;
                ti++;
            }
        } else if (op == KSW_CIGAR_I) {
            total -= gap_penalty_dual(len, p);
            qi += len;
        } else if (op == KSW_CIGAR_D) {
            total -= gap_penalty_dual(len, p);
            ti += len;
        }
    }
    if (out_q_consumed) *out_q_consumed = qi;
    if (out_t_consumed) *out_t_consumed = ti;
    return total;
}
