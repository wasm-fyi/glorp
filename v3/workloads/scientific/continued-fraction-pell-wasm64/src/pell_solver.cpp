#include "pell_solver.hpp"

uint64_t isqrt_u64(uint64_t n) {
    if (n < 2) return n;
    uint64_t x = n;
    uint64_t y = (x + 1) >> 1;
    while (y < x) {
        x = y;
        y = (x + n / x) >> 1;
    }
    return x;
}

bool verify_pell_equation(uint64_t D, const MpInt& x, const MpInt& y, int64_t rhs) {
    MpInt lhs = x.sqr() - (MpInt(D) * y.sqr());
    MpInt target(rhs);
    return lhs.cmp(target) == 0;
}

PellSolution solve_pell_continued_fraction(uint64_t D) {
    uint64_t a0 = isqrt_u64(D);
    if (a0 * a0 == D) {
        return PellSolution{MpInt(1ULL), MpInt(0ULL), 0, false};
    }

    uint64_t m = 0;
    uint64_t d = 1;
    uint64_t a = a0;

    // Convergents (p_{k-1}, q_{k-1}) and (p_k, q_k)
    MpInt p_prev(1ULL);
    MpInt q_prev(0ULL);
    MpInt p_curr(a0);
    MpInt q_curr(1ULL);

    uint32_t period = 0;
    while (a != 2 * a0) {
        m = d * a - m;
        d = (D - m * m) / d;
        a = (a0 + m) / d;
        period++;

        MpInt a_mp(a);
        MpInt p_next = a_mp * p_curr + p_prev;
        MpInt q_next = a_mp * q_curr + q_prev;
        p_prev = static_cast<MpInt&&>(p_curr);
        q_prev = static_cast<MpInt&&>(q_curr);
        p_curr = static_cast<MpInt&&>(p_next);
        q_curr = static_cast<MpInt&&>(q_next);
    }

    // Convergent (p_prev, q_prev) corresponds to index L - 1:
    // satisfies x^2 - D y^2 = (-1)^L.
    if ((period & 1U) == 0U) {
        return PellSolution{p_prev, q_prev, period, false};
    }

    // Odd period: (p_prev, q_prev) solves x^2 - D y^2 = -1;
    // square via Brahmagupta composition for minimal positive x^2 - D y^2 = +1:
    // (x + y sqrt(D))^2 = (x^2 + D y^2) + (2 x y) sqrt(D)
    MpInt D_mp(D);
    MpInt x_pos = p_prev.sqr() + D_mp * q_prev.sqr();
    MpInt y_pos = MpInt(2ULL) * p_prev * q_prev;
    return PellSolution{x_pos, y_pos, period, true};
}

static uint64_t mod_inv_u64(uint64_t a, uint64_t mod) {
    int64_t t = 0, new_t = 1;
    int64_t r = static_cast<int64_t>(mod);
    int64_t new_r = static_cast<int64_t>(a % mod);
    while (new_r != 0) {
        int64_t q = r / new_r;
        int64_t tmp_t = t - q * new_t;
        t = new_t;
        new_t = tmp_t;
        int64_t tmp_r = r - q * new_r;
        r = new_r;
        new_r = tmp_r;
    }
    if (t < 0) t += static_cast<int64_t>(mod);
    return static_cast<uint64_t>(t);
}

static uint64_t mul_mod_u64(uint64_t a, uint64_t b, uint64_t mod) {
    uint64_t res = 0;
    a %= mod;
    while (b > 0) {
        if (b & 1ULL) {
            uint64_t rem = mod - res;
            res = (a >= rem) ? (a - rem) : (res + a);
        }
        b >>= 1;
        if (b > 0) {
            uint64_t rem = mod - a;
            a = (a >= rem) ? (a - rem) : (a + a);
        }
    }
    return res;
}

PellSolution solve_pell_chakravala(uint64_t D) {
    uint64_t a0 = isqrt_u64(D);
    if (a0 * a0 == D) {
        return PellSolution{MpInt(1ULL), MpInt(0ULL), 0, false};
    }

    // Pick initial (a, b=1, k = a^2 - D) minimizing |a^2 - D|
    uint64_t a_lo = a0;
    uint64_t a_hi = a0 + 1;
    uint64_t d_lo = D - a_lo * a_lo;
    uint64_t d_hi = a_hi * a_hi - D;

    uint64_t a_init = (d_hi < d_lo) ? a_hi : a_lo;
    int64_t k_init = (d_hi < d_lo) ? static_cast<int64_t>(d_hi) : -static_cast<int64_t>(d_lo);

    MpInt a(a_init);
    MpInt b(1ULL);
    int64_t k = k_init;
    MpInt D_mp(D);

    uint32_t steps = 0;
    while (k != 1) {
        uint64_t abs_k = static_cast<uint64_t>(k < 0 ? -k : k);
        MpInt abs_k_mp(abs_k);

        // Solve a + b * m == 0 (mod abs_k) => m0 = (-a * inv(b)) mod abs_k
        uint64_t a_mod = (a % abs_k_mp).mag_u64();
        uint64_t b_mod = (b % abs_k_mp).mag_u64();
        uint64_t inv_b = mod_inv_u64(b_mod, abs_k);
        uint64_t neg_a = (abs_k - a_mod) % abs_k;
        uint64_t m0 = mul_mod_u64(neg_a, inv_b, abs_k);

        // Choose m = m0 + t * abs_k minimizing |m^2 - D| around sqrt(D)
        uint64_t t = (a0 >= m0) ? ((a0 - m0) / abs_k) : 0;
        uint64_t m1 = m0 + t * abs_k;
        uint64_t m2 = m1 + abs_k;
        if (m1 == 0) m1 = m2;
        uint64_t m1_sq = m1 * m1;
        uint64_t m2_sq = m2 * m2;
        uint64_t diff1 = (m1_sq > D) ? (m1_sq - D) : (D - m1_sq);
        uint64_t diff2 = (m2_sq > D) ? (m2_sq - D) : (D - m2_sq);
        uint64_t m = (diff2 < diff1) ? m2 : m1;

        MpInt m_mp(m);
        MpInt a_next = (a * m_mp + D_mp * b) / abs_k_mp;
        MpInt b_next = (a + b * m_mp) / abs_k_mp;
        int64_t m2_minus_D = (m * m >= D)
                                 ? static_cast<int64_t>(m * m - D)
                                 : -static_cast<int64_t>(D - m * m);
        int64_t k_next = m2_minus_D / k;

        a = static_cast<MpInt&&>(a_next);
        b = static_cast<MpInt&&>(b_next);
        k = k_next;
        steps++;

        if (k == -1) {
            // Compose (a, b, -1) with itself to immediately reach k = +1
            MpInt a2 = a.sqr() + D_mp * b.sqr();
            MpInt b2 = MpInt(2ULL) * a * b;
            a = static_cast<MpInt&&>(a2);
            b = static_cast<MpInt&&>(b2);
            k = 1;
        }
    }

    return PellSolution{a, b, steps, false};
}
