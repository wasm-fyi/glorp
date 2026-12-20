#include "lk_solver.hpp"

namespace tsp {

static inline uint64_t next_rng(uint64_t &s) {
    uint64_t z = (s += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

int64_t evaluate_tour_cost(const TSPInstance &inst, const int32_t *tour) {
    int64_t total = 0;
    const int32_t n = inst.n;
    for (int32_t i = 0; i < n; ++i) {
        int32_t a = tour[i];
        int32_t b = tour[(i + 1 == n) ? 0 : (i + 1)];
        total += edge_cost(inst, a, b);
    }
    return total;
}

static void build_greedy_nn_tour(const TSPInstance &inst, int32_t *tour, int32_t start) {
    const int32_t n = inst.n;
    uint8_t used[MAX_CITIES];
    for (int32_t i = 0; i < n; ++i) used[i] = 0;

    int32_t cur = start;
    tour[0] = cur;
    used[cur] = 1;

    for (int32_t step = 1; step < n; ++step) {
        int32_t best = -1;
        int32_t best_d = 0x3FFFFFFF;

        // Check candidate list first
        for (int32_t k = 0; k < inst.cand_count[cur]; ++k) {
            int32_t cand = inst.cands[cur][k].to;
            if (!used[cand] && inst.cands[cur][k].dist < best_d) {
                best_d = inst.cands[cur][k].dist;
                best = cand;
            }
        }
        if (best < 0) {
            const int32_t *row = &inst.dist[cur * n];
            for (int32_t v = 0; v < n; ++v) {
                if (!used[v] && row[v] < best_d) {
                    best_d = row[v];
                    best = v;
                }
            }
        }
        cur = best;
        tour[step] = cur;
        used[cur] = 1;
    }
}

namespace {

struct LKContext {
    const TSPInstance &inst;
    TwoLevelTree &tree;
    uint8_t dlb[MAX_CITIES];
    uint8_t edge_broken[MAX_CITIES]; // tracks broken endpoints in current chain to avoid cycling
    int64_t total_cost;
    int32_t improving_moves;

    void clear_dlb_around(int32_t c) {
        dlb[c] = 0;
        dlb[tree.next(c)] = 0;
        dlb[tree.prev(c)] = 0;
    }

    /// Fast 2-opt pass with don't-look bits and candidate lists
    void fast_two_opt() {
        const int32_t n = inst.n;
        bool improved = true;
        int32_t pass = 0;
        while (improved && pass < 64) {
            improved = false;
            ++pass;
            for (int32_t t1 = 0; t1 < n; ++t1) {
                if (dlb[t1]) continue;
                int32_t t2 = tree.next(t1);
                int32_t d12 = edge_cost(inst, t1, t2);
                bool found = false;

                for (int32_t k = 0; k < inst.cand_count[t2]; ++k) {
                    int32_t t3 = inst.cands[t2][k].to;
                    int32_t d23 = inst.cands[t2][k].dist;
                    if (d23 >= d12) continue;
                    if (t3 == t1 || t3 == t2) continue;
                    int32_t t4 = tree.prev(t3);
                    if (t4 == t1 || t4 == t2) continue;
                    int32_t gain = (d12 + edge_cost(inst, t4, t3)) - (d23 + edge_cost(inst, t1, t4));
                    if (gain > 0) {
                        clear_dlb_around(t1);
                        clear_dlb_around(t2);
                        clear_dlb_around(t3);
                        clear_dlb_around(t4);
                        tree.flip(t2, t4);
                        total_cost -= gain;
                        improving_moves++;
                        improved = true;
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    int32_t t2p = tree.prev(t1);
                    int32_t d12p = edge_cost(inst, t2p, t1);
                    for (int32_t k = 0; k < inst.cand_count[t2p]; ++k) {
                        int32_t t3 = inst.cands[t2p][k].to;
                        int32_t d23 = inst.cands[t2p][k].dist;
                        if (d23 >= d12p) continue;
                        if (t3 == t1 || t3 == t2p) continue;
                        int32_t t4 = tree.next(t3);
                        if (t4 == t1 || t4 == t2p) continue;
                        int32_t gain = (d12p + edge_cost(inst, t3, t4)) - (d23 + edge_cost(inst, t4, t1));
                        if (gain > 0) {
                            clear_dlb_around(t1);
                            clear_dlb_around(t2p);
                            clear_dlb_around(t3);
                            clear_dlb_around(t4);
                            tree.flip(t4, t2p);
                            total_cost -= gain;
                            improving_moves++;
                            improved = true;
                            found = true;
                            break;
                        }
                    }
                }
                if (!found) dlb[t1] = 1;
            }
        }
    }

    /// Variable-depth sequential Lin-Kernighan search starting from anchor edge (t1, t2).
    /// Performs sequential 2-opt / 3-opt / k-opt flips up to depth 8 while maintaining positive gain.
    bool lk_step_from(int32_t t1) {
        const int32_t max_depth = 7;
        int32_t t2 = tree.next(t1);
        int32_t g0 = edge_cost(inst, t1, t2);

        // Try up to top 6 candidate extensions for t3 from t2
        int32_t lim2 = inst.cand_count[t2] < 8 ? inst.cand_count[t2] : 8;
        for (int32_t c2 = 0; c2 < lim2; ++c2) {
            int32_t t3 = inst.cands[t2][c2].to;
            if (t3 == t1 || t3 == t2) continue;
            int32_t g1 = g0 - inst.cands[t2][c2].dist;
            if (g1 <= 0) continue;

            // Choose t4 so flipping (t2 .. t3) preserves a single cycle -> t4 = prev(t3) or next(t3)
            // In sequential LK: if we break (t1, t2) and add (t2, t3), breaking (t3, prev(t3)) allows
            // closing with (t4, t1) directly via flip(t2, t4)! Wait: let t4 = tree.prev(t3)?
            // Check tour: ... t1 -> t2 -> ... -> t4 -> t3 -> ... -> t1.
            // Flipping [t2 .. t4] reverses t2..t4 so tour becomes ... t1 -> t4 -> ... -> t2 -> t3 ...!
            // That corresponds to breaking (t1, t2) and (t4, t3), and adding (t2, t3) and (t4, t1)!
            int32_t t4 = tree.prev(t3);
            if (t4 == t2 || t4 == t1) continue;
            int32_t close_gain = g1 + edge_cost(inst, t4, t3) - edge_cost(inst, t4, t1);
            if (close_gain > 0) {
                clear_dlb_around(t1);
                clear_dlb_around(t2);
                clear_dlb_around(t3);
                clear_dlb_around(t4);
                tree.flip(t2, t4);
                total_cost -= close_gain;
                improving_moves++;
                return true;
            }

            // Otherwise, try deeper sequential k-opt moves (3-opt, 4-opt, ..., k-opt) via speculative flips!
            // Save undo log of flips so we can roll back if no improving tour closure is found.
            struct FlipRec { int32_t a; int32_t b; };
            FlipRec undos[10];
            int32_t undo_cnt = 0;

            int32_t cur_gain = g1 + edge_cost(inst, t4, t3);
            tree.flip(t2, t4);
            undos[undo_cnt++] = {t4, t2}; // flipping [t4..t2] restores [t2..t4]!

            int32_t last_end = t4; // open path ends at (t1, last_end)
            bool committed = false;

            for (int32_t depth = 2; depth < max_depth; ++depth) {
                int32_t best_t5 = -1;
                int32_t best_t6 = -1;
                int32_t best_new_gain = -1;
                bool best_dir_prev = true;

                int32_t lim = inst.cand_count[last_end] < 6 ? inst.cand_count[last_end] : 6;
                for (int32_t ci = 0; ci < lim; ++ci) {
                    int32_t t5 = inst.cands[last_end][ci].to;
                    if (t5 == t1 || t5 == last_end) continue;
                    int32_t d_add = inst.cands[last_end][ci].dist;
                    int32_t g_mid = cur_gain - d_add;
                    if (g_mid <= 0) continue;

                    // If we break (t5, prev(t5)), does flipping [last_end .. prev(t5)] keep single cycle?
                    // Tour currently has t1 -> ... -> last_end -> (Wait: in current tree, t1 and last_end ARE adjacent!)
                    // Wait: because we flipped [t2..t4], in the tree now:
                    // prev(t4) == t1, wait: t1 -> t4 -> ... -> t2 -> t3 -> ...
                    // Wait: if t5 is anywhere on the cycle other than t1 or last_end(=t4):
                    // Breaking (last_end, t1) is ALREADY the open edge.
                    // In current closed tree, t1 -> t4 -> ... -> t2 -> t3 -> ... -> t1.
                    // Breaking (t5, prev(t5)) and closing (prev(t5), t1) with (t4, t5):
                    // Notice t4 == prev(t1) or next(t1)! Specifically tree.next(t1) == t4!
                    // Let's verify: before flip, t1 -> t2 -> ... -> t4 -> t3. After flip(t2, t4): t1 -> t4 -> ... -> t2 -> t3!
                    // So t4 == tree.next(t1) ALWAYS!
                    // And if we flip [t4 .. prev(t5)], the new edge from t1 goes to prev(t5), and t4 connects to t5!
                    int32_t t6 = tree.prev(t5);
                    if (t6 == last_end || t6 == t1) continue;
                    int32_t g_after = g_mid + edge_cost(inst, t5, t6);
                    int32_t total_gain = g_after - edge_cost(inst, t6, t1);
                    if (total_gain > 0) {
                        clear_dlb_around(t1);
                        clear_dlb_around(last_end);
                        clear_dlb_around(t5);
                        clear_dlb_around(t6);
                        tree.flip(last_end, t6);
                        total_cost -= total_gain;
                        improving_moves++;
                        committed = true;
                        break;
                    }
                    if (g_after > best_new_gain) {
                        best_new_gain = g_after;
                        best_t5 = t5;
                        best_t6 = t6;
                        best_dir_prev = true;
                    }
                }
                if (committed) break;
                if (best_t5 < 0 || !best_dir_prev) break;

                // Speculatively advance chain
                tree.flip(last_end, best_t6);
                undos[undo_cnt++] = {best_t6, last_end};
                cur_gain = best_new_gain;
                last_end = best_t6;
            }

            if (committed) return true;

            // Rollback speculative flips in exact reverse order
            for (int32_t u = undo_cnt - 1; u >= 0; --u) {
                tree.flip(undos[u].a, undos[u].b);
            }
        }
        return false;
    }

    void run_lk_descent() {
        const int32_t n = inst.n;
        for (int32_t i = 0; i < n; ++i) dlb[i] = 0;
        fast_two_opt();

        for (int32_t i = 0; i < n; ++i) dlb[i] = 0;
        bool improved = true;
        int32_t pass = 0;
        while (improved && pass < 24) {
            improved = false;
            ++pass;
            for (int32_t t1 = 0; t1 < n; ++t1) {
                if (dlb[t1]) continue;
                if (lk_step_from(t1)) {
                    improved = true;
                } else {
                    dlb[t1] = 1;
                }
            }
            if (improved) fast_two_opt();
        }

        // Exact 2-opt fallback polish with don't-look bits to catch any long inter-cluster crossings
        for (int32_t i = 0; i < n; ++i) dlb[i] = 0;
        bool ex_imp = true;
        int32_t ex_pass = 0;
        while (ex_imp && ex_pass < 32) {
            ex_imp = false;
            ++ex_pass;
            for (int32_t t1 = 0; t1 < n; ++t1) {
                if (dlb[t1]) continue;
                int32_t t2 = tree.next(t1);
                int32_t d12 = edge_cost(inst, t1, t2);
                bool found = false;
                int32_t t4 = tree.next(t2);
                while (t4 != t1) {
                    int32_t t3 = tree.next(t4);
                    if (t3 != t1) {
                        int32_t gain = (d12 + edge_cost(inst, t4, t3)) -
                                       (edge_cost(inst, t1, t4) + edge_cost(inst, t2, t3));
                        if (gain > 0) {
                            clear_dlb_around(t1);
                            clear_dlb_around(t2);
                            clear_dlb_around(t4);
                            clear_dlb_around(t3);
                            tree.flip(t2, t4);
                            total_cost -= gain;
                            improving_moves++;
                            ex_imp = true;
                            found = true;
                            break;
                        }
                    }
                    t4 = t3;
                }
                if (!found) dlb[t1] = 1;
            }
        }
    }
};

} // namespace

/// Non-sequential 4-opt double-bridge kick on `tour[0..n-1]`:
/// Splits tour at 4 sorted cut points (a < b < c < d) and reconnects A + D + C + B?
/// Standard double-bridge: A=[0..a], B=[a+1..b], C=[b+1..c], D=[c+1..n-1] -> A + C' + B' + D (Wait: A + D_mid?):
/// Standard orientation-preserving double-bridge: A + C_seg? Wait:
/// Cut after a, b, c, d -> segments P1=(d+1..a), P2=(a+1..b), P3=(b+1..c), P4=(c+1..d).
/// Reconnect as P1 + P3 + P2 + P4? Check endpoints:
/// P1 ends at a, P3 starts at b+1 -> edge (a, b+1)
/// P3 ends at c, P2 starts at a+1 -> edge (c, a+1)
/// P2 ends at b, P4 starts at c+1 -> edge (b, c+1)
/// P4 ends at d, P1 starts at d+1 -> edge (d, d+1) -- Wait, P1+P3+P2+P4 keeps (d, d+1)! To break all 4 edges:
/// Reconnect P1 + P4 + P3 + P2? Check:
/// P1 ends at a -> P4 starts at c+1: (a, c+1) [new]
/// P4 ends at d -> P3 starts at b+1: (d, b+1) [new]
/// P3 ends at c -> P2 starts at a+1: (c, a+1) [new]
/// P2 ends at b -> P1 starts at d+1: (b, d+1) [new]!
/// YES! P1 -> P4 -> P3 -> P2 breaks ALL FOUR edges and creates a valid non-sequential 4-opt tour!
static void double_bridge_kick(const int32_t *src, int32_t *dst, int32_t n, uint64_t &rng) {
    if (n < 16) {
        for (int32_t i = 0; i < n; ++i) dst[i] = src[i];
        return;
    }
    int32_t q = n / 4;
    int32_t p1 = 1 + static_cast<int32_t>(next_rng(rng) % static_cast<uint64_t>(q - 1));
    int32_t p2 = p1 + 2 + static_cast<int32_t>(next_rng(rng) % static_cast<uint64_t>(q - 2));
    int32_t p3 = p2 + 2 + static_cast<int32_t>(next_rng(rng) % static_cast<uint64_t>(q - 2));
    int32_t p4 = p3 + 2 + static_cast<int32_t>(next_rng(rng) % static_cast<uint64_t>(n - p3 - 3));

    int32_t out = 0;
    // P1: [0 .. p1)
    for (int32_t i = 0; i < p1; ++i) dst[out++] = src[i];
    // P4: [p3 .. p4)
    for (int32_t i = p3; i < p4; ++i) dst[out++] = src[i];
    // P3: [p2 .. p3)
    for (int32_t i = p2; i < p3; ++i) dst[out++] = src[i];
    // P2: [p1 .. p2)
    for (int32_t i = p1; i < p2; ++i) dst[out++] = src[i];
    // Tail of P1: [p4 .. n)
    for (int32_t i = p4; i < n; ++i) dst[out++] = src[i];
}

LKSolveStats solve_lin_kernighan(const TSPInstance &inst, int32_t num_kicks, uint64_t seed) {
    LKSolveStats stats{};
    stats.hk_lower_bound = inst.hk_lower_bound;

    int32_t *cur_tour = new int32_t[MAX_CITIES];
    int32_t *kicked_tour = new int32_t[MAX_CITIES];
    build_greedy_nn_tour(inst, cur_tour, 0);
    stats.init_cost = evaluate_tour_cost(inst, cur_tour);

    TwoLevelTree *tree = new TwoLevelTree();
    tree->init(cur_tour, inst.n);
    LKContext *ctx = new LKContext{inst, *tree, {}, {}, stats.init_cost, 0};
    ctx->run_lk_descent();

    tree->extract(stats.best_tour);
    stats.best_cost = evaluate_tour_cost(inst, stats.best_tour);
    if (!tree->verify()) {
        stats.best_cost = -1;
        delete ctx;
        delete tree;
        delete[] kicked_tour;
        delete[] cur_tour;
        return stats;
    }

    uint64_t rng = seed;
    for (int32_t k = 0; k < num_kicks; ++k) {
        double_bridge_kick(stats.best_tour, kicked_tour, inst.n, rng);
        tree->init(kicked_tour, inst.n);
        ctx->total_cost = evaluate_tour_cost(inst, kicked_tour);
        ctx->run_lk_descent();
        if (!tree->verify()) {
            stats.best_cost = -1;
            delete ctx;
            delete tree;
            delete[] kicked_tour;
            delete[] cur_tour;
            return stats;
        }
        tree->extract(cur_tour);
        int64_t c = evaluate_tour_cost(inst, cur_tour);
        stats.kicks_performed++;
        if (c < stats.best_cost) {
            stats.best_cost = c;
            for (int32_t i = 0; i < inst.n; ++i) stats.best_tour[i] = cur_tour[i];
        }
    }

    stats.improving_moves = ctx->improving_moves;
    delete ctx;
    delete tree;
    delete[] kicked_tour;
    delete[] cur_tour;
    return stats;
}

} // namespace tsp
