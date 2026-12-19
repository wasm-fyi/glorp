#ifndef JOY_PROG_H
#define JOY_PROG_H

#include <stdint.h>
#include <stddef.h>

enum {
    J_DUP = 1, J_POP = 2, J_SWAP = 3, J_ROLLUP = 4, J_ROLLDOWN = 5,
    J_ADD = 6, J_SUB = 7, J_MUL = 8, J_DIV = 9, J_REM = 10,
    J_LT = 11, J_GT = 12, J_EQ = 13, J_NULL = 14, J_SMALL = 15,
    J_CONS = 16, J_UNCONS = 17, J_SWONS = 18, J_FIRST = 19, J_REST = 20,
    J_CONCAT = 21, J_ENCONCAT = 22, J_SIZE = 23,
    J_I = 24, J_DIP = 25, J_IFTE = 26, J_TIMES = 27,
    J_LINREC = 28, J_BINREC = 29, J_MAP = 30, J_FILTER = 31, J_FOLD = 32,
    J_SPLIT = 33
};

enum {
    JK_INT = 0,
    JK_BOOL = 1,
    JK_OP = 2,
    JK_QUOTE = 3
};

typedef struct {
    int32_t kind;
    int32_t a;
    int32_t b;
} JoyNode;

typedef struct {
    JoyNode *nodes;
    int32_t *indices;
    int32_t n_nodes;
    int32_t n_idx;
} JoyBuilder;

void joy_init(JoyBuilder *jb, JoyNode *nbuf, int32_t *ibuf);
int32_t joy_int(JoyBuilder *jb, int32_t v);
int32_t joy_op(JoyBuilder *jb, int32_t op);
int32_t joy_quote(JoyBuilder *jb, const int32_t *items, int32_t count);

uint64_t joy_run_program(
    const JoyNode *nodes,
    const int32_t *indices,
    int32_t root_start,
    int32_t root_len,
    int64_t *out_top
);

#endif
