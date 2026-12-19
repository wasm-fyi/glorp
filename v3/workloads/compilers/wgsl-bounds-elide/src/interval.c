#include "wgsl_ir.h"

Interval iv_make(int64_t lo, int64_t hi) {
    Interval r = {lo, hi};
    return r;
}

Interval iv_add(Interval a, Interval b) {
    Interval r = {a.lo + b.lo, a.hi + b.hi};
    return r;
}

Interval iv_scale(Interval a, int64_t k) {
    if (k >= 0) {
        Interval r = {a.lo * k, a.hi * k};
        return r;
    } else {
        Interval r = {a.hi * k, a.lo * k};
        return r;
    }
}

Interval iv_clamp_max(Interval a, int64_t upper_inc) {
    if (a.hi > upper_inc) a.hi = upper_inc;
    if (a.lo > a.hi) a.lo = a.hi;
    return a;
}

Interval iv_clamp_min(Interval a, int64_t lower_inc) {
    if (a.lo < lower_inc) a.lo = lower_inc;
    if (a.hi < a.lo) a.hi = a.lo;
    return a;
}
