#include "phaser.hpp"
#include <string.h>

namespace shapeit {

void allocate_pbwt(PbwtIndex *p) {
    size_t sz = static_cast<size_t>(NUM_SITES * NUM_TOTAL_HAPS) * sizeof(uint16_t);
    p->fwd_ppa = static_cast<uint16_t *>(glorp_malloc(sz));
    p->fwd_div = static_cast<uint16_t *>(glorp_malloc(sz));
    p->bwd_ppa = static_cast<uint16_t *>(glorp_malloc(sz));
    p->bwd_div = static_cast<uint16_t *>(glorp_malloc(sz));
    p->surrogates = static_cast<uint16_t *>(
        glorp_malloc(static_cast<size_t>(NUM_TARGETS * NUM_WINDOWS * K_STATES) * sizeof(uint16_t)));
}

// Durbin (2014) PBWT Algorithm 2: Build prefix permutation array (ppa) and
// divergence array (div) in O(H) per site, both forward and backward.
void build_bidirectional_pbwt(const CohortData *c, PbwtIndex *p, int active_haps) {
    uint16_t a0[NUM_TOTAL_HAPS], a1[NUM_TOTAL_HAPS];
    uint16_t d0[NUM_TOTAL_HAPS], d1[NUM_TOTAL_HAPS];

    // --- Forward PBWT sweep (site 0 -> NUM_SITES-1) ---
    uint16_t *cur_ppa = p->fwd_ppa;
    uint16_t *cur_div = p->fwd_div;
    for (int i = 0; i < active_haps; i++) {
        cur_ppa[i] = static_cast<uint16_t>(i);
        cur_div[i] = 0;
    }

    for (int m = 0; m < NUM_SITES - 1; m++) {
        const uint16_t *ppa = p->fwd_ppa + m * active_haps;
        const uint16_t *div = p->fwd_div + m * active_haps;
        int u = 0, v = 0;
        uint16_t p_div = static_cast<uint16_t>(m + 1);
        uint16_t q_div = static_cast<uint16_t>(m + 1);

        for (int i = 0; i < active_haps; i++) {
            uint16_t d = div[i];
            if (d > p_div) p_div = d;
            if (d > q_div) q_div = d;

            uint16_t hap = ppa[i];
            uint8_t allele = c->pool_haps[static_cast<size_t>(hap) * NUM_SITES + m];
            if (allele == 0) {
                a0[u] = hap;
                d0[u] = p_div;
                u++;
                p_div = 0;
            } else {
                a1[v] = hap;
                d1[v] = q_div;
                v++;
                q_div = 0;
            }
        }

        uint16_t *nxt_ppa = p->fwd_ppa + (m + 1) * active_haps;
        uint16_t *nxt_div = p->fwd_div + (m + 1) * active_haps;
        if (u > 0) {
            memcpy(nxt_ppa, a0, static_cast<size_t>(u) * sizeof(uint16_t));
            memcpy(nxt_div, d0, static_cast<size_t>(u) * sizeof(uint16_t));
        }
        if (v > 0) {
            memcpy(nxt_ppa + u, a1, static_cast<size_t>(v) * sizeof(uint16_t));
            memcpy(nxt_div + u, d1, static_cast<size_t>(v) * sizeof(uint16_t));
        }
    }

    // --- Backward PBWT sweep (site NUM_SITES-1 -> 0) ---
    uint16_t *b_init_ppa = p->bwd_ppa + (NUM_SITES - 1) * active_haps;
    uint16_t *b_init_div = p->bwd_div + (NUM_SITES - 1) * active_haps;
    for (int i = 0; i < active_haps; i++) {
        b_init_ppa[i] = static_cast<uint16_t>(i);
        b_init_div[i] = 0;
    }

    for (int step = 0; step < NUM_SITES - 1; step++) {
        int m = NUM_SITES - 1 - step;
        const uint16_t *ppa = p->bwd_ppa + m * active_haps;
        const uint16_t *div = p->bwd_div + m * active_haps;
        int u = 0, v = 0;
        uint16_t p_div = static_cast<uint16_t>(step + 1);
        uint16_t q_div = static_cast<uint16_t>(step + 1);

        for (int i = 0; i < active_haps; i++) {
            uint16_t d = div[i];
            if (d > p_div) p_div = d;
            if (d > q_div) q_div = d;

            uint16_t hap = ppa[i];
            uint8_t allele = c->pool_haps[static_cast<size_t>(hap) * NUM_SITES + m];
            if (allele == 0) {
                a0[u] = hap;
                d0[u] = p_div;
                u++;
                p_div = 0;
            } else {
                a1[v] = hap;
                d1[v] = q_div;
                v++;
                q_div = 0;
            }
        }

        uint16_t *nxt_ppa = p->bwd_ppa + (m - 1) * active_haps;
        uint16_t *nxt_div = p->bwd_div + (m - 1) * active_haps;
        if (u > 0) {
            memcpy(nxt_ppa, a0, static_cast<size_t>(u) * sizeof(uint16_t));
            memcpy(nxt_div, d0, static_cast<size_t>(u) * sizeof(uint16_t));
        }
        if (v > 0) {
            memcpy(nxt_ppa + u, a1, static_cast<size_t>(v) * sizeof(uint16_t));
            memcpy(nxt_div + u, d1, static_cast<size_t>(v) * sizeof(uint16_t));
        }
    }
}

// Score local haplotype concordance over a 64-site window using Wasm 3.0 relaxed SIMD
// (i8x16.relaxed_laneselect + i32x4.relaxed_dot_i8x16_i7x16_add_s)
static int32_t score_surrogate_window_relaxed(
    const uint8_t *cand_hap,
    const uint8_t *target_gt,
    int win_start) {

    const v128_t v_hom0 = wasm_i8x16_splat(GT_HOM_REF);
    const v128_t v_hom2 = wasm_i8x16_splat(GT_HOM_ALT);
    const v128_t v_het  = wasm_i8x16_splat(GT_HET);
    const v128_t v_zero = wasm_i8x16_splat(0);
    const v128_t v_one  = wasm_i8x16_splat(1);
    const v128_t v_w3   = wasm_i8x16_splat(3); // i7 in [0..127] for exact relaxed dot
    const v128_t v_p2   = wasm_i8x16_splat(2);
    const v128_t v_m4   = wasm_i8x16_splat(-4);

    v128_t acc = wasm_i32x4_splat(0);

    for (int off = 0; off < WINDOW_SIZE; off += 16) {
        v128_t a = wasm_v128_load(cand_hap + win_start + off);
        v128_t g = wasm_v128_load(target_gt + win_start + off);

        // HomRef (g==0) matches a==0; HomAlt (g==2) matches a==1
        v128_t is_hom0 = wasm_i8x16_eq(g, v_hom0);
        v128_t is_hom2 = wasm_i8x16_eq(g, v_hom2);
        v128_t is_het  = wasm_i8x16_eq(g, v_het);

        v128_t match0 = wasm_v128_and(is_hom0, wasm_i8x16_eq(a, v_zero));
        v128_t match2 = wasm_v128_and(is_hom2, wasm_i8x16_eq(a, v_one));
        v128_t mis0   = wasm_v128_and(is_hom0, wasm_i8x16_eq(a, v_one));
        v128_t mis2   = wasm_v128_and(is_hom2, wasm_i8x16_eq(a, v_zero));

        v128_t match_hom = wasm_v128_or(match0, match2);
        v128_t mis_hom   = wasm_v128_or(mis0, mis2);

        // Wasm 3.0 relaxed_laneselect: +2 for homozygous match, -4 for homozygous mismatch, +1 for het
        v128_t score = wasm_i8x16_relaxed_laneselect(v_one, v_zero, is_het);
        score = wasm_i8x16_relaxed_laneselect(v_p2, score, match_hom);
        score = wasm_i8x16_relaxed_laneselect(v_m4, score, mis_hom);

        // Accumulate weighted score via Wasm 3.0 i32x4.relaxed_dot_i8x16_i7x16_add_s
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(score, v_w3, acc);
    }

    return wasm_i32x4_extract_lane(acc, 0) +
           wasm_i32x4_extract_lane(acc, 1) +
           wasm_i32x4_extract_lane(acc, 2) +
           wasm_i32x4_extract_lane(acc, 3);
}

// Select K_STATES conditioning surrogates per window using bidirectional PBWT neighbors
// ranked by PBWT prefix match depth + relaxed-SIMD genotype concordance.
void select_pbwt_surrogates(
    const CohortData *c,
    const PbwtIndex *p,
    int target_idx,
    int active_haps,
    uint16_t *out_surrogates) {

    const uint16_t self_h0 = static_cast<uint16_t>(NUM_REF_HAPS + 2 * target_idx);
    const uint16_t self_h1 = static_cast<uint16_t>(NUM_REF_HAPS + 2 * target_idx + 1);
    const uint8_t *gt = c->target_gt + target_idx * NUM_SITES;

    // Candidate vote scores accumulated from PBWT neighbors within each window
    int32_t cand_score[NUM_TOTAL_HAPS];
    uint8_t cand_seen[NUM_TOTAL_HAPS];

    for (int w = 0; w < NUM_WINDOWS; w++) {
        int win_start = w * WINDOW_SIZE;
        int win_end   = win_start + WINDOW_SIZE;
        memset(cand_score, 0, sizeof(cand_score));
        memset(cand_seen, 0, sizeof(cand_seen));

        // Sample 4 evenly spaced PBWT checkpoints inside the window (forward + backward)
        for (int cp = 0; cp < 4; cp++) {
            int site = win_start + 8 + cp * 16;
            if (site >= win_end) site = win_end - 1;

            const uint16_t *f_ppa = p->fwd_ppa + site * active_haps;
            const uint16_t *f_div = p->fwd_div + site * active_haps;
            const uint16_t *b_ppa = p->bwd_ppa + site * active_haps;
            const uint16_t *b_div = p->bwd_div + site * active_haps;

            // Locate target's two current haplotypes in forward & backward PBWT arrays
            int f_pos[2] = {-1, -1};
            int b_pos[2] = {-1, -1};
            for (int r = 0; r < active_haps; r++) {
                uint16_t fh = f_ppa[r];
                if (fh == self_h0) f_pos[0] = r;
                else if (fh == self_h1) f_pos[1] = r;
                uint16_t bh = b_ppa[r];
                if (bh == self_h0) b_pos[0] = r;
                else if (bh == self_h1) b_pos[1] = r;
            }

            // Collect 6 nearest PBWT neighbors above and below each haplotype
            for (int side = 0; side < 2; side++) {
                int fp = f_pos[side];
                if (fp >= 0) {
                    int max_div = 0;
                    for (int d = 1; d <= 6 && fp - d >= 0; d++) {
                        int div_val = f_div[fp - d + 1];
                        if (div_val > max_div) max_div = div_val;
                        uint16_t nb = f_ppa[fp - d];
                        if (nb != self_h0 && nb != self_h1) {
                            int match_len = site - max_div;
                            if (match_len < 1) match_len = 1;
                            cand_score[nb] += match_len * 4 + (8 - d) * 3;
                            cand_seen[nb] = 1;
                        }
                    }
                    max_div = 0;
                    for (int d = 1; d <= 6 && fp + d < active_haps; d++) {
                        int div_val = f_div[fp + d];
                        if (div_val > max_div) max_div = div_val;
                        uint16_t nb = f_ppa[fp + d];
                        if (nb != self_h0 && nb != self_h1) {
                            int match_len = site - max_div;
                            if (match_len < 1) match_len = 1;
                            cand_score[nb] += match_len * 4 + (8 - d) * 3;
                            cand_seen[nb] = 1;
                        }
                    }
                }

                int bp = b_pos[side];
                if (bp >= 0) {
                    int max_div = 0;
                    int rev_idx = (NUM_SITES - 1) - site;
                    for (int d = 1; d <= 6 && bp - d >= 0; d++) {
                        int div_val = b_div[bp - d + 1];
                        if (div_val > max_div) max_div = div_val;
                        uint16_t nb = b_ppa[bp - d];
                        if (nb != self_h0 && nb != self_h1) {
                            int match_len = rev_idx - max_div;
                            if (match_len < 1) match_len = 1;
                            cand_score[nb] += match_len * 4 + (8 - d) * 3;
                            cand_seen[nb] = 1;
                        }
                    }
                    max_div = 0;
                    for (int d = 1; d <= 6 && bp + d < active_haps; d++) {
                        int div_val = b_div[bp + d];
                        if (div_val > max_div) max_div = div_val;
                        uint16_t nb = b_ppa[bp + d];
                        if (nb != self_h0 && nb != self_h1) {
                            int match_len = rev_idx - max_div;
                            if (match_len < 1) match_len = 1;
                            cand_score[nb] += match_len * 4 + (8 - d) * 3;
                            cand_seen[nb] = 1;
                        }
                    }
                }
            }
        }

        // Refine PBWT candidate scores with relaxed-SIMD homozygous genotype concordance
        for (int h = 0; h < active_haps; h++) {
            if (cand_seen[h]) {
                int32_t g_score = score_surrogate_window_relaxed(
                    c->pool_haps + static_cast<size_t>(h) * NUM_SITES,
                    gt,
                    win_start);
                cand_score[h] += g_score;
            }
        }

        // Select top K_STATES distinct surrogates for this window
        uint16_t *win_out = out_surrogates + w * K_STATES;
        for (int k = 0; k < K_STATES; k++) {
            int best_h = -1;
            int32_t best_s = -2000000000;
            for (int h = 0; h < active_haps; h++) {
                if (h == self_h0 || h == self_h1) continue;
                if (cand_seen[h] && cand_score[h] > best_s) {
                    best_s = cand_score[h];
                    best_h = h;
                }
            }
            if (best_h < 0) {
                // Fallback deterministic fill from reference panel if < K candidates
                for (int h = 0; h < active_haps; h++) {
                    if (h != self_h0 && h != self_h1 && cand_seen[h] != 2) {
                        best_h = h;
                        break;
                    }
                }
            }
            win_out[k] = static_cast<uint16_t>(best_h);
            cand_seen[best_h] = 2; // Mark already selected
            cand_score[best_h] = -2000000000;
        }
    }
}

} // namespace shapeit
