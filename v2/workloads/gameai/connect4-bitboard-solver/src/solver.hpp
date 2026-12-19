#pragma once

#include "bitboard.hpp"
#include "tt.hpp"
#include <stdint.h>

namespace c4 {

struct SolveResult {
    int score;
    int best_col;
    uint64_t nodes;
};

class Solver {
public:
    void init();
    SolveResult solve(const Position& pos, bool weak = false);
    uint64_t total_nodes() const { return node_count_; }
    uint64_t tt_stores() const { return tt_.stores(); }

private:
    int negamax(const Position& pos, int alpha, int beta);

    TranspositionTable tt_;
    uint64_t node_count_ = 0;
    static constexpr int COL_ORDER[WIDTH] = {3, 2, 4, 1, 5, 0, 6};
};

} // namespace c4
