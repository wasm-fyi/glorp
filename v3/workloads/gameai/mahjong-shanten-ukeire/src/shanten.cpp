#include "mahjong.hpp"
#include <wasm_simd128.h>

struct SearchCtx {
    uint8_t c[34];
    int melds;
    int taatsu;
    int pair;
    int best_shanten;
    int target_melds;
};

static inline int current_bound(const SearchCtx &ctx) {
    /* Standard Riichi shanten formula: 8 - 2*melds - taatsu - pair
     * with cap: melds + taatsu <= target_melds (4)
     */
    int t = ctx.taatsu;
    int max_t = ctx.target_melds - ctx.melds;
    if (t > max_t) t = max_t;
    return 8 - 2 * ctx.melds - t - ctx.pair;
}

static void dfs_standard(SearchCtx &ctx, int idx) {
    /* Advance past empty slots */
    while (idx < NUM_TILES && ctx.c[idx] == 0) {
        idx++;
    }
    if (idx >= NUM_TILES) {
        int s = current_bound(ctx);
        if (s < ctx.best_shanten) ctx.best_shanten = s;
        return;
    }

    /* Upper-bound optimistic pruning: even if all remaining tiles form melds */
    int rem_tiles = 0;
    for (int i = idx; i < NUM_TILES; i++) rem_tiles += ctx.c[i];
    int max_add_melds = rem_tiles / 3;
    int pot_m = ctx.melds + max_add_melds;
    if (pot_m > ctx.target_melds) pot_m = ctx.target_melds;
    int opt_s = 8 - 2 * pot_m - (ctx.target_melds - pot_m) - 1;
    if (opt_s >= ctx.best_shanten) return;

    const bool is_suit = (idx < 27);
    const int rank = is_suit ? (idx % 9) : 0;

    /* 1. Triplet (Koutsu) */
    if (ctx.c[idx] >= 3) {
        ctx.c[idx] -= 3;
        ctx.melds++;
        dfs_standard(ctx, idx);
        ctx.melds--;
        ctx.c[idx] += 3;
    }

    /* 2. Sequence (Shuntsu) */
    if (is_suit && rank <= 6 && ctx.c[idx + 1] > 0 && ctx.c[idx + 2] > 0) {
        ctx.c[idx]--;
        ctx.c[idx + 1]--;
        ctx.c[idx + 2]--;
        ctx.melds++;
        dfs_standard(ctx, idx);
        ctx.melds--;
        ctx.c[idx + 2]++;
        ctx.c[idx + 1]++;
        ctx.c[idx]++;
    }

    /* 3. Pair (Jantou or Taatsu) */
    if (ctx.c[idx] >= 2) {
        if (ctx.pair == 0) {
            ctx.c[idx] -= 2;
            ctx.pair = 1;
            dfs_standard(ctx, idx);
            ctx.pair = 0;
            ctx.c[idx] += 2;
        }
        if (ctx.melds + ctx.taatsu < ctx.target_melds) {
            ctx.c[idx] -= 2;
            ctx.taatsu++;
            dfs_standard(ctx, idx);
            ctx.taatsu--;
            ctx.c[idx] += 2;
        }
    }

    /* 4. Two-sided / edge proto-sequence (Ryanmen / Penchan) */
    if (is_suit && rank <= 7 && ctx.c[idx + 1] > 0 && ctx.melds + ctx.taatsu < ctx.target_melds) {
        ctx.c[idx]--;
        ctx.c[idx + 1]--;
        ctx.taatsu++;
        dfs_standard(ctx, idx);
        ctx.taatsu--;
        ctx.c[idx + 1]++;
        ctx.c[idx]++;
    }

    /* 5. Closed wait proto-sequence (Kanchan) */
    if (is_suit && rank <= 6 && ctx.c[idx + 2] > 0 && ctx.melds + ctx.taatsu < ctx.target_melds) {
        ctx.c[idx]--;
        ctx.c[idx + 2]--;
        ctx.taatsu++;
        dfs_standard(ctx, idx);
        ctx.taatsu--;
        ctx.c[idx + 2]++;
        ctx.c[idx]++;
    }

    /* 6. Skip isolated tile at idx */
    uint8_t saved = ctx.c[idx];
    ctx.c[idx] = 0;
    dfs_standard(ctx, idx + 1);
    ctx.c[idx] = saved;
}

int shanten_standard(const Hand34 &h, int num_melds_open) {
    SearchCtx ctx;
    for (int i = 0; i < NUM_TILES; i++) ctx.c[i] = h.counts[i];
    ctx.melds = num_melds_open;
    ctx.taatsu = 0;
    ctx.pair = 0;
    ctx.best_shanten = 8 - 2 * num_melds_open;
    ctx.target_melds = 4;

    /* Fast-extract isolated honors first (honors can only form triplets or pairs) */
    for (int i = 27; i < 34; i++) {
        if (ctx.c[i] == 1) {
            ctx.c[i] = 0;
        }
    }

    dfs_standard(ctx, 0);
    return ctx.best_shanten;
}

