#ifndef CHESS_H
#define CHESS_H

#include <stdint.h>
#include <stdbool.h>

enum { WHITE = 0, BLACK = 1 };

enum {
    WP = 0, WN, WB, WR, WQ, WK,
    BP = 6, BN, BB, BR, BQ, BK,
    NO_PIECE = 12
};

enum {
    CASTLE_WK = 1,
    CASTLE_WQ = 2,
    CASTLE_BK = 4,
    CASTLE_BQ = 8
};

// Move packed in u32:
// bits 0..5: from (0..63)
// bits 6..11: to (0..63)
// bits 12..15: piece (0..11)
// bits 16..19: promo (0..11 or NO_PIECE)
// bits 20..23: flags (1=capture, 2=ep, 4=castle, 8=double_push)
#define MK_MOVE(f, t, pc, pr, fl) \
    ((uint32_t)(f) | ((uint32_t)(t) << 6) | ((uint32_t)(pc) << 12) | \
     ((uint32_t)(pr) << 16) | ((uint32_t)(fl) << 20))

#define MV_FROM(m)  ((int)((m) & 63u))
#define MV_TO(m)    ((int)(((m) >> 6) & 63u))
#define MV_PIECE(m) ((int)(((m) >> 12) & 15u))
#define MV_PROMO(m) ((int)(((m) >> 16) & 15u))
#define MV_FLAGS(m) ((int)(((m) >> 20) & 15u))

#define FL_CAPTURE     1
#define FL_EP          2
#define FL_CASTLE      4
#define FL_DOUBLE_PUSH 8

typedef struct {
    uint64_t bb[12];
    uint64_t occ[3]; // 0=white, 1=black, 2=both
    uint8_t  board[64];
    int      side;
    int      castle;
    int      ep_sq; // -1 if none
} ChessBoard;

typedef struct {
    uint32_t move;
    uint8_t  captured;
    int8_t   ep_sq;
    uint8_t  castle;
} UndoInfo;

typedef struct {
    uint32_t moves[256];
    int      count;
} MoveList;

void chess_init_tables(void);
bool chess_parse_fen(ChessBoard *b, const char *fen);
int  chess_gen_legal(const ChessBoard *b, MoveList *list);
void chess_make_move(ChessBoard *b, uint32_t m, UndoInfo *u);
void chess_unmake_move(ChessBoard *b, const UndoInfo *u);
bool chess_is_square_attacked(const ChessBoard *b, int sq, int by_side);
uint64_t chess_simd_board_sig(const ChessBoard *b);

#endif
