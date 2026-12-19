#include "kalah.hpp"
#include "glorp_shim.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace kalah {

bool KalahState::make_move(int m) {
    const int n = houses;
    const int num_pits = 2 * n + 2;
    const int my_base = base_idx(side);
    const int my_store = store_idx(side);
    const int opp_store = store_idx(side ^ 1);

    int pos = my_base + m;
    int stones = pits[pos];
    pits[pos] = 0;

    while (stones > 0) {
        pos = (pos + 1);
        if (pos >= num_pits) pos = 0;
        if (pos == opp_store) continue;
        pits[pos] += 1;
        stones -= 1;
    }

    ply += 1;

    // Free turn if last stone lands in own store
    if (pos == my_store) {
        return true;
    }

    // Opposite-pit capture if last stone landed in an empty own house and opposite is non-empty
    if (pos >= my_base && pos < my_base + n && pits[pos] == 1) {
        int opp = 2 * n - pos;
        if (pits[opp] > 0) {
            pits[my_store] += static_cast<uint8_t>(1 + pits[opp]);
            pits[pos] = 0;
            pits[opp] = 0;
        }
    }

    side ^= 1;
    return false;
}

int KalahState::evaluate() const {
    if (is_terminal()) {
        return final_margin();
    }
    int my_s = pits[store_idx(side)];
    int opp_s = pits[store_idx(side ^ 1)];
    int my_h = total_stones_in_houses(side);
    int opp_h = total_stones_in_houses(side ^ 1);

    // Store margin dominates; stones on own side provide sowing tempo/free-turn potential.
    int score = (my_s - opp_s) * 4 + (my_h - opp_h);
    // Bonus for immediate free-turn opportunities
    int my_base = base_idx(side);
    int my_store = store_idx(side);
    for (int i = 0; i < houses; ++i) {
        if (my_base + i + pits[my_base + i] == my_store) {
            score += 2;
        }
    }
    return score / 4;
}

void KalahState::apply_pie_swap() {
    const int n = houses;
    for (int i = 0; i < n; ++i) {
        uint8_t tmp = pits[i];
        pits[i] = pits[n + 1 + i];
        pits[n + 1 + i] = tmp;
    }
    uint8_t ts = pits[n];
    pits[n] = pits[2 * n + 1];
    pits[2 * n + 1] = ts;
    side ^= 1;
}

Solver::Solver(size_t tt_pow2_size) : tt_(nullptr), tt_mask_(tt_pow2_size - 1), nodes_(0), tt_hits_(0) {
    tt_ = static_cast<TTEntry*>(glorp_calloc(tt_pow2_size, sizeof(TTEntry)));
    uint64_t rng = 0x517cc1b727220a95ULL;
    for (int p = 0; p < MAX_PITS; ++p) {
        for (int c = 0; c <= 64; ++c) {
            zobrist_pit_[p][c] = glorp_splitmix64(&rng);
        }
    }
    zobrist_side_[0] = glorp_splitmix64(&rng);
    zobrist_side_[1] = glorp_splitmix64(&rng);
}

Solver::~Solver() {
    if (tt_) {
        glorp_free(tt_);
        tt_ = nullptr;
    }
}

void Solver::clear_tt() {
    const size_t sz = tt_mask_ + 1;
    for (size_t i = 0; i < sz; ++i) {
        tt_[i].key = 0;
        tt_[i].depth = -1;
    }
}

uint64_t Solver::hash_state(const KalahState& st) const {
    uint64_t h = zobrist_side_[st.side & 1];
    const int np = 2 * st.houses + 2;
    for (int i = 0; i < np; ++i) {
        uint8_t c = st.pits[i];
        if (c > 64) c = 64;
        h ^= zobrist_pit_[i][c];
    }
    return h;
}

int Solver::order_moves(const KalahState& st, int tt_move, uint8_t* moves) const {
    const int n = st.houses;
    const int my_base = st.base_idx(st.side);
    const int my_store = st.store_idx(st.side);
    int scores[6];
    int count = 0;

    // Right-to-left scan naturally prefers free-turn / closer-to-store pits first
    for (int m = n - 1; m >= 0; --m) {
        uint8_t stones = st.pits[my_base + m];
        if (stones == 0) continue;
        moves[count] = static_cast<uint8_t>(m);
        int prio = 0;
        if (m == tt_move) {
            prio = 10000;
        } else if (my_base + m + stones == my_store) {
            prio = 5000 + m;
        } else {
            int dest = (my_base + m + stones) % (2 * n + 1);
            if (dest >= my_base && dest < my_base + n && st.pits[dest] == 0 && st.pits[2 * n - dest] > 0) {
                prio = 2000 + st.pits[2 * n - dest] * 10;
            } else {
                prio = stones;
            }
        }
        scores[count] = prio;
        count++;
    }

    // Insertion sort descending by heuristic priority
    for (int i = 1; i < count; ++i) {
        uint8_t mv = moves[i];
        int sc = scores[i];
        int j = i - 1;
        while (j >= 0 && scores[j] < sc) {
            moves[j + 1] = moves[j];
            scores[j + 1] = scores[j];
            j--;
        }
        moves[j + 1] = mv;
        scores[j + 1] = sc;
    }

    return count;
}

