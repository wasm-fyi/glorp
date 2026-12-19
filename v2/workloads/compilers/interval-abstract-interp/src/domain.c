#include "domain.h"

static inline int64_t clamp_inf(int64_t x) {
    if (x <= IV_NEG_INF) return IV_NEG_INF;
    if (x >= IV_POS_INF) return IV_POS_INF;
    return x;
}

static inline int64_t i64_min(int64_t a, int64_t b) { return a < b ? a : b; }
static inline int64_t i64_max(int64_t a, int64_t b) { return a > b ? a : b; }

static uint64_t u64_gcd(uint64_t a, uint64_t b) {
    while (b != 0) {
        uint64_t t = a % b;
        a = b;
        b = t;
    }
    return a;
}

static int64_t mod_norm(int64_t x, uint64_t m) {
    if (m == 0) return x;
    int64_t sm = (int64_t)m;
    int64_t r = x % sm;
    if (r < 0) r += sm;
    return r;
}

/* Extended GCD: returns g = gcd(a, b), sets *x, *y such that a*x + b*y = g */
static int64_t egcd(int64_t a, int64_t b, int64_t *x, int64_t *y) {
    if (b == 0) {
        *x = 1;
        *y = 0;
        return a;
    }
    int64_t x1 = 0, y1 = 0;
    int64_t g = egcd(b, a % b, &x1, &y1);
    *x = y1;
    *y = x1 - (a / b) * y1;
    return g;
}

Interval iv_bot(void) { return (Interval){ 1, 0, true }; }
Interval iv_top(void) { return (Interval){ IV_NEG_INF, IV_POS_INF, false }; }
Interval iv_const(int64_t c) { int64_t cc = clamp_inf(c); return (Interval){ cc, cc, false }; }
Interval iv_range(int64_t lo, int64_t hi) {
    if (lo > hi) return iv_bot();
    return (Interval){ clamp_inf(lo), clamp_inf(hi), false };
}

Interval iv_join(Interval a, Interval b) {
    if (a.is_bot) return b;
    if (b.is_bot) return a;
    return (Interval){ i64_min(a.lo, b.lo), i64_max(a.hi, b.hi), false };
}

Interval iv_meet(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    int64_t lo = i64_max(a.lo, b.lo);
    int64_t hi = i64_min(a.hi, b.hi);
    if (lo > hi) return iv_bot();
    return (Interval){ lo, hi, false };
}

Interval iv_widen(Interval old_v, Interval new_v, const int64_t *thresholds, int n_thresh) {
    if (old_v.is_bot) return new_v;
    if (new_v.is_bot) return old_v;
    int64_t lo = old_v.lo;
    if (new_v.lo < old_v.lo) {
        lo = IV_NEG_INF;
        for (int i = n_thresh - 1; i >= 0; i--) {
            if (thresholds[i] <= new_v.lo) {
                lo = thresholds[i];
                break;
            }
        }
    }
    int64_t hi = old_v.hi;
    if (new_v.hi > old_v.hi) {
        hi = IV_POS_INF;
        for (int i = 0; i < n_thresh; i++) {
            if (thresholds[i] >= new_v.hi) {
                hi = thresholds[i];
                break;
            }
        }
    }
    return (Interval){ lo, hi, false };
}

Interval iv_narrow(Interval old_v, Interval new_v) {
    if (old_v.is_bot || new_v.is_bot) return iv_bot();
    int64_t lo = (old_v.lo <= IV_NEG_INF) ? new_v.lo : i64_max(old_v.lo, new_v.lo);
    int64_t hi = (old_v.hi >= IV_POS_INF) ? new_v.hi : i64_min(old_v.hi, new_v.hi);
    if (lo > hi) return old_v;
    return (Interval){ lo, hi, false };
}

Interval iv_add(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    int64_t lo = (a.lo <= IV_NEG_INF || b.lo <= IV_NEG_INF) ? IV_NEG_INF : clamp_inf(a.lo + b.lo);
    int64_t hi = (a.hi >= IV_POS_INF || b.hi >= IV_POS_INF) ? IV_POS_INF : clamp_inf(a.hi + b.hi);
    return (Interval){ lo, hi, false };
}

