#ifndef LOOP_IR_H
#define LOOP_IR_H

#include <stdint.h>

typedef enum {
    DIR_EQ = 0,   /* (=) distance == 0 */
    DIR_LT = 1,   /* (<) forward dependence, distance > 0 */
    DIR_GT = 2,   /* (>) backward dependence, distance < 0 -> fusion illegal! */
    DIR_NONE = 3
} DepDir;

typedef enum {
    ST_FMA = 0,   /* dst[i + d] = srcA[i + da] * coeff + srcB[i + db] */
    ST_ADD = 1,   /* dst[i + d] = srcA[i + da] + srcB[i + db] */
    ST_SCALE = 2  /* dst[i + d] = srcA[i + da] * coeff */
} StmtOp;

/* 24-byte ABI shared with src/hints.wat */
typedef struct {
    uint8_t op;
    uint8_t dst_arr;
    uint8_t src_a;
    uint8_t src_b;
    int32_t dst_off;
    int32_t src_a_off;
    int32_t src_b_off;
    float coeff;
    uint32_t flags;
} LoopStmt;

typedef struct {
    int32_t id;
    int32_t lo;
    int32_t hi;
    int32_t num_stmts;
    int32_t working_set_streams;
    LoopStmt stmts[8];
} LoopNode;

typedef struct {
    LoopNode loops[16];
    int32_t num_loops;
    int32_t fusions_done;
    int32_t fusions_rejected;
    int32_t fissions_done;
} LoopNest;

void optimize_loop_nest(LoopNest *nest, int32_t cache_stream_budget);
void exec_loop_nest_relaxed(const LoopNest *nest, float arrays[8][128]);

/* Branch-hinted dependence-direction legality check in src/hints.wat */
extern int32_t hint_check_fusion_legality(const LoopStmt *s1, int32_t n1,
                                          const LoopStmt *s2, int32_t n2);

#endif
