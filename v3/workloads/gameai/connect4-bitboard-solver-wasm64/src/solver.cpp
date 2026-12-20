#include "solver.hpp"
#include <wasm_simd128.h>

namespace c4 {

namespace {

struct MoveEntry {
    uint64_t move;
    int score;
    uint8_t col;
};

class MoveSorter {
public:
    void add(uint64_t move, int score, uint8_t col) {
        int pos = size_++;
        for (; pos > 0 && entries_[pos - 1].score < score; --pos) {
            entries_[pos] = entries_[pos - 1];
        }
        entries_[pos] = {move, score, col};
    }

    int size() const { return size_; }
    const MoveEntry& operator[](int i) const { return entries_[i]; }

private:
    MoveEntry entries_[WIDTH]{};
    int size_ = 0;
};

} // namespace

void Solver::init() {
    tt_.init();
    node_count_ = 0;
}

int Solver::negamax(const Position& pos, int alpha, int beta) {
    ++node_count_;

    uint64_t next = pos.possible_non_losing_moves();
    if (next == 0) {
        return -(WIDTH * HEIGHT - int(pos.moves)) / 2;
    }

    if (int(pos.moves) >= WIDTH * HEIGHT - 2) {
        return 0;
    }

    int min = -(WIDTH * HEIGHT - 2 - int(pos.moves)) / 2;
    if (alpha < min) {
        alpha = min;
        if (alpha >= beta) return alpha;
    }

    int max = (WIDTH * HEIGHT - 1 - int(pos.moves)) / 2;
    if (beta > max) {
        beta = max;
        if (alpha >= beta) return beta;
    }

    uint64_t key = pos.key();
    uint64_t zhash = tt_.zobrist_hash(pos);
    int8_t tt_val = 0;
    uint8_t tt_flag = TT_EMPTY;
    uint8_t tt_col = 7;

    if (tt_.probe(key, zhash, tt_val, tt_flag, tt_col)) {
        int val = int(tt_val);
        if (tt_flag == TT_EXACT) {
            return val;
        } else if (tt_flag == TT_LOWER) {
            if (val > alpha) alpha = val;
        } else if (tt_flag == TT_UPPER) {
            if (val < beta) beta = val;
        }
        if (alpha >= beta) return val;
    }

    // Build ordered moves using threat bitmasks + odd/even zugzwang + TT killer hint.
    MoveSorter moves;
    int col_scores[8] = {0, 0, 0, 0, 0, 0, 0, 0};
    uint64_t col_moves[WIDTH]{};
    uint8_t valid_cols[WIDTH]{};
    int n_valid = 0;

    for (int i = WIDTH - 1; i >= 0; --i) {
        int col = COL_ORDER[i];
        uint64_t mv = next & column_mask(col);
        if (mv) {
            col_moves[n_valid] = mv;
            valid_cols[n_valid] = uint8_t(col);
            int sc = pos.move_score(mv);
            if (col == int(tt_col)) sc += 64; // TT best-move boost
            col_scores[n_valid] = sc;
            ++n_valid;
        }
    }

    // SIMD128 center-preference + bias adjustment across candidate moves.
    v128_t bias_lo = wasm_i32x4_make(4, 3, 3, 2);
    v128_t bias_hi = wasm_i32x4_make(2, 1, 1, 0);
    v128_t s_lo = wasm_v128_load(&col_scores[0]);
    v128_t s_hi = wasm_v128_load(&col_scores[4]);
    s_lo = wasm_i32x4_add(s_lo, bias_lo);
    s_hi = wasm_i32x4_add(s_hi, bias_hi);
    wasm_v128_store(&col_scores[0], s_lo);
    wasm_v128_store(&col_scores[4], s_hi);

    for (int i = 0; i < n_valid; ++i) {
        moves.add(col_moves[i], col_scores[i], valid_cols[i]);
    }

    int orig_alpha = alpha;
    uint8_t best_col = moves[0].col;
    uint64_t nodes_before = node_count_;

    for (int i = 0; i < moves.size(); ++i) {
        Position child = pos;
        child.play(moves[i].move);
        int score = -negamax(child, -beta, -alpha);
        if (score >= beta) {
            uint64_t work_delta = node_count_ - nodes_before;
            uint8_t work = uint8_t(work_delta > 255 ? 255 : work_delta);
            tt_.store(key, zhash, int8_t(score), TT_LOWER, work, moves[i].col);
            return score;
        }
        if (score > alpha) {
            alpha = score;
            best_col = moves[i].col;
        }
    }

    uint64_t work_delta = node_count_ - nodes_before;
    uint8_t work = uint8_t(work_delta > 255 ? 255 : work_delta);
    uint8_t flag = (alpha > orig_alpha) ? TT_EXACT : TT_UPPER;
    tt_.store(key, zhash, int8_t(alpha), flag, work, best_col);
    return alpha;
}

SolveResult Solver::solve(const Position& pos, bool weak) {
    uint64_t start_nodes = node_count_;

    if (pos.can_win_next()) {
        int win_col = 0;
        uint64_t win_mask = pos.winning_position() & pos.possible();
        for (int c = 0; c < WIDTH; ++c) {
            if (win_mask & column_mask(c)) {
                win_col = c;
                break;
            }
        }
        return {(WIDTH * HEIGHT + 1 - int(pos.moves)) / 2, win_col, node_count_ - start_nodes};
    }

    int min = -(WIDTH * HEIGHT - int(pos.moves)) / 2;
    int max = (WIDTH * HEIGHT + 1 - int(pos.moves)) / 2;
    if (weak) {
        min = -1;
        max = 1;
    }

    while (min < max) {
        int med = min + (max - min) / 2;
        if (med <= 0 && min / 2 < med) med = min / 2;
        else if (med >= 0 && max / 2 > med) med = max / 2;
        int r = negamax(pos, med, med + 1);
        if (r <= med) max = r;
        else min = r;
    }

    int8_t tt_val = 0;
    uint8_t tt_flag = TT_EMPTY;
    uint8_t tt_col = 3;
    tt_.probe(pos.key(), tt_.zobrist_hash(pos), tt_val, tt_flag, tt_col);

    return {min, int(tt_col), node_count_ - start_nodes};
}

} // namespace c4