Interval iv_sub(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    int64_t lo = (a.lo <= IV_NEG_INF || b.hi >= IV_POS_INF) ? IV_NEG_INF : clamp_inf(a.lo - b.hi);
    int64_t hi = (a.hi >= IV_POS_INF || b.lo <= IV_NEG_INF) ? IV_POS_INF : clamp_inf(a.hi - b.lo);
    return (Interval){ lo, hi, false };
}

Interval iv_mul(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    if (a.lo <= IV_NEG_INF || a.hi >= IV_POS_INF || b.lo <= IV_NEG_INF || b.hi >= IV_POS_INF) {
        if ((a.lo == 0 && a.hi == 0) || (b.lo == 0 && b.hi == 0)) return iv_const(0);
        if (a.lo >= 0 && b.lo >= 0) return (Interval){ 0, IV_POS_INF, false };
        return iv_top();
    }
    int64_t p0 = a.lo * b.lo;
    int64_t p1 = a.lo * b.hi;
    int64_t p2 = a.hi * b.lo;
    int64_t p3 = a.hi * b.hi;
    int64_t lo = i64_min(i64_min(p0, p1), i64_min(p2, p3));
    int64_t hi = i64_max(i64_max(p0, p1), i64_max(p2, p3));
    return (Interval){ clamp_inf(lo), clamp_inf(hi), false };
}

Interval iv_and(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    if (b.lo == b.hi && b.lo >= 0) {
        if (a.lo == a.hi) return iv_const(a.lo & b.lo);
        /* For non-negative mask m, result is always in [0, m] */
        int64_t hi = b.lo;
        if (a.lo >= 0 && a.hi < hi) hi = a.hi;
        return (Interval){ 0, clamp_inf(hi), false };
    }
    if (a.lo >= 0 && b.lo >= 0) {
        return (Interval){ 0, i64_min(a.hi, b.hi), false };
    }
    return iv_top();
}

Interval iv_shl(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    if (b.lo == b.hi && b.lo >= 0 && b.lo < 20) {
        int64_t factor = 1LL << b.lo;
        return iv_mul(a, iv_const(factor));
    }
    return iv_top();
}

Interval iv_shr(Interval a, Interval b) {
    if (a.is_bot || b.is_bot) return iv_bot();
    if (b.lo == b.hi && b.lo >= 0 && b.lo < 31) {
        int64_t lo = (a.lo <= IV_NEG_INF) ? IV_NEG_INF : (a.lo >> b.lo);
        int64_t hi = (a.hi >= IV_POS_INF) ? IV_POS_INF : (a.hi >> b.lo);
        return (Interval){ lo, hi, false };
    }
    return iv_top();
}

Congruence cg_bot(void) { return (Congruence){ 0, 0, true }; }
Congruence cg_top(void) { return (Congruence){ 1, 0, false }; }
Congruence cg_const(int64_t c) { return (Congruence){ 0, c, false }; }

Congruence cg_make(uint64_t mod, int64_t rem) {
    if (mod == 0) return (Congruence){ 0, rem, false };
    return (Congruence){ mod, mod_norm(rem, mod), false };
}

Congruence cg_join(Congruence a, Congruence b) {
    if (a.is_bot) return b;
    if (b.is_bot) return a;
    int64_t diff = a.rem - b.rem;
    uint64_t adiff = (diff < 0) ? (uint64_t)(-diff) : (uint64_t)diff;
    uint64_t g = u64_gcd(u64_gcd(a.mod, b.mod), adiff);
    return cg_make(g, a.rem);
}

Congruence cg_meet(Congruence a, Congruence b) {
    if (a.is_bot || b.is_bot) return cg_bot();
    if (a.mod == 0 && b.mod == 0) {
        return (a.rem == b.rem) ? a : cg_bot();
    }
    if (a.mod == 0) {
        return (mod_norm(a.rem, b.mod) == b.rem) ? a : cg_bot();
    }
    if (b.mod == 0) {
        return (mod_norm(b.rem, a.mod) == a.rem) ? b : cg_bot();
    }
    int64_t x = 0, y = 0;
    int64_t g = egcd((int64_t)a.mod, (int64_t)b.mod, &x, &y);
    int64_t diff = b.rem - a.rem;
    if (diff % g != 0) return cg_bot();
    uint64_t lcm = (a.mod / (uint64_t)g) * b.mod;
    if (lcm > 1000000000ULL) lcm = (uint64_t)g; /* overflow guard */
    int64_t k = (diff / g) * x;
    int64_t rem = mod_norm(a.rem + (int64_t)a.mod * k, lcm);
    return cg_make(lcm, rem);
}