int shanten_chiitoitsu(const Hand34 &h) {
    /* Vectorized count of pairs (>=2) and unique tiles (>=1) across 34 tiles */
    const v128_t v_one = wasm_i8x16_splat(1);
    const v128_t v_two = wasm_i8x16_splat(2);
    const v128_t v_zero = wasm_i8x16_splat(0);

    v128_t b0 = wasm_v128_load(&h.counts[0]);
    v128_t b1 = wasm_v128_load(&h.counts[16]);

    v128_t uniq0 = wasm_i8x16_relaxed_laneselect(v_one, v_zero, wasm_i8x16_ge(b0, v_one));
    v128_t uniq1 = wasm_i8x16_relaxed_laneselect(v_one, v_zero, wasm_i8x16_ge(b1, v_one));
    v128_t pair0 = wasm_i8x16_relaxed_laneselect(v_one, v_zero, wasm_i8x16_ge(b0, v_two));
    v128_t pair1 = wasm_i8x16_relaxed_laneselect(v_one, v_zero, wasm_i8x16_ge(b1, v_two));

    /* Horizontal byte sum via relaxed i8x16 dot product with all-1s */
    v128_t sum_u = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(uniq0, v_one,
                   wasm_i32x4_relaxed_dot_i8x16_i7x16_add(uniq1, v_one, v_zero));
    v128_t sum_p = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(pair0, v_one,
                   wasm_i32x4_relaxed_dot_i8x16_i7x16_add(pair1, v_one, v_zero));

    int unique_kinds = wasm_i32x4_extract_lane(sum_u, 0) + wasm_i32x4_extract_lane(sum_u, 1) +
                       wasm_i32x4_extract_lane(sum_u, 2) + wasm_i32x4_extract_lane(sum_u, 3);
    int pairs = wasm_i32x4_extract_lane(sum_p, 0) + wasm_i32x4_extract_lane(sum_p, 1) +
                wasm_i32x4_extract_lane(sum_p, 2) + wasm_i32x4_extract_lane(sum_p, 3);

    for (int i = 32; i < 34; i++) {
        if (h.counts[i] >= 1) unique_kinds++;
        if (h.counts[i] >= 2) pairs++;
    }

    int s = 6 - pairs;
    if (unique_kinds < 7) s += (7 - unique_kinds);
    return s;
}

int shanten_kokushi(const Hand34 &h) {
    static constexpr int YAOCHU[13] = {0, 8, 9, 17, 18, 26, 27, 28, 29, 30, 31, 32, 33};
    int uniq = 0;
    int has_pair = 0;
    for (int i = 0; i < 13; i++) {
        uint8_t c = h.counts[YAOCHU[i]];
        if (c >= 1) uniq++;
        if (c >= 2) has_pair = 1;
    }
    return 13 - uniq - has_pair;
}

int shanten_overall(const Hand34 &h, int num_melds_open) {
    int s = shanten_standard(h, num_melds_open);
    if (num_melds_open == 0) {
        int sc = shanten_chiitoitsu(h);
        int sk = shanten_kokushi(h);
        if (sc < s) s = sc;
        if (sk < s) s = sk;
    }
    return s;
}

static void ukeire_step_tail(Hand34 &work, const Hand34 &visible, int base_shanten,
                             int t, int *tiles_sum, int *kinds_sum,
                             uint32_t *mask_lo, uint32_t *mask_hi) {
    if (t >= NUM_TILES) return;

    int used = visible.counts[t];
    if (used < 4) {
        work.counts[t]++;
        int s2 = shanten_overall(work, 0);
        work.counts[t]--;
        if (s2 < base_shanten) {
            *tiles_sum += (4 - used);
            *kinds_sum += 1;
            if (t < 32) {
                *mask_lo |= (1u << t);
            } else {
                *mask_hi |= (1u << (t - 32));
            }
        }
    }

    [[clang::musttail]]
    return ukeire_step_tail(work, visible, base_shanten, t + 1,
                            tiles_sum, kinds_sum, mask_lo, mask_hi);
}

void analyze_hand13(const Hand34 &h, const Hand34 &visible_pool, HandAnalysis *out) {
    out->shanten_std = shanten_standard(h, 0);
    out->shanten_chiitoi = shanten_chiitoitsu(h);
    out->shanten_kokushi = shanten_kokushi(h);
    int best = out->shanten_std;
    if (out->shanten_chiitoi < best) best = out->shanten_chiitoi;
    if (out->shanten_kokushi < best) best = out->shanten_kokushi;
    out->shanten_best = best;

    Hand34 work = h;
    int tiles_sum = 0, kinds_sum = 0;
    uint32_t mlo = 0, mhi = 0;
    ukeire_step_tail(work, visible_pool, best, 0, &tiles_sum, &kinds_sum, &mlo, &mhi);
    out->ukeire_tiles = tiles_sum;
    out->ukeire_kinds = kinds_sum;
    out->best_discard = {-1, best, tiles_sum, kinds_sum, mlo, mhi};
}

void analyze_hand14(const Hand34 &h, const Hand34 &visible_pool, HandAnalysis *out) {
    out->shanten_std = shanten_standard(h, 0);
    out->shanten_chiitoi = shanten_chiitoitsu(h);
    out->shanten_kokushi = shanten_kokushi(h);
    int best = out->shanten_std;
    if (out->shanten_chiitoi < best) best = out->shanten_chiitoi;
    if (out->shanten_kokushi < best) best = out->shanten_kokushi;
    out->shanten_best = best;

    DiscardEval best_ev = {-1, 99, -1, -1, 0, 0};
    Hand34 work = h;
    for (int d = 0; d < NUM_TILES; d++) {
        if (work.counts[d] == 0) continue;
        work.counts[d]--;
        int s13 = shanten_overall(work, 0);
        if (s13 <= best_ev.shanten) {
            int tsum = 0, ksum = 0;
            uint32_t mlo = 0, mhi = 0;
            ukeire_step_tail(work, visible_pool, s13, 0, &tsum, &ksum, &mlo, &mhi);
            if (s13 < best_ev.shanten || (s13 == best_ev.shanten && tsum > best_ev.ukeire_tiles)) {
                best_ev = {d, s13, tsum, ksum, mlo, mhi};
            }
        }
        work.counts[d]++;
    }

    out->ukeire_tiles = best_ev.ukeire_tiles;
    out->ukeire_kinds = best_ev.ukeire_kinds;
    out->best_discard = best_ev;
}
