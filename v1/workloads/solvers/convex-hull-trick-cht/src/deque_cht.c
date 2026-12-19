#include "cht.h"

/* Exact signed 64x64 -> 128-bit comparison: returns true if a*b >= c*d without compiler libcalls */
typedef struct {
    uint64_t lo;
    int64_t hi;
} S128;

static S128 mul_i64_to_s128(int64_t a, int64_t b) {
    bool neg = (a < 0) ^ (b < 0);
    uint64_t ua = (a < 0) ? (uint64_t)(-(a + 1)) + 1ULL : (uint64_t)a;
    uint64_t ub = (b < 0) ? (uint64_t)(-(b + 1)) + 1ULL : (uint64_t)b;

    uint64_t a_lo = (uint32_t)ua;
    uint64_t a_hi = ua >> 32;
    uint64_t b_lo = (uint32_t)ub;
    uint64_t b_hi = ub >> 32;

    uint64_t p00 = a_lo * b_lo;
    uint64_t p01 = a_lo * b_hi;
    uint64_t p10 = a_hi * b_lo;
    uint64_t p11 = a_hi * b_hi;

    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    uint64_t lo = (p00 & 0xffffffffULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);

    if (neg && (lo != 0 || hi != 0)) {
        lo = ~lo + 1ULL;
        hi = ~hi + (lo == 0 ? 1ULL : 0ULL);
    }
    return (S128){lo, (int64_t)hi};
}

static bool s128_ge(S128 x, S128 y) {
    if (x.hi != y.hi) return x.hi > y.hi;
    return x.lo >= y.lo;
}

/*
 * Check if line l2 is redundant between l1 and l3.
 * For lower envelope with strictly decreasing slopes (m1 > m2 > m3):
 *   x(l1, l2) = (b2 - b1) / (m1 - m2)
 *   x(l1, l3) = (b3 - b1) / (m1 - m3)
 *   l2 is redundant iff x(l1, l2) >= x(l1, l3),
 *   i.e., (b2 - b1) * (m1 - m3) >= (b3 - b1) * (m1 - m2)  [since m1-m2 > 0, m1-m3 > 0].
 *
 * For upper envelope with strictly increasing slopes (m1 < m2 < m3):
 *   x(l1, l2) = (b1 - b2) / (m2 - m1)
 *   x(l1, l3) = (b1 - b3) / (m3 - m1)
 *   l2 is redundant iff (b1 - b2) * (m3 - m1) >= (b1 - b3) * (m2 - m1).
 */
static bool is_redundant(Line l1, Line l2, Line l3, bool is_max) {
    if (is_max) {
        if (l2.m == l3.m) return l3.b >= l2.b;
        S128 lhs = mul_i64_to_s128(l1.b - l2.b, l3.m - l1.m);
        S128 rhs = mul_i64_to_s128(l1.b - l3.b, l2.m - l1.m);
        return s128_ge(lhs, rhs);
    } else {
        if (l2.m == l3.m) return l3.b <= l2.b;
        S128 lhs = mul_i64_to_s128(l2.b - l1.b, l1.m - l3.m);
        S128 rhs = mul_i64_to_s128(l3.b - l1.b, l1.m - l2.m);
        return s128_ge(lhs, rhs);
    }
}

void cht_deque_init(ChtDeque* dq, uint32_t cap, bool is_max) {
    dq->lines = (Line*)glorp_malloc((size_t)cap * sizeof(Line));
    dq->head = 0;
    dq->tail = 0;
    dq->cap = cap;
    dq->is_max = is_max;
}

void cht_deque_push_mono(ChtDeque* dq, Line ln) {
    // Handle identical slope to tail line
    if (dq->tail > dq->head && dq->lines[dq->tail - 1].m == ln.m) {
        bool better = dq->is_max ? (ln.b > dq->lines[dq->tail - 1].b) : (ln.b < dq->lines[dq->tail - 1].b);
        if (!better) return;
        dq->tail--;
    }
    while (dq->tail - dq->head >= 2) {
        Line l1 = dq->lines[dq->tail - 2];
        Line l2 = dq->lines[dq->tail - 1];
        if (is_redundant(l1, l2, ln, dq->is_max)) {
            dq->tail--;
        } else {
            break;
        }
    }
    if (dq->tail >= dq->cap) __builtin_trap();
    dq->lines[dq->tail++] = ln;
}

int64_t cht_deque_query_mono(ChtDeque* dq, int64_t x) {
    if (dq->head >= dq->tail) return dq->is_max ? -CHT_INF : CHT_INF;
    while (dq->tail - dq->head >= 2) {
        int64_t v0 = eval_line(dq->lines[dq->head], x);
        int64_t v1 = eval_line(dq->lines[dq->head + 1], x);
        bool advance = dq->is_max ? (v1 >= v0) : (v1 <= v0);
        if (advance) dq->head++;
        else break;
    }
    return eval_line(dq->lines[dq->head], x);
}

int64_t cht_deque_query_bin(const ChtDeque* dq, int64_t x) {
    if (dq->head >= dq->tail) return dq->is_max ? -CHT_INF : CHT_INF;
    uint32_t lo = dq->head, hi = dq->tail - 1;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        int64_t v0 = eval_line(dq->lines[mid], x);
        int64_t v1 = eval_line(dq->lines[mid + 1], x);
        bool go_right = dq->is_max ? (v1 >= v0) : (v1 <= v0);
        if (go_right) lo = mid + 1;
        else hi = mid;
    }
    return eval_line(dq->lines[lo], x);
}