Congruence cg_add(Congruence a, Congruence b) {
    if (a.is_bot || b.is_bot) return cg_bot();
    return cg_make(u64_gcd(a.mod, b.mod), a.rem + b.rem);
}

Congruence cg_sub(Congruence a, Congruence b) {
    if (a.is_bot || b.is_bot) return cg_bot();
    return cg_make(u64_gcd(a.mod, b.mod), a.rem - b.rem);
}

Congruence cg_mul(Congruence a, Congruence b) {
    if (a.is_bot || b.is_bot) return cg_bot();
    if (a.mod == 0 && b.mod == 0) return cg_const(a.rem * b.rem);
    uint64_t ar = (uint64_t)(a.rem < 0 ? -a.rem : a.rem);
    uint64_t br = (uint64_t)(b.rem < 0 ? -b.rem : b.rem);
    uint64_t m = u64_gcd(u64_gcd(a.mod * b.mod, a.mod * br), b.mod * ar);
    return cg_make(m, a.rem * b.rem);
}

Congruence cg_and(Congruence a, Congruence b) {
    if (a.is_bot || b.is_bot) return cg_bot();
    if (a.mod == 0 && b.mod == 0) return cg_const(a.rem & b.rem);
    if (b.mod == 0 && b.rem >= 0) {
        uint64_t mask = (uint64_t)b.rem;
        /* Trailing zero bits of mask force mod >= 2^tz; preserved low bits yield exact congruence */
        uint64_t low_pow2 = 1;
        while ((mask & low_pow2) == 0 && low_pow2 < (1ULL << 20)) low_pow2 <<= 1;
        uint64_t g = u64_gcd(a.mod, low_pow2);
        if (g > 1) return cg_make(g, a.rem & b.rem);
    }
    return cg_top();
}

Congruence cg_shl(Congruence a, Congruence b) {
    if (a.is_bot || b.is_bot) return cg_bot();
    if (b.mod == 0 && b.rem >= 0 && b.rem < 20) {
        return cg_mul(a, cg_const(1LL << b.rem));
    }
    return cg_top();
}

AbsVal av_bot(void) { return (AbsVal){ iv_bot(), cg_bot() }; }
AbsVal av_top(void) { return (AbsVal){ iv_top(), cg_top() }; }
AbsVal av_const(int64_t c) { return (AbsVal){ iv_const(c), cg_const(c) }; }

/* Granger's reduced product: tightens interval endpoints to valid congruence residues */
AbsVal av_reduce(AbsVal v) {
    if (v.iv.is_bot || v.cg.is_bot) return av_bot();
    if (v.cg.mod == 0) {
        if (v.cg.rem < v.iv.lo || v.cg.rem > v.iv.hi) return av_bot();
        v.iv = iv_const(v.cg.rem);
        return v;
    }
    if (v.iv.lo == v.iv.hi) {
        if (mod_norm(v.iv.lo, v.cg.mod) != v.cg.rem) return av_bot();
        v.cg = cg_const(v.iv.lo);
        return v;
    }
    if (v.cg.mod > 1) {
        int64_t m = (int64_t)v.cg.mod;
        if (v.iv.lo > IV_NEG_INF) {
            int64_t r = mod_norm(v.iv.lo, v.cg.mod);
            int64_t delta = v.cg.rem - r;
            if (delta < 0) delta += m;
            v.iv.lo = clamp_inf(v.iv.lo + delta);
        }
        if (v.iv.hi < IV_POS_INF) {
            int64_t r = mod_norm(v.iv.hi, v.cg.mod);
            int64_t delta = r - v.cg.rem;
            if (delta < 0) delta += m;
            v.iv.hi = clamp_inf(v.iv.hi - delta);
        }
        if (v.iv.lo > v.iv.hi) return av_bot();
        if (v.iv.lo == v.iv.hi) v.cg = cg_const(v.iv.lo);
    }
    return v;
}

AbsVal av_join(AbsVal a, AbsVal b) {
    return av_reduce((AbsVal){ iv_join(a.iv, b.iv), cg_join(a.cg, b.cg) });
}

AbsVal av_meet(AbsVal a, AbsVal b) {
    return av_reduce((AbsVal){ iv_meet(a.iv, b.iv), cg_meet(a.cg, b.cg) });
}

