#ifndef HOLDEM_CARDS_HPP
#define HOLDEM_CARDS_HPP

#include <stdint.h>

namespace cfr {

enum class GameVariant : uint8_t {
    Kuhn = 0,        // 3 cards (J, Q, K), 1 street, 2 actions
    Leduc = 1,       // 6 cards (J, Q, K x 2 suits), 2 streets, 3 actions
    MicroHoldem = 2, // 12 cards (T, J, Q, K x 3 suits), 2 streets, 4 actions + suit-iso
};

struct GameConfig {
    GameVariant variant;
    int32_t num_ranks;
    int32_t num_suits;
    int32_t num_cards;
    int32_t num_streets;
    int32_t max_raises_per_street;
    int32_t ante;
    int32_t bet_sizes[2];      // Street 0 and Street 1 base bet sizes
    bool allow_pot_raise;      // True for MicroHoldem (4 actions: Fold/Call/SmallBet/PotBet)
};

inline constexpr GameConfig kKuhnConfig = {
    GameVariant::Kuhn, 3, 1, 3, 1, 1, 1, {1, 0}, false
};

inline constexpr GameConfig kLeducConfig = {
    GameVariant::Leduc, 3, 2, 6, 2, 2, 1, {2, 4}, false
};

inline constexpr GameConfig kMicroHoldemConfig = {
    GameVariant::MicroHoldem, 4, 3, 12, 2, 2, 1, {2, 4}, true
};

// Action encoding packed 3 bits per action into a uint64_t history word:
//   0 = none/empty
//   1 = Check / Call ('c')
//   2 = Fold ('f')
//   3 = Bet / Raise standard ('b')
//   4 = Pot Bet / Large Raise ('p') [MicroHoldem only]
enum ActionCode : uint8_t {
    ACT_NONE = 0,
    ACT_CALL = 1,
    ACT_FOLD = 2,
    ACT_BET  = 3,
    ACT_POT  = 4,
};

inline int32_t card_rank(int32_t card, int32_t num_suits) {
    return card / num_suits;
}

inline int32_t card_suit(int32_t card, int32_t num_suits) {
    return card % num_suits;
}

// Card-isomorphism canonical bucket ID for (private_card, board_card).
// Collapses all suit symmetries into canonical equivalence classes:
//   - Preflop (board_card < 0): rank only (0..num_ranks-1)
//   - Postflop (board_card >= 0):
//       * Leduc (2 suits): (priv_rank * 4 + board_rank) since suited pair is impossible
//         and suited vs offsuit has identical showdown equity
//       * MicroHoldem (3 suits): includes suited flush-draw indicator bit for paired/connected
//         cards, mapping 132 concrete (priv, board) pairs into 32 canonical buckets!
uint32_t canonical_hand_bucket(
    const GameConfig& cfg,
    int32_t priv_card,
    int32_t board_card
);

// Evaluate exact 1-private + 0/1-board showdown strength:
// Higher score wins; equal score splits the pot.
// Pair with board beats any unpaired hand; in MicroHoldem, suited high card gets tie-break bonus
// (simulating suitedness equity in multi-suit Hold'em).
int32_t evaluate_showdown_strength(
    const GameConfig& cfg,
    int32_t priv_card,
    int32_t board_card
);

// Betting state decoded from packed history via tail-recursive state machine
struct BettingState {
    int8_t to_act;           // 0 or 1
    int8_t street;           // 0 or 1
    int8_t street_actions;   // actions taken on current street
    int8_t raises_this_st;   // number of bets/raises on current street
    int8_t facing_bet;       // 1 if facing an uncalled bet/raise
    int8_t terminal_kind;    // 0=ongoing, 1=fold (winner=folder^1), 2=showdown, 3=chance_flop
    int8_t fold_winner;      // 0 or 1 if terminal_kind == 1
    int16_t contrib[2];      // chips contributed by player 0 and player 1
};

// Decode a packed action history (3 bits per action, length `len`) into a BettingState
// using a musttail state machine.
BettingState decode_betting_state(const GameConfig& cfg, uint64_t history, int32_t len);

// Fill legal actions for a non-terminal BettingState; returns count (2, 3, or 4).
int32_t get_legal_actions(
    const GameConfig& cfg,
    const BettingState& st,
    uint8_t out_actions[4]
);

inline uint64_t push_action(uint64_t history, int32_t len, uint8_t act) {
    return history | (static_cast<uint64_t>(act & 7u) << (len * 3));
}

} // namespace cfr

#endif // HOLDEM_CARDS_HPP
