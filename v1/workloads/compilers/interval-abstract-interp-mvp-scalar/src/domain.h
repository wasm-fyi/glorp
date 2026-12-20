#ifndef ABS_DOMAIN_H
#define ABS_DOMAIN_H

#include <stdint.h>
#include <stdbool.h>

#define IV_NEG_INF (-1000000000LL)
#define IV_POS_INF ( 1000000000LL)

typedef struct {
    int64_t lo;
    int64_t hi;
    bool    is_bot;
} Interval;

/* Congruence { rem + k * mod | k in Z }, with mod == 0 => singleton {rem}, mod == 1 => Top */
typedef struct {
    uint64_t mod;
    int64_t  rem;
    bool     is_bot;
} Congruence;

typedef struct {
    Interval   iv;
    Congruence cg;
} AbsVal;

typedef enum {
    CMP_LT = 0,
    CMP_LE,
    CMP_EQ,
    CMP_NE,
    CMP_GE,
    CMP_GT
} CmpKind;

/* Multi-value return pair (exercises -mmultivalue ABI) */
typedef struct {
    AbsVal true_lhs;
    AbsVal false_lhs;
} RefinedPair;

Interval   iv_bot(void);
Interval   iv_top(void);
Interval   iv_const(int64_t c);
Interval   iv_range(int64_t lo, int64_t hi);
Interval   iv_join(Interval a, Interval b);
Interval   iv_meet(Interval a, Interval b);
Interval   iv_widen(Interval old_v, Interval new_v, const int64_t *thresholds, int n_thresh);
Interval   iv_narrow(Interval old_v, Interval new_v);
Interval   iv_add(Interval a, Interval b);
Interval   iv_sub(Interval a, Interval b);
Interval   iv_mul(Interval a, Interval b);
Interval   iv_and(Interval a, Interval b);
Interval   iv_shl(Interval a, Interval b);
Interval   iv_shr(Interval a, Interval b);

Congruence cg_bot(void);
Congruence cg_top(void);
Congruence cg_const(int64_t c);
Congruence cg_make(uint64_t mod, int64_t rem);
Congruence cg_join(Congruence a, Congruence b);
Congruence cg_meet(Congruence a, Congruence b);
Congruence cg_add(Congruence a, Congruence b);
Congruence cg_sub(Congruence a, Congruence b);
Congruence cg_mul(Congruence a, Congruence b);
Congruence cg_and(Congruence a, Congruence b);
Congruence cg_shl(Congruence a, Congruence b);

AbsVal     av_bot(void);
AbsVal     av_top(void);
AbsVal     av_const(int64_t c);
AbsVal     av_reduce(AbsVal v);
AbsVal     av_join(AbsVal a, AbsVal b);
AbsVal     av_meet(AbsVal a, AbsVal b);
AbsVal     av_widen(AbsVal old_v, AbsVal new_v, const int64_t *thresholds, int n_thresh);
AbsVal     av_narrow(AbsVal old_v, AbsVal new_v);
bool       av_equal(AbsVal a, AbsVal b);

RefinedPair av_refine_cmp(AbsVal lhs, AbsVal rhs, CmpKind cmp);
AbsVal      av_refine_bitmask_eq(AbsVal lhs, uint64_t mask, int64_t rem, bool taken);

#endif