AbsVal av_widen(AbsVal old_v, AbsVal new_v, const int64_t *thresholds, int n_thresh) {
    Interval iv = iv_widen(old_v.iv, new_v.iv, thresholds, n_thresh);
    Congruence cg = cg_join(old_v.cg, new_v.cg);
    return av_reduce((AbsVal){ iv, cg });
}

AbsVal av_narrow(AbsVal old_v, AbsVal new_v) {
    Interval iv = iv_narrow(old_v.iv, new_v.iv);
    Congruence cg = cg_meet(old_v.cg, new_v.cg);
    if (cg.is_bot) cg = new_v.cg;
    return av_reduce((AbsVal){ iv, cg });
}

bool av_equal(AbsVal a, AbsVal b) {
    if (a.iv.is_bot != b.iv.is_bot) return false;
    if (a.iv.is_bot) return true;
    return a.iv.lo == b.iv.lo && a.iv.hi == b.iv.hi &&
           a.cg.mod == b.cg.mod && a.cg.rem == b.cg.rem;
}

__attribute__((noinline))
RefinedPair av_refine_cmp(AbsVal lhs, AbsVal rhs, CmpKind cmp) {
    RefinedPair out = { lhs, lhs };
    if (lhs.iv.is_bot || rhs.iv.is_bot) {
        out.true_lhs = av_bot();
        out.false_lhs = av_bot();
        return out;
    }

    Interval t_iv = lhs.iv;
    Interval f_iv = lhs.iv;
    Congruence t_cg = lhs.cg;
    Congruence f_cg = lhs.cg;

    switch (cmp) {
        case CMP_LT:
            t_iv = iv_meet(t_iv, iv_range(IV_NEG_INF, rhs.iv.hi - 1));
            f_iv = iv_meet(f_iv, iv_range(rhs.iv.lo, IV_POS_INF));
            break;
        case CMP_LE:
            t_iv = iv_meet(t_iv, iv_range(IV_NEG_INF, rhs.iv.hi));
            f_iv = iv_meet(f_iv, iv_range(rhs.iv.lo + 1, IV_POS_INF));
            break;
        case CMP_GT:
            t_iv = iv_meet(t_iv, iv_range(rhs.iv.lo + 1, IV_POS_INF));
            f_iv = iv_meet(f_iv, iv_range(IV_NEG_INF, rhs.iv.hi));
            break;
        case CMP_GE:
            t_iv = iv_meet(t_iv, iv_range(rhs.iv.lo, IV_POS_INF));
            f_iv = iv_meet(f_iv, iv_range(IV_NEG_INF, rhs.iv.hi - 1));
            break;
        case CMP_EQ:
            t_iv = iv_meet(t_iv, rhs.iv);
            t_cg = cg_meet(t_cg, rhs.cg);
            if (rhs.iv.lo == rhs.iv.hi) {
                if (f_iv.lo == rhs.iv.lo) f_iv.lo++;
                if (f_iv.hi == rhs.iv.hi) f_iv.hi--;
                if (f_iv.lo > f_iv.hi) f_iv = iv_bot();
            }
            break;
        case CMP_NE:
            f_iv = iv_meet(f_iv, rhs.iv);
            f_cg = cg_meet(f_cg, rhs.cg);
            if (rhs.iv.lo == rhs.iv.hi) {
                if (t_iv.lo == rhs.iv.lo) t_iv.lo++;
                if (t_iv.hi == rhs.iv.hi) t_iv.hi--;
                if (t_iv.lo > t_iv.hi) t_iv = iv_bot();
            }
            break;
    }

    out.true_lhs = av_reduce((AbsVal){ t_iv, t_cg });
    out.false_lhs = av_reduce((AbsVal){ f_iv, f_cg });
    return out;
}

AbsVal av_refine_bitmask_eq(AbsVal lhs, uint64_t mask, int64_t rem, bool taken) {
    if (lhs.iv.is_bot || !taken) return lhs;
    /* If (x & (2^k - 1)) == rem, refine congruence with mod 2^k = rem */
    if ((mask & (mask + 1)) == 0 && mask > 0) {
        Congruence mc = cg_make(mask + 1, rem);
        return av_reduce((AbsVal){ lhs.iv, cg_meet(lhs.cg, mc) });
    }
    return lhs;
}
