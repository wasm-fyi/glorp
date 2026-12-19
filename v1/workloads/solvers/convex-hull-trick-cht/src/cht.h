#ifndef CHT_H
#define CHT_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define CHT_INF ((int64_t)4000000000000000000LL)

typedef struct {
    int64_t m;
    int64_t b;
} Line;

static inline int64_t eval_line(Line ln, int64_t x) {
    return ln.m * x + ln.b;
}

/* Dynamic + Persistent Li Chao Segment Tree */
typedef struct {
    Line ln;
    int32_t left;
    int32_t right;
    bool has_line;
} LiChaoNode;

typedef struct {
    LiChaoNode* nodes;
    uint32_t count;
    uint32_t cap;
    int64_t x_min;
    int64_t x_max;
    bool is_max; /* false = min envelope, true = max envelope */
} LiChaoTree;

void lichao_init(LiChaoTree* t, uint32_t max_nodes, int64_t x_min, int64_t x_max, bool is_max);
int32_t lichao_insert_mut(LiChaoTree* t, int32_t root, Line ln);
int32_t lichao_insert_segment_mut(LiChaoTree* t, int32_t root, int64_t ql, int64_t qr, Line ln);
int32_t lichao_insert_persistent(LiChaoTree* t, int32_t root, Line ln);
int64_t lichao_query(const LiChaoTree* t, int32_t root, int64_t x);

/* Monotonic Convex Hull Trick Deque (exact 128-bit cross product, zero float error) */
typedef struct {
    Line* lines;
    uint32_t head;
    uint32_t tail;
    uint32_t cap;
    bool is_max;
} ChtDeque;

void cht_deque_init(ChtDeque* dq, uint32_t cap, bool is_max);
void cht_deque_push_mono(ChtDeque* dq, Line ln);
int64_t cht_deque_query_mono(ChtDeque* dq, int64_t x);
int64_t cht_deque_query_bin(const ChtDeque* dq, int64_t x);

/* Benchmark Suites */
uint64_t run_dp_suites(void);

#endif /* CHT_H */
