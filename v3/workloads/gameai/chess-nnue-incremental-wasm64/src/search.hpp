#ifndef CHESS_SEARCH_HPP
#define CHESS_SEARCH_HPP

#include "bitboard.hpp"
#include "nnue.hpp"
#include <stdint.h>

namespace search {

constexpr int INF_SCORE  = 30000;
constexpr int MATE_SCORE = 29000;
constexpr int TT_BITS    = 15;
constexpr int TT_SIZE    = 1 << TT_BITS; // 32,768 entries (512 KB)
constexpr int TT_MASK    = TT_SIZE - 1;

enum TTFlag : uint8_t {
    TT_EMPTY = 0,
    TT_EXACT = 1,
    TT_LOWER = 2,
    TT_UPPER = 3
};

struct TTEntry {
    uint64_t key;
    chess::Move move;
    int16_t score;
    int8_t  depth;
    uint8_t flag;
};

struct SearchResult {
    chess::Move best_move;
    int32_t     score;
    uint64_t    nodes;
    uint64_t    qnodes;
    uint64_t    tt_hits;
    uint64_t    beta_cutoffs;
    chess::Move pv[8];
    int         pv_len;
};

class Engine {
public:
    nnue::Evaluator eval;
    TTEntry        *tt;
    chess::Move     killers[nnue::MAX_PLY][2];
    int32_t         history[2][64][64];
    chess::Move     countermoves[2][64][64];
    uint64_t        nodes;
    uint64_t        qnodes;
    uint64_t        tt_hits;
    uint64_t        beta_cutoffs;

    void init();
    void clear_search_state();
    SearchResult search_position(chess::Position &pos, int max_depth);

private:
    int32_t negamax(chess::Position &pos, int depth, int ply, int32_t alpha, int32_t beta, bool allow_null, chess::Move prev_move);
    int32_t qsearch(chess::Position &pos, int ply, int32_t alpha, int32_t beta);
    void    score_moves(const chess::Position &pos, const chess::MoveList &list, int32_t *scores, chess::Move tt_move, int ply, chess::Move prev_move) const;
    int     extract_pv(chess::Position &pos, chess::Move *out_pv, int max_len);
};

} // namespace search

#endif // CHESS_SEARCH_HPP