int Solver::alphabeta(const KalahState& st, int depth, int alpha, int beta) {
    nodes_ += 1;

    if (st.is_terminal()) {
        return st.final_margin();
    }
    if (depth <= 0) {
        return st.evaluate();
    }

    const uint64_t key = hash_state(st);
    TTEntry& entry = tt_[key & tt_mask_];
    int tt_move = -1;
    const int orig_alpha = alpha;

    if (entry.key == key) {
        tt_move = entry.best_move;
        if (entry.depth >= depth) {
            tt_hits_ += 1;
            if (entry.bound == Bound::EXACT) {
                return entry.score;
            } else if (entry.bound == Bound::LOWER) {
                if (entry.score > alpha) alpha = entry.score;
            } else if (entry.bound == Bound::UPPER) {
                if (entry.score < beta) beta = entry.score;
            }
            if (alpha >= beta) {
                return entry.score;
            }
        }
    }

    uint8_t moves[6];
    const int count = order_moves(st, tt_move, moves);
    if (count == 0) {
        return st.final_margin();
    }

    int best_val = -INF_SCORE;
    uint8_t best_mv = moves[0];

    for (int i = 0; i < count; ++i) {
        KalahState child = st;
        const bool free_turn = child.make_move(moves[i]);
        int val;
        if (free_turn) {
            // Same side remains to move: do NOT negate score or swap alpha/beta.
            val = alphabeta(child, depth - 1, alpha, beta);
        } else {
            val = -alphabeta(child, depth - 1, -beta, -alpha);
        }

        if (val > best_val) {
            best_val = val;
            best_mv = moves[i];
        }
        if (val > alpha) {
            alpha = val;
        }
        if (alpha >= beta) {
            break;
        }
    }

    Bound b = Bound::EXACT;
    if (best_val <= orig_alpha) {
        b = Bound::UPPER;
    } else if (best_val >= beta) {
        b = Bound::LOWER;
    }
    if (entry.key == 0 || entry.depth <= depth) {
        entry.key = key;
        entry.score = static_cast<int16_t>(best_val);
        entry.depth = static_cast<int8_t>(depth);
        entry.best_move = best_mv;
        entry.bound = b;
    }

    return best_val;
}

Solver::SearchResult Solver::solve_iterative(const KalahState& root, int max_depth) {
    nodes_ = 0;
    tt_hits_ = 0;
    int best_score = 0;
    int best_move = -1;

    uint8_t moves[6];
    for (int d = 1; d <= max_depth; ++d) {
        int alpha = -INF_SCORE;
        int beta = INF_SCORE;
        const uint64_t key = hash_state(root);
        int tt_mv = (tt_[key & tt_mask_].key == key) ? tt_[key & tt_mask_].best_move : -1;
        const int cnt = order_moves(root, tt_mv, moves);
        if (cnt == 0) {
            best_score = root.final_margin();
            break;
        }

        int cur_best = -INF_SCORE;
        int cur_mv = moves[0];
        for (int i = 0; i < cnt; ++i) {
            KalahState child = root;
            bool free_turn = child.make_move(moves[i]);
            int val = free_turn
                ? alphabeta(child, d - 1, alpha, beta)
                : -alphabeta(child, d - 1, -beta, -alpha);
            if (val > cur_best) {
                cur_best = val;
                cur_mv = moves[i];
            }
            if (val > alpha) alpha = val;
        }
        best_score = cur_best;
        best_move = cur_mv;

        TTEntry& re = tt_[key & tt_mask_];
        re.key = key;
        re.score = static_cast<int16_t>(best_score);
        re.depth = static_cast<int8_t>(d);
        re.best_move = static_cast<uint8_t>(best_move);
        re.bound = Bound::EXACT;
    }

    return SearchResult{best_score, best_move, nodes_, tt_hits_};
}

Solver::SearchResult Solver::solve_with_pie_rule(const KalahState& root, int max_depth, bool* out_should_swap) {
    // Evaluate normal continuation vs pie-rule swap for the second player.
    SearchResult normal = solve_iterative(root, max_depth);
    KalahState swapped = root;
    swapped.apply_pie_swap();
    SearchResult swap_res = solve_iterative(swapped, max_depth);
    // Note: if current player swaps, they inherit opponent's board as their own -> swap_res.score.
    if (swap_res.score > normal.score) {
        if (out_should_swap) *out_should_swap = true;
        return swap_res;
    }
    if (out_should_swap) *out_should_swap = false;
    return normal;
}

} // namespace kalah
