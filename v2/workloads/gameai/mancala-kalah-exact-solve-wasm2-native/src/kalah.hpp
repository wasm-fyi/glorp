#pragma once
#include <stdint.h>
#include <stddef.h>

namespace kalah {

static constexpr int MAX_PITS = 14;
static constexpr int INF_SCORE = 10000;

enum class Bound : uint8_t {
    EXACT = 0,
    LOWER = 1,
    UPPER = 2,
};

struct TTEntry {
    uint64_t key;
    int16_t score;
    int8_t depth;
    uint8_t best_move;
    Bound bound;
};

struct KalahState {
    uint8_t pits[MAX_PITS];
    uint8_t houses;   // N (3..6)
    uint8_t side;     // 0 or 1
    uint8_t ply;      // moves played so far (for pie-rule tracking)

    int store_idx(int s) const {
        return s == 0 ? houses : (2 * houses + 1);
    }

    int base_idx(int s) const {
        return s == 0 ? 0 : (houses + 1);
    }

    int total_stones_in_houses(int s) const {
        int b = base_idx(s);
        int sum = 0;
        for (int i = 0; i < houses; ++i) sum += pits[b + i];
        return sum;
    }

    bool is_terminal() const {
        return total_stones_in_houses(0) == 0 || total_stones_in_houses(1) == 0;
    }

    // Sweeps remaining house stones into stores and returns exact stone margin from `side`'s view.
    int final_margin() const {
        int s0 = pits[store_idx(0)] + total_stones_in_houses(0);
        int s1 = pits[store_idx(1)] + total_stones_in_houses(1);
        return (side == 0) ? (s0 - s1) : (s1 - s0);
    }

    // Applies move `m` (0..houses-1). Returns true iff `side` keeps turn (free turn).
    bool make_move(int m);

    // Evaluates static heuristic margin when reaching depth limit.
    int evaluate() const;

    // Pie-rule swap: switches active player's ownership of pits & stores.
    void apply_pie_swap();
};

class Solver {
public:
    explicit Solver(size_t tt_pow2_size);
    ~Solver();

    void clear_tt();
    uint64_t hash_state(const KalahState& st) const;

    struct SearchResult {
        int score;
        int best_move;
        uint64_t nodes;
        uint64_t tt_hits;
    };

    SearchResult solve_iterative(const KalahState& root, int max_depth);
    SearchResult solve_with_pie_rule(const KalahState& root, int max_depth, bool* out_should_swap);

private:
    TTEntry* tt_;
    size_t tt_mask_;
    uint64_t zobrist_pit_[MAX_PITS][65];
    uint64_t zobrist_side_[2];
    uint64_t nodes_;
    uint64_t tt_hits_;

    int alphabeta(const KalahState& st, int depth, int alpha, int beta);
    int order_moves(const KalahState& st, int tt_move, uint8_t* moves) const;
};

} // namespace kalah
