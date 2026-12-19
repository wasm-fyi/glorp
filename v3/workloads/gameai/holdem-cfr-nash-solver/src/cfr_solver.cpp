#include "cfr_solver.hpp"

namespace cfr {

int32_t build_canonical_deals(const GameConfig& cfg, CanonicalDeal* out_deals, int32_t max_deals) {
    int32_t n = 0;
    const float total_pairs = static_cast<float>(cfg.num_cards * (cfg.num_cards - 1));

    if (cfg.num_suits == 1) {
        // Kuhn: 3 ranks x 1 suit -> 6 deals
        for (int32_t c0 = 0; c0 < cfg.num_cards; ++c0) {
            for (int32_t c1 = 0; c1 < cfg.num_cards; ++c1) {
                if (c0 == c1 || n >= max_deals) continue;
                out_deals[n++] = {static_cast<int8_t>(c0), static_cast<int8_t>(c1), 1.0f / total_pairs};
            }
        }
        return n;
    }

    // Multi-suit card isomorphism:
    // Fix player 0's suit to suit 0 (multiplicity = num_suits).
    // If rank1 == rank0: player 1 has (num_suits - 1) isomorphic suits -> fix suit 1.
    // If rank1 != rank0:
    //   - suited (suit 0): multiplicity = num_suits * 1
    //   - offsuit (suit 1): multiplicity = num_suits * (num_suits - 1)
    for (int32_t r0 = 0; r0 < cfg.num_ranks; ++r0) {
        int32_t c0 = r0 * cfg.num_suits + 0;
        for (int32_t r1 = 0; r1 < cfg.num_ranks; ++r1) {
            if (r0 == r1) {
                if (n < max_deals) {
                    int32_t c1 = r1 * cfg.num_suits + 1;
                    float mult = static_cast<float>(cfg.num_suits * (cfg.num_suits - 1));
                    out_deals[n++] = {static_cast<int8_t>(c0), static_cast<int8_t>(c1), mult / total_pairs};
                }
            } else {
                // Suited representative
                if (n < max_deals) {
                    int32_t c1s = r1 * cfg.num_suits + 0;
                    float mult_s = static_cast<float>(cfg.num_suits);
                    out_deals[n++] = {static_cast<int8_t>(c0), static_cast<int8_t>(c1s), mult_s / total_pairs};
                }
                // Offsuit representative
                if (n < max_deals) {
                    int32_t c1o = r1 * cfg.num_suits + 1;
                    float mult_o = static_cast<float>(cfg.num_suits * (cfg.num_suits - 1));
                    out_deals[n++] = {static_cast<int8_t>(c0), static_cast<int8_t>(c1o), mult_o / total_pairs};
                }
            }
        }
    }
    return n;
}

static float terminal_payoff(
    const GameConfig& cfg,
    const BettingState& st,
    int32_t c0,
    int32_t c1,
    int32_t board_card,
    int32_t traverser
) {
    if (st.terminal_kind == 1) {
        // Fold: winner collects loser's contribution
        int32_t winner = st.fold_winner;
        int32_t loser = winner ^ 1;
        float gain = static_cast<float>(st.contrib[loser]);
        return (winner == traverser) ? gain : -gain;
    }
    // Showdown
    int32_t s0 = evaluate_showdown_strength(cfg, c0, board_card);
    int32_t s1 = evaluate_showdown_strength(cfg, c1, board_card);
    if (s0 == s1) {
        return 0.0f;
    }
    int32_t winner = (s0 > s1) ? 0 : 1;
    float pot_half = static_cast<float>(st.contrib[winner ^ 1]);
    return (winner == traverser) ? pot_half : -pot_half;
}

// Alternating-updates CFR+ recursive tree traversal for `traverser` (0 or 1)
static float cfr_plus_traverse(
    const GameConfig& cfg,
    InfoSetTable& table,
    int32_t c0,
    int32_t c1,
    int32_t board_card,
    uint64_t history,
    int32_t hist_len,
    int32_t traverser,
    float reach_p0,
    float reach_p1,
    float chance_prob,
    float avg_weight,
    uint32_t& nodes_visited
) {
    ++nodes_visited;
    BettingState st = decode_betting_state(cfg, history, hist_len);

    if (st.terminal_kind == 1 || st.terminal_kind == 2) {
        return terminal_payoff(cfg, st, c0, c1, board_card, traverser);
    }

    // Chance node: deal community flop card when transitioning to street 1
    if (st.terminal_kind == 3 && board_card < 0) {
        int32_t rem = cfg.num_cards - 2;
        float inv_rem = 1.0f / static_cast<float>(rem);
        float ev = 0.0f;
        for (int32_t bc = 0; bc < cfg.num_cards; ++bc) {
            if (bc == c0 || bc == c1) continue;
            ev += inv_rem * cfr_plus_traverse(
                cfg, table, c0, c1, bc, history, hist_len,
                traverser, reach_p0, reach_p1, chance_prob * inv_rem,
                avg_weight, nodes_visited
            );
        }
        return ev;
    }

    int32_t actor = st.to_act;
    uint8_t actions[4];
    int32_t num_act = get_legal_actions(cfg, st, actions);

    int32_t priv = (actor == 0) ? c0 : c1;
    uint32_t bucket = canonical_hand_bucket(cfg, priv, board_card);
    uint64_t key = make_infoset_key(
        static_cast<uint8_t>(cfg.variant),
        static_cast<uint8_t>(actor),
        static_cast<uint8_t>(st.street),
        bucket,
        static_cast<uint8_t>(hist_len),
        history
    );

    InfoSet* is = table.get_or_create(key, static_cast<uint32_t>(num_act));
    compute_regret_matching_plus(*is, table);

    // Copy current strategy locally because recursive calls on same info-set cannot happen
    // in perfect-recall poker, yet keeping local copy ensures SIMD safety
    alignas(16) float strat[4];
    for (int32_t a = 0; a < 4; ++a) {
        strat[a] = is->cur_strategy[a];
    }

    alignas(16) float action_utils[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    float node_util = 0.0f;

    for (int32_t a = 0; a < num_act; ++a) {
        uint64_t next_hist = push_action(history, hist_len, actions[a]);
        float next_p0 = (actor == 0) ? (reach_p0 * strat[a]) : reach_p0;
        float next_p1 = (actor == 1) ? (reach_p1 * strat[a]) : reach_p1;

        float u = cfr_plus_traverse(
            cfg, table, c0, c1, board_card, next_hist, hist_len + 1,
            traverser, next_p0, next_p1, chance_prob, avg_weight, nodes_visited
        );
        action_utils[a] = u;
        node_util += strat[a] * u;
    }

    if (actor == traverser) {
        float opp_reach = chance_prob * ((traverser == 0) ? reach_p1 : reach_p0);
        update_regrets_cfr_plus_simd(*is, action_utils, node_util, opp_reach);
    } else if (avg_weight > 0.0f) {
        // Alternating-updates CFR+ accumulates the opponent's average strategy
        // weighted by opponent's own reach * linear iteration weight
        float actor_reach = (actor == 0) ? reach_p0 : reach_p1;
        accumulate_strategy_simd(*is, avg_weight * actor_reach);
    }

    return node_util;
}

SolveStats solve_cfr_plus(
    const GameConfig& cfg,
    InfoSetTable& table,
    uint32_t iterations,
    uint32_t avg_delay
) {
    CanonicalDeal deals[64];
    int32_t num_deals = build_canonical_deals(cfg, deals, 64);

    uint32_t total_nodes = 0;
    float p0_value_sum = 0.0f;
    float p0_weight_sum = 0.0f;

    for (uint32_t t = 1; t <= iterations; ++t) {
        float lin_w = (t > avg_delay) ? static_cast<float>(t - avg_delay) : 0.0f;

        // Player 0 traversal (updates P0 regrets, accumulates P1 linear average strategy)
        float iter_ev0 = 0.0f;
        for (int32_t d = 0; d < num_deals; ++d) {
            iter_ev0 += deals[d].weight * cfr_plus_traverse(
                cfg, table, deals[d].c0, deals[d].c1, -1, 0ULL, 0,
                0, 1.0f, 1.0f, deals[d].weight, lin_w, total_nodes
            );
        }

        // Player 1 traversal (updates P1 regrets, accumulates P0 linear average strategy)
        for (int32_t d = 0; d < num_deals; ++d) {
            (void)cfr_plus_traverse(
                cfg, table, deals[d].c0, deals[d].c1, -1, 0ULL, 0,
                1, 1.0f, 1.0f, deals[d].weight, lin_w, total_nodes
            );
        }

        if (lin_w > 0.0f) {
            p0_value_sum += lin_w * iter_ev0;
            p0_weight_sum += lin_w;
        }
    }

    SolveStats stats = {};
    stats.avg_game_value = (p0_weight_sum > 0.0f) ? (p0_value_sum / p0_weight_sum) : 0.0f;
    stats.infosets_created = table.count;
    stats.iterations = iterations;
    stats.tree_nodes_visited = total_nodes;
    stats.simplex_recoveries = table.fallback_exceptions;
    return stats;
}

} // namespace cfr
