#ifndef BOARD64_H
#define BOARD64_H

#include <stdint.h>
#include <stdbool.h>

typedef uint64_t board_t;

enum {
    DIR_UP = 0,
    DIR_DOWN = 1,
    DIR_LEFT = 2,
    DIR_RIGHT = 3
};

extern uint16_t row_left_lut[65536];
extern uint16_t row_right_lut[65536];
extern uint64_t col_up_lut[65536];
extern uint64_t col_down_lut[65536];
extern uint32_t row_score_lut[65536];
extern int32_t  row_heur_lut[65536];

void init_board_luts(void);

static inline board_t transpose_board(board_t x) {
    board_t a1 = x & 0xF0F00F0FF0F00F0FULL;
    board_t a2 = x & 0x0000F0F00000F0F0ULL;
    board_t a3 = x & 0x0F0F00000F0F0000ULL;
    board_t a = a1 | (a2 << 12) | (a3 >> 12);
    board_t b1 = a & 0xFF00FF0000FF00FFULL;
    board_t b2 = a & 0x00FF00FF00000000ULL;
    board_t b3 = a & 0x00000000FF00FF00ULL;
    return b1 | (b2 >> 24) | (b3 << 24);
}

static inline board_t move_left(board_t b) {
    board_t r0 = (board_t)row_left_lut[(b >> 0) & 0xFFFFU];
    board_t r1 = (board_t)row_left_lut[(b >> 16) & 0xFFFFU];
    board_t r2 = (board_t)row_left_lut[(b >> 32) & 0xFFFFU];
    board_t r3 = (board_t)row_left_lut[(b >> 48) & 0xFFFFU];
    return r0 | (r1 << 16) | (r2 << 32) | (r3 << 48);
}

static inline board_t move_right(board_t b) {
    board_t r0 = (board_t)row_right_lut[(b >> 0) & 0xFFFFU];
    board_t r1 = (board_t)row_right_lut[(b >> 16) & 0xFFFFU];
    board_t r2 = (board_t)row_right_lut[(b >> 32) & 0xFFFFU];
    board_t r3 = (board_t)row_right_lut[(b >> 48) & 0xFFFFU];
    return r0 | (r1 << 16) | (r2 << 32) | (r3 << 48);
}

static inline board_t move_up(board_t b) {
    board_t t = transpose_board(b);
    board_t r = 0;
    r |= col_up_lut[(t >> 0) & 0xFFFFU] << 0;
    r |= col_up_lut[(t >> 16) & 0xFFFFU] << 4;
    r |= col_up_lut[(t >> 32) & 0xFFFFU] << 8;
    r |= col_up_lut[(t >> 48) & 0xFFFFU] << 12;
    return r;
}

static inline board_t move_down(board_t b) {
    board_t t = transpose_board(b);
    board_t r = 0;
    r |= col_down_lut[(t >> 0) & 0xFFFFU] << 0;
    r |= col_down_lut[(t >> 16) & 0xFFFFU] << 4;
    r |= col_down_lut[(t >> 32) & 0xFFFFU] << 8;
    r |= col_down_lut[(t >> 48) & 0xFFFFU] << 12;
    return r;
}

static inline board_t apply_move(board_t b, int dir) {
    switch (dir) {
        case DIR_UP:    return move_up(b);
        case DIR_DOWN:  return move_down(b);
        case DIR_LEFT:  return move_left(b);
        default:        return move_right(b);
    }
}

static inline int count_empty(board_t x) {
    x |= (x >> 2) & 0x3333333333333333ULL;
    x |= (x >> 1);
    x = ~x & 0x1111111111111111ULL;
    x += x >> 32;
    x += x >> 16;
    x += x >> 8;
    x += x >> 4;
    return (int)(x & 0xF);
}

static inline int count_distinct_tiles(board_t b) {
    uint32_t mask = 0;
    for (int i = 0; i < 16; i++) {
        uint32_t v = (uint32_t)((b >> (i * 4)) & 0xF);
        if (v) mask |= (1U << v);
    }
    int c = 0;
    while (mask) {
        c += (int)(mask & 1U);
        mask >>= 1;
    }
    return c;
}

static inline uint32_t max_tile_rank(board_t b) {
    uint32_t m = 0;
    for (int i = 0; i < 16; i++) {
        uint32_t v = (uint32_t)((b >> (i * 4)) & 0xF);
        if (v > m) m = v;
    }
    return m;
}

static inline uint32_t board_score(board_t b) {
    return row_score_lut[(b >> 0) & 0xFFFFU] +
           row_score_lut[(b >> 16) & 0xFFFFU] +
           row_score_lut[(b >> 32) & 0xFFFFU] +
           row_score_lut[(b >> 48) & 0xFFFFU];
}

int choose_best_move(board_t b);
void reset_expectimax_tt(void);

#endif
