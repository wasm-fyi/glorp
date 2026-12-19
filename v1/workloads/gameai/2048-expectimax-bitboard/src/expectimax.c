#include "board64.h"
#include "glorp_shim.h"

#define TT_SIZE 32768U
#define TT_MASK (TT_SIZE - 1U)

typedef struct {
    uint64_t board;
    int32_t  score;
    uint8_t  depth;
    uint8_t  valid;
} TTEntry;

static TTEntry *g_tt = NULL;

void reset_expectimax_tt(void) {
    g_tt = (TTEntry *)glorp_calloc(TT_SIZE, sizeof(TTEntry));
}

static inline uint32_t tt_hash(board_t b) {
    uint64_t h = b ^ (b >> 33);
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    return (uint32_t)(h & TT_MASK);
}

static inline int64_t eval_board_heuristic(board_t b) {
    board_t t = transpose_board(b);
    int64_t row_sum =
        (int64_t)row_heur_lut[(b >> 0) & 0xFFFFU] +
        (int64_t)row_heur_lut[(b >> 16) & 0xFFFFU] +
        (int64_t)row_heur_lut[(b >> 32) & 0xFFFFU] +
        (int64_t)row_heur_lut[(b >> 48) & 0xFFFFU];
    int64_t col_sum =
        (int64_t)row_heur_lut[(t >> 0) & 0xFFFFU] +
        (int64_t)row_heur_lut[(t >> 16) & 0xFFFFU] +
        (int64_t)row_heur_lut[(t >> 32) & 0xFFFFU] +
        (int64_t)row_heur_lut[(t >> 48) & 0xFFFFU];

    // Extra corner anchor bonus for highest tile in top-left corner (index 0)
    uint32_t corner = (uint32_t)(b & 0xFULL);
    uint32_t max_r = max_tile_rank(b);
    int64_t bonus = (corner == max_r && max_r >= 4) ? ((int64_t)1 << (max_r + 10)) : 0;
    return row_sum + col_sum + bonus;
}

static double expectimax_move(board_t b, int depth, int max_depth, double cprob);

static double expectimax_chance(board_t b, int depth, int max_depth, double cprob) {
    if (cprob < 0.004 || depth >= max_depth) {
        return (double)eval_board_heuristic(b);
    }

    if (depth < 4 && g_tt) {
        uint32_t idx = tt_hash(b);
        TTEntry *e = &g_tt[idx];
        int rem_depth = max_depth - depth;
        if (e->valid && e->board == b && (int)e->depth >= rem_depth) {
            return (double)e->score;
        }
    }

    int empty = count_empty(b);
    if (empty == 0) {
        return (double)eval_board_heuristic(b);
    }

    double next_cprob = cprob / (double)empty;
    double total = 0.0;
    board_t tmp = b;
    board_t tile = 1;

    while (tile) {
        if ((tmp & 0xFULL) == 0ULL) {
            double v2 = expectimax_move(b | tile, depth + 1, max_depth, next_cprob * 0.9);
            double v4 = expectimax_move(b | (tile << 1), depth + 1, max_depth, next_cprob * 0.1);
            total += 0.9 * v2 + 0.1 * v4;
        }
        tmp >>= 4;
        tile <<= 4;
    }

    double res = total / (double)empty;
    if (depth < 4 && g_tt) {
        uint32_t idx = tt_hash(b);
        g_tt[idx].board = b;
        g_tt[idx].score = (int32_t)res;
        g_tt[idx].depth = (uint8_t)(max_depth - depth);
        g_tt[idx].valid = 1;
    }
    return res;
}

static double expectimax_move(board_t b, int depth, int max_depth, double cprob) {
    double best = -1e18;
    int legal = 0;
    for (int d = 0; d < 4; d++) {
        board_t nb = apply_move(b, d);
        if (nb != b) {
            legal++;
            double val = expectimax_chance(nb, depth, max_depth, cprob);
            if (val > best) best = val;
        }
    }
    if (legal == 0) return 0.0;
    return best;
}

int choose_best_move(board_t b) {
    int distinct = count_distinct_tiles(b);
    int empty = count_empty(b);
    int max_depth = 2;
    if (empty <= 6 || distinct >= 8) {
        max_depth = 3;
    }
    if (empty <= 3) {
        max_depth = 4;
    }

    int best_dir = -1;
    double best_val = -1e18;
    for (int d = 0; d < 4; d++) {
        board_t nb = apply_move(b, d);
        if (nb != b) {
            double val = expectimax_chance(nb, 0, max_depth, 1.0);
            if (val > best_val) {
                best_val = val;
                best_dir = d;
            }
        }
    }
    return best_dir;
}
