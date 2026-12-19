#include "cards.hpp"

namespace cfr {

uint32_t canonical_hand_bucket(
    const GameConfig& cfg,
    int32_t priv_card,
    int32_t board_card
) {
    int32_t pr = card_rank(priv_card, cfg.num_suits);
    if (board_card < 0) {
        return static_cast<uint32_t>(pr);
    }
    int32_t br = card_rank(board_card, cfg.num_suits);
    if (cfg.variant == GameVariant::MicroHoldem) {
        // Suit isomorphism: distinguish suited (same suit) vs offsuit (all other suits isomorphic)
        int32_t suited = (card_suit(priv_card, cfg.num_suits) == card_suit(board_card, cfg.num_suits)) ? 1 : 0;
        return static_cast<uint32_t>(16 + (pr * cfg.num_ranks + br) * 2 + suited);
    }
    return static_cast<uint32_t>(8 + pr * cfg.num_ranks + br);
}

int32_t evaluate_showdown_strength(
    const GameConfig& cfg,
    int32_t priv_card,
    int32_t board_card
) {
    int32_t pr = card_rank(priv_card, cfg.num_suits);
    if (board_card < 0) {
        return pr;
    }
    int32_t br = card_rank(board_card, cfg.num_suits);
    if (pr == br) {
        // Pair beats all unpaired hands
        return 100 + pr * 4;
    }
    int32_t base = pr * 4;
    if (cfg.variant == GameVariant::MicroHoldem) {
        // Suited connector/flush-draw equity tie-break
        int32_t suited = (card_suit(priv_card, cfg.num_suits) == card_suit(board_card, cfg.num_suits)) ? 1 : 0;
        int32_t diff = pr > br ? (pr - br) : (br - pr);
        if (suited && diff == 1) {
            base += 2; // Suited connector beats offsuit same rank
        } else if (suited) {
            base += 1;
        }
    }
    return base;
}

// Musttail recursive betting-tree history decoder (exercises Wasm 3.0 tail-call + sign-extension)
static BettingState decode_step_tail(
    const GameConfig& cfg,
    uint64_t history,
    int32_t idx,
    int32_t len,
    BettingState st
) {
    if (idx >= len || st.terminal_kind != 0) {
        return st;
    }
    uint8_t act = static_cast<uint8_t>((history >> (idx * 3)) & 7u);
    int8_t actor = st.to_act;
    int8_t opp = static_cast<int8_t>(actor ^ 1);
    int32_t bet_unit = cfg.bet_sizes[st.street];

    if (act == ACT_FOLD) {
        st.terminal_kind = 1;
        st.fold_winner = opp;
        return st;
    } else if (act == ACT_CALL) {
        if (st.facing_bet) {
            // Match opponent's contribution
            st.contrib[actor] = st.contrib[opp];
            st.facing_bet = 0;
            st.street_actions = static_cast<int8_t>(st.street_actions + 1);
            // Calling a bet closes the current betting street
            if (st.street + 1 < cfg.num_streets) {
                st.street = static_cast<int8_t>(st.street + 1);
                st.street_actions = 0;
                st.raises_this_st = 0;
                st.to_act = 0;
                if (idx + 1 == len) {
                    st.terminal_kind = 3; // Need chance flop deal
                }
            } else {
                st.terminal_kind = 2; // Showdown
            }
        } else {
            // Check
            st.street_actions = static_cast<int8_t>(st.street_actions + 1);
            if (st.street_actions >= 2) {
                // Check-check closes the street
                if (st.street + 1 < cfg.num_streets) {
                    st.street = static_cast<int8_t>(st.street + 1);
                    st.street_actions = 0;
                    st.raises_this_st = 0;
                    st.to_act = 0;
                    if (idx + 1 == len) {
                        st.terminal_kind = 3;
                    }
                } else {
                    st.terminal_kind = 2;
                }
            } else {
                st.to_act = opp;
            }
        }
    } else if (act == ACT_BET || act == ACT_POT) {
        int32_t raise_amt = (act == ACT_POT) ? (bet_unit * 2) : bet_unit;
        st.contrib[actor] = static_cast<int16_t>(st.contrib[opp] + raise_amt);
        st.facing_bet = 1;
        st.raises_this_st = static_cast<int8_t>(st.raises_this_st + 1);
        st.street_actions = static_cast<int8_t>(st.street_actions + 1);
        st.to_act = opp;
    }

    __attribute__((musttail))
    return decode_step_tail(cfg, history, idx + 1, len, st);
}

BettingState decode_betting_state(const GameConfig& cfg, uint64_t history, int32_t len) {
    BettingState init = {};
    init.to_act = 0;
    init.street = 0;
    init.street_actions = 0;
    init.raises_this_st = 0;
    init.facing_bet = 0;
    init.terminal_kind = 0;
    init.fold_winner = -1;
    init.contrib[0] = static_cast<int16_t>(cfg.ante);
    init.contrib[1] = static_cast<int16_t>(cfg.ante);
    return decode_step_tail(cfg, history, 0, len, init);
}

int32_t get_legal_actions(
    const GameConfig& cfg,
    const BettingState& st,
    uint8_t out_actions[4]
) {
    int32_t n = 0;
    if (st.facing_bet) {
        out_actions[n++] = ACT_FOLD;
        out_actions[n++] = ACT_CALL;
        if (st.raises_this_st < cfg.max_raises_per_street) {
            out_actions[n++] = ACT_BET;
            if (cfg.allow_pot_raise) {
                out_actions[n++] = ACT_POT;
            }
        }
    } else {
        out_actions[n++] = ACT_CALL; // Check
        if (st.raises_this_st < cfg.max_raises_per_street) {
            out_actions[n++] = ACT_BET;
            if (cfg.allow_pot_raise) {
                out_actions[n++] = ACT_POT;
            }
        }
    }
    return n;
}

} // namespace cfr
