#include "ntru_keygen.hpp"
#include "fft_simd.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace falcon {

// ============================================================================
// Negacyclic NTT mod q = 12289 (primitive 1024th root psi = 49)
// ============================================================================
static uint16_t g_ntt_gm[N];
static uint16_t g_ntt_igm[N];
static bool g_ntt_ready = false;

static uint32_t mod_pow(uint32_t base, uint32_t exp) {
    uint32_t res = 1;
    base %= Q;
    while (exp > 0) {
        if (exp & 1u) res = (res * base) % Q;
        base = (base * base) % Q;
        exp >>= 1;
    }
    return res;
}

static uint32_t bitrev9_ntt(uint32_t x) {
    uint32_t r = 0;
    for (int i = 0; i < LOGN; i++) {
        r = (r << 1) | (x & 1u);
        x >>= 1;
    }
    return r;
}

void ntt_init_tables() {
    if (FALCON_LIKELY(g_ntt_ready)) return;
    uint32_t psi_inv = mod_pow(PSI, Q - 2);
    for (uint32_t i = 0; i < static_cast<uint32_t>(N); i++) {
        uint32_t br = bitrev9_ntt(i);
        g_ntt_gm[i] = static_cast<uint16_t>(mod_pow(PSI, br));
        g_ntt_igm[i] = static_cast<uint16_t>(mod_pow(psi_inv, br));
    }
    g_ntt_ready = true;
}

void ntt_fwd(uint16_t *a) {
    ntt_init_tables();
    size_t t = N;
    for (size_t m = 1; m < N; m <<= 1) {
        size_t ht = t >> 1;
        for (size_t i = 0, j1 = 0; i < m; i++, j1 += t) {
            uint32_t s = g_ntt_gm[m + i];
            size_t j2 = j1 + ht;
            for (size_t j = j1; j < j2; j++) {
                uint32_t u = a[j];
                uint32_t v = (static_cast<uint32_t>(a[j + ht]) * s) % Q;
                uint32_t x = u + v;
                if (x >= Q) x -= Q;
                uint32_t y = (u >= v) ? (u - v) : (u + Q - v);
                a[j] = static_cast<uint16_t>(x);
                a[j + ht] = static_cast<uint16_t>(y);
            }
        }
        t = ht;
    }
}

void ntt_inv(uint16_t *a) {
    ntt_init_tables();
    size_t t = 1;
    for (size_t m = N; m > 1; m >>= 1) {
        size_t hm = m >> 1;
        size_t dt = t << 1;
        for (size_t i = 0, j1 = 0; i < hm; i++, j1 += dt) {
            uint32_t s = g_ntt_igm[hm + i];
            size_t j2 = j1 + t;
            for (size_t j = j1; j < j2; j++) {
                uint32_t u = a[j];
                uint32_t v = a[j + t];
                uint32_t x = u + v;
                if (x >= Q) x -= Q;
                uint32_t d = (u >= v) ? (u - v) : (u + Q - v);
                a[j] = static_cast<uint16_t>(x);
                a[j + t] = static_cast<uint16_t>((d * s) % Q);
            }
        }
        t = dt;
    }
    for (size_t i = 0; i < N; i++) {
        a[i] = static_cast<uint16_t>((static_cast<uint32_t>(a[i]) * INV_N) % Q);
    }
}

void poly_mul_ntt(uint16_t *dst, const uint16_t *a, const uint16_t *b) {
    uint16_t ta[N], tb[N];
    memcpy(ta, a, sizeof(ta));
    memcpy(tb, b, sizeof(tb));
    ntt_fwd(ta);
    ntt_fwd(tb);
    for (int i = 0; i < N; i++) {
        dst[i] = static_cast<uint16_t>((static_cast<uint32_t>(ta[i]) * tb[i]) % Q);
    }
    ntt_inv(dst);
}

bool poly_inv_ntt(uint16_t *inv_a, const uint16_t *a) {
    memcpy(inv_a, a, sizeof(uint16_t) * N);
    ntt_fwd(inv_a);
    for (int i = 0; i < N; i++) {
        if (FALCON_UNLIKELY(inv_a[i] == 0)) return false;
        inv_a[i] = static_cast<uint16_t>(mod_pow(inv_a[i], Q - 2));
    }
    ntt_inv(inv_a);
    return true;
}

bool verify_ntru_equation(const int8_t *f, const int8_t *g,
                          const int8_t *F, const int8_t *G) {
    for (int k = 0; k < N; k++) {
        int64_t sum = 0;
        for (int i = 0; i < N; i++) {
            int j = k - i;
            int64_t prod;
            if (j >= 0) {
                prod = static_cast<int64_t>(f[i]) * G[j] - static_cast<int64_t>(g[i]) * F[j];
            } else {
                prod = -(static_cast<int64_t>(f[i]) * G[j + N] - static_cast<int64_t>(g[i]) * F[j + N]);
            }
            sum += prod;
        }
        int64_t expected = (k == 0) ? static_cast<int64_t>(Q) : 0;
        if (FALCON_UNLIKELY(sum != expected)) return false;
    }
    return true;
}

// ============================================================================
// Multi-Precision Signed BigInt (sign-magnitude, 32-bit limbs, length-aware copy)
// ============================================================================
namespace {

static constexpr uint32_t MAX_LIMBS = 260; // 8320 bits (handles N=512 resultants & squares)

struct BigInt {
    int8_t neg;
    uint16_t len;
    uint32_t d[MAX_LIMBS];

    inline void zero() {
        neg = 0;
        len = 0;
    }

    inline void copy_from(const BigInt &src) {
        neg = src.neg;
        len = src.len;
        if (len > 0) memcpy(d, src.d, sizeof(uint32_t) * len);
    }

    inline void trim() {
        while (len > 0 && d[len - 1] == 0) len--;
        if (len == 0) neg = 0;
    }

    inline void set_i64(int64_t v) {
        if (v == 0) {
            zero();
            return;
        }
        uint64_t mag;
        if (v < 0) {
            neg = 1;
            mag = static_cast<uint64_t>(-(v + 1)) + 1ULL;
        } else {
            neg = 0;
            mag = static_cast<uint64_t>(v);
        }
        d[0] = static_cast<uint32_t>(mag & 0xffffffffULL);
        d[1] = static_cast<uint32_t>(mag >> 32);
        len = (d[1] != 0) ? 2 : 1;
    }

    inline bool is_zero() const { return len == 0; }

    inline int bit_length() const {
        if (len == 0) return 0;
        uint32_t top = d[len - 1];
        int bits = 32 - __builtin_clz(top);
        return (static_cast<int>(len) - 1) * 32 + bits;
    }

    double to_double_shifted(int shift) const {
        if (len == 0) return 0.0;
        int bl = bit_length();
        int top_shift = bl - 64;
        if (top_shift < 0) top_shift = 0;
        int limb_idx = top_shift >> 5;
        int bit_off = top_shift & 31;
        uint64_t val = 0;
        auto get_limb = [&](int idx) -> uint64_t {
            return (idx >= 0 && idx < static_cast<int>(len)) ? static_cast<uint64_t>(d[idx]) : 0ULL;
        };
        if (bit_off == 0) {
            val = get_limb(limb_idx) | (get_limb(limb_idx + 1) << 32);
        } else {
            uint64_t w0 = get_limb(limb_idx);
            uint64_t w1 = get_limb(limb_idx + 1);
            uint64_t w2 = get_limb(limb_idx + 2);
            val = (w0 >> bit_off) | (w1 << (32 - bit_off));
            val |= (w2 << (64 - bit_off));
        }
        double res = static_cast<double>(val);
        int exp_diff = top_shift - shift;
        while (exp_diff > 512) { res *= 1.3407807929942597e+154; exp_diff -= 512; }
        while (exp_diff < -512) { res *= 7.458340731200207e-155; exp_diff += 512; }
        if (exp_diff != 0) {
            uint64_t bits = static_cast<uint64_t>(1023 + exp_diff) << 52;
            double scale;
            memcpy(&scale, &bits, sizeof(scale));
            res *= scale;
        }
        return neg ? -res : res;
    }

    int64_t to_i64() const {
        if (len == 0) return 0;
        uint64_t mag = d[0];
        if (len >= 2) mag |= (static_cast<uint64_t>(d[1]) << 32);
        return neg ? -static_cast<int64_t>(mag) : static_cast<int64_t>(mag);
    }
};

static inline int bi_cmp_abs(const BigInt &a, const BigInt &b) {
    if (a.len != b.len) return (a.len < b.len) ? -1 : 1;
    for (int i = static_cast<int>(a.len) - 1; i >= 0; i--) {
        if (a.d[i] != b.d[i]) return (a.d[i] < b.d[i]) ? -1 : 1;
    }
    return 0;
}

static void bi_add_abs_inplace(BigInt &a, const BigInt &b) {
    uint16_t maxl = (a.len > b.len) ? a.len : b.len;
    uint64_t carry = 0;
    for (uint16_t i = 0; i < maxl; i++) {
        uint64_t av = (i < a.len) ? a.d[i] : 0ULL;
        uint64_t bv = (i < b.len) ? b.d[i] : 0ULL;
        uint64_t sum = av + bv + carry;
        a.d[i] = static_cast<uint32_t>(sum);
        carry = sum >> 32;
    }
    if (carry && maxl < MAX_LIMBS) {
        a.d[maxl++] = static_cast<uint32_t>(carry);
    }
    a.len = maxl;
    a.trim();
}

// Assumes |a| >= |b|
static void bi_sub_abs_inplace(BigInt &a, const BigInt &b) {
    int64_t borrow = 0;
    for (uint16_t i = 0; i < a.len; i++) {
        int64_t av = static_cast<int64_t>(a.d[i]);
        int64_t bv = (i < b.len) ? static_cast<int64_t>(b.d[i]) : 0;
        int64_t diff = av - bv - borrow;
        if (diff < 0) {
            diff += (1LL << 32);
            borrow = 1;
        } else {
            borrow = 0;
        }
        a.d[i] = static_cast<uint32_t>(diff);
    }
    a.trim();
}

// a = a + b (sign-aware, in-place)
static void bi_add_inplace(BigInt &a, const BigInt &b) {
    if (b.len == 0) return;
    if (a.len == 0) {
        a.copy_from(b);
        return;
    }
    if (a.neg == b.neg) {
        bi_add_abs_inplace(a, b);
    } else {
        int c = bi_cmp_abs(a, b);
        if (c == 0) {
            a.zero();
        } else if (c > 0) {
            bi_sub_abs_inplace(a, b);
        } else {
            // Compute b - a into a
            int64_t borrow = 0;
            uint16_t al = a.len;
            for (uint16_t i = 0; i < b.len; i++) {
                int64_t bv = static_cast<int64_t>(b.d[i]);
                int64_t av = (i < al) ? static_cast<int64_t>(a.d[i]) : 0;
                int64_t diff = bv - av - borrow;
                if (diff < 0) {
                    diff += (1LL << 32);
                    borrow = 1;
                } else {
                    borrow = 0;
                }
                a.d[i] = static_cast<uint32_t>(diff);
            }
            a.len = b.len;
            a.neg = b.neg;
            a.trim();
        }
    }
}

// a = a - b (in-place)
static void bi_sub_inplace(BigInt &a, const BigInt &b) {
    if (b.len == 0) return;
    if (a.len == 0) {
        a.copy_from(b);
        a.neg ^= 1;
        return;
    }
    if (a.neg != b.neg) {
        bi_add_abs_inplace(a, b);
    } else {
        int c = bi_cmp_abs(a, b);
        if (c == 0) {
            a.zero();
        } else if (c > 0) {
            bi_sub_abs_inplace(a, b);
        } else {
            int64_t borrow = 0;
            uint16_t al = a.len;
            for (uint16_t i = 0; i < b.len; i++) {
                int64_t bv = static_cast<int64_t>(b.d[i]);
                int64_t av = (i < al) ? static_cast<int64_t>(a.d[i]) : 0;
                int64_t diff = bv - av - borrow;
                if (diff < 0) {
                    diff += (1LL << 32);
                    borrow = 1;
                } else {
                    borrow = 0;
                }
                a.d[i] = static_cast<uint32_t>(diff);
            }
            a.len = b.len;
            a.neg = b.neg ^ 1;
            a.trim();
        }
    }
}

static void bi_mul(BigInt &dst, const BigInt &a, const BigInt &b) {
    if (a.len == 0 || b.len == 0) {
        dst.zero();
        return;
    }
    uint32_t out_len = static_cast<uint32_t>(a.len) + static_cast<uint32_t>(b.len);
    if (out_len > MAX_LIMBS) out_len = MAX_LIMBS;
    BigInt r;
    r.neg = a.neg ^ b.neg;
    r.len = static_cast<uint16_t>(out_len);
    memset(r.d, 0, sizeof(uint32_t) * out_len);
    for (uint16_t i = 0; i < a.len; i++) {
        uint64_t carry = 0;
        uint64_t ai = a.d[i];
        for (uint16_t j = 0; j < b.len && (i + j) < MAX_LIMBS; j++) {
            uint64_t prod = ai * b.d[j] + r.d[i + j] + carry;
            r.d[i + j] = static_cast<uint32_t>(prod);
            carry = prod >> 32;
        }
        uint32_t k = i + b.len;
        while (carry && k < MAX_LIMBS) {
            uint64_t sum = static_cast<uint64_t>(r.d[k]) + carry;
            r.d[k] = static_cast<uint32_t>(sum);
            carry = sum >> 32;
            k++;
        }
    }
    r.trim();
    dst.copy_from(r);
}

static void bi_shl(BigInt &a, int bits) {
    if (a.len == 0 || bits <= 0) return;
    int word_shift = bits >> 5;
    int bit_shift = bits & 31;
    uint32_t new_len = static_cast<uint32_t>(a.len) + word_shift + (bit_shift ? 1 : 0);
    if (new_len > MAX_LIMBS) new_len = MAX_LIMBS;
    for (int i = static_cast<int>(new_len) - 1; i >= 0; i--) {
        int src = i - word_shift;
        uint32_t hi = (src >= 0 && src < static_cast<int>(a.len)) ? a.d[src] : 0;
        if (bit_shift == 0) {
            a.d[i] = hi;
        } else {
            uint32_t lo = (src - 1 >= 0 && src - 1 < static_cast<int>(a.len)) ? a.d[src - 1] : 0;
            a.d[i] = (hi << bit_shift) | (lo >> (32 - bit_shift));
        }
    }
    a.len = static_cast<uint16_t>(new_len);
    a.trim();
}

static void bi_shr(BigInt &a, int bits) {
    if (a.len == 0 || bits <= 0) return;
    int word_shift = bits >> 5;
    int bit_shift = bits & 31;
    if (word_shift >= static_cast<int>(a.len)) {
        a.zero();
        return;
    }
    uint16_t new_len = static_cast<uint16_t>(a.len - word_shift);
    for (uint16_t i = 0; i < new_len; i++) {
        uint32_t lo = a.d[i + word_shift];
        if (bit_shift == 0) {
            a.d[i] = lo;
        } else {
            uint32_t hi = (i + word_shift + 1 < a.len) ? a.d[i + word_shift + 1] : 0;
            a.d[i] = (lo >> bit_shift) | (hi << (32 - bit_shift));
        }
    }
    a.len = new_len;
    a.trim();
}

static void bi_divmod_abs(BigInt &q, BigInt &r, const BigInt &a, const BigInt &b) {
    q.zero();
    r.copy_from(a);
    r.neg = 0;
    if (bi_cmp_abs(r, b) < 0) return;

    int b_bits = b.bit_length();
    int r_bits = r.bit_length();
    int shift = r_bits - b_bits;
    BigInt div;
    div.copy_from(b);
    div.neg = 0;
    bi_shl(div, shift);

    for (int s = shift; s >= 0; s--) {
        if (bi_cmp_abs(r, div) >= 0) {
            bi_sub_abs_inplace(r, div);
            int w = s >> 5;
            if (w < static_cast<int>(MAX_LIMBS)) {
                while (q.len <= static_cast<uint16_t>(w)) q.d[q.len++] = 0;
                q.d[w] |= (1u << (s & 31));
            }
        }
        bi_shr(div, 1);
    }
    q.trim();
    r.trim();
}

static bool bi_xgcd_unit(const BigInt &a_in, const BigInt &b_in, BigInt &u_out, BigInt &v_out) {
    BigInt r0, r1;
    r0.copy_from(a_in);
    r1.copy_from(b_in);
    int8_t sa = r0.neg, sb = r1.neg;
    r0.neg = 0;
    r1.neg = 0;

    BigInt s0, s1, t0, t1;
    s0.set_i64(1); s1.set_i64(0);
    t0.set_i64(0); t1.set_i64(1);

    BigInt q, rem, prod, tmp;
    while (!r1.is_zero()) {
        bi_divmod_abs(q, rem, r0, r1);
        r0.copy_from(r1);
        r1.copy_from(rem);

        bi_mul(prod, q, s1);
        tmp.copy_from(s0);
        bi_sub_inplace(tmp, prod);
        s0.copy_from(s1);
        s1.copy_from(tmp);

        bi_mul(prod, q, t1);
        tmp.copy_from(t0);
        bi_sub_inplace(tmp, prod);
        t0.copy_from(t1);
        t1.copy_from(tmp);
    }

    if (r0.len != 1 || r0.d[0] != 1) return false;

    u_out.copy_from(s0);
    if (sa && u_out.len) u_out.neg ^= 1;
    v_out.copy_from(t0);
    if (!sb && v_out.len) v_out.neg ^= 1;
    return true;
}

static void poly_mul_bi(BigInt *dst, const BigInt *a, const BigInt *b, int n) {
    for (int i = 0; i < n; i++) dst[i].zero();
    BigInt prod;
    for (int i = 0; i < n; i++) {
        if (a[i].is_zero()) continue;
        for (int j = 0; j < n; j++) {
            if (b[j].is_zero()) continue;
            bi_mul(prod, a[i], b[j]);
            int k = i + j;
            if (k < n) {
                bi_add_inplace(dst[k], prod);
            } else {
                bi_sub_inplace(dst[k - n], prod);
            }
        }
    }
}

static void poly_field_norm(BigInt *dst, const BigInt *a, int n, BigInt *scratch) {
    int hn = n >> 1;
    BigInt *ae = scratch;
    BigInt *ao = scratch + hn;
    BigInt *se = scratch + 2 * hn;
    BigInt *so = scratch + 3 * hn;

    for (int i = 0; i < hn; i++) {
        ae[i].copy_from(a[2 * i]);
        ao[i].copy_from(a[2 * i + 1]);
    }
    poly_mul_bi(se, ae, ae, hn);
    poly_mul_bi(so, ao, ao, hn);

    dst[0].copy_from(se[0]);
    bi_add_inplace(dst[0], so[hn - 1]);
    for (int i = 1; i < hn; i++) {
        dst[i].copy_from(se[i]);
        bi_sub_inplace(dst[i], so[i - 1]);
    }
}

static void babai_reduce(BigInt *F, BigInt *G, const BigInt *f, const BigInt *g, int logn) {
    int n = 1 << logn;
    if (n == 1) {
        // Scalar Babai reduction using scaled doubles
        int fg_bits = f[0].bit_length();
        if (g[0].bit_length() > fg_bits) fg_bits = g[0].bit_length();
        int fg_scale = (fg_bits > 48) ? (fg_bits - 48) : 0;
        double fd = f[0].to_double_shifted(fg_scale);
        double gd = g[0].to_double_shifted(fg_scale);
        double inv_d = 1.0 / (fd * fd + gd * gd);

        BigInt prod, kf;
        for (int iter = 0; iter < 128; iter++) {
            int FG_bits = F[0].bit_length();
            if (G[0].bit_length() > FG_bits) FG_bits = G[0].bit_length();
            int FG_scale = (FG_bits > 48) ? (FG_bits - 48) : 0;
            double Fd = F[0].to_double_shifted(FG_scale);
            double Gd = G[0].to_double_shifted(FG_scale);
            double kd = (Fd * fd + Gd * gd) * inv_d;
            int shift = FG_scale - fg_scale;
            if (shift < 0) {
                for (int s = 0; s < -shift; s++) kd *= 0.5;
                shift = 0;
            }
            int64_t kv = falcon_rint(kd);
            while (kv == 0 && shift > 0) {
                int step = (shift > 16) ? 16 : shift;
                kd *= static_cast<double>(1 << step);
                shift -= step;
                kv = falcon_rint(kd);
            }
            if (kv == 0) break;
            kf.set_i64(kv);
            bi_mul(prod, kf, f[0]);
            if (shift > 0) bi_shl(prod, shift);
            bi_sub_inplace(F[0], prod);
            bi_mul(prod, kf, g[0]);
            if (shift > 0) bi_shl(prod, shift);
            bi_sub_inplace(G[0], prod);
        }
        return;
    }

    int fg_max_bits = 0;
    for (int i = 0; i < n; i++) {
        int bf = f[i].bit_length(), bg = g[i].bit_length();
        if (bf > fg_max_bits) fg_max_bits = bf;
        if (bg > fg_max_bits) fg_max_bits = bg;
    }
    int fg_scale = (fg_max_bits > 48) ? (fg_max_bits - 48) : 0;

    double *ff = static_cast<double *>(glorp_malloc(sizeof(double) * n * 6));
    double *gg = ff + n;
    double *inv_n2 = gg + n;
    double *FF = inv_n2 + n;
    double *GG = FF + n;
    double *kt = GG + n;

    for (int i = 0; i < n; i++) {
        ff[i] = f[i].to_double_shifted(fg_scale);
        gg[i] = g[i].to_double_shifted(fg_scale);
    }
    fft(ff, logn);
    fft(gg, logn);
    poly_invnorm2_fft(inv_n2, ff, gg, logn);

    int64_t *k_int = static_cast<int64_t *>(glorp_malloc(sizeof(int64_t) * n));
    BigInt prod, kf;

    for (int iter = 0; iter < 64; iter++) {
        int FG_max_bits = 0;
        for (int i = 0; i < n; i++) {
            int bF = F[i].bit_length(), bG = G[i].bit_length();
            if (bF > FG_max_bits) FG_max_bits = bF;
            if (bG > FG_max_bits) FG_max_bits = bG;
        }
        int FG_scale = (FG_max_bits > 48) ? (FG_max_bits - 48) : 0;

        for (int i = 0; i < n; i++) {
            FF[i] = F[i].to_double_shifted(FG_scale);
            GG[i] = G[i].to_double_shifted(FG_scale);
        }
        fft(FF, logn);
        fft(GG, logn);

        poly_add_muladj_fft(kt, FF, GG, ff, gg, logn);
        size_t hn = static_cast<size_t>(n) >> 1;
        for (size_t i = 0; i < hn; i++) {
            kt[i] *= inv_n2[i];
            kt[i + hn] *= inv_n2[i];
        }
        ifft(kt, logn);

        int shift = FG_scale - fg_scale;
        if (shift < 0) {
            double scale = 1.0;
            for (int s = 0; s < -shift; s++) scale *= 0.5;
            for (int i = 0; i < n; i++) kt[i] *= scale;
            shift = 0;
        }

        bool nonzero = false;
        while (true) {
            nonzero = false;
            for (int i = 0; i < n; i++) {
                int64_t v = falcon_rint(kt[i]);
                k_int[i] = v;
                if (v != 0) nonzero = true;
            }
            if (nonzero || shift == 0) break;
            int step = (shift > 16) ? 16 : shift;
            double mul_up = static_cast<double>(1 << step);
            for (int i = 0; i < n; i++) kt[i] *= mul_up;
            shift -= step;
        }

        if (!nonzero) break;

        for (int i = 0; i < n; i++) {
            if (k_int[i] == 0) continue;
            kf.set_i64(k_int[i]);
            for (int j = 0; j < n; j++) {
                int idx = i + j;
                bool wrap = (idx >= n);
                if (wrap) idx -= n;

                if (!f[j].is_zero()) {
                    bi_mul(prod, kf, f[j]);
                    if (shift > 0) bi_shl(prod, shift);
                    if (wrap) bi_add_inplace(F[idx], prod);
                    else      bi_sub_inplace(F[idx], prod);
                }
                if (!g[j].is_zero()) {
                    bi_mul(prod, kf, g[j]);
                    if (shift > 0) bi_shl(prod, shift);
                    if (wrap) bi_add_inplace(G[idx], prod);
                    else      bi_sub_inplace(G[idx], prod);
                }
            }
        }
    }

    glorp_free(k_int);
    glorp_free(ff);
}

static bool ntru_solve_rec(BigInt *F, BigInt *G, const BigInt *f, const BigInt *g, int logn) {
    if (logn == 0) {
        BigInt u, v;
        if (!bi_xgcd_unit(f[0], g[0], u, v)) return false;
        BigInt q_bi;
        q_bi.set_i64(static_cast<int64_t>(Q));
        bi_mul(G[0], u, q_bi);
        bi_mul(F[0], v, q_bi);
        babai_reduce(F, G, f, g, 0);
        return true;
    }

    int n = 1 << logn;
    int hn = n >> 1;

    BigInt *fp = static_cast<BigInt *>(glorp_malloc(sizeof(BigInt) * hn * 4));
    BigInt *gp = fp + hn;
    BigInt *Fp = gp + hn;
    BigInt *Gp = Fp + hn;
    BigInt *scratch = static_cast<BigInt *>(glorp_malloc(sizeof(BigInt) * hn * 4));

    poly_field_norm(fp, f, n, scratch);
    poly_field_norm(gp, g, n, scratch);

    bool ok = ntru_solve_rec(Fp, Gp, fp, gp, logn - 1);
    if (!ok) {
        glorp_free(scratch);
        glorp_free(fp);
        return false;
    }

    BigInt *ge = scratch;
    BigInt *go = scratch + hn;
    BigInt *te = scratch + 2 * hn;
    BigInt *to = scratch + 3 * hn;

    for (int i = 0; i < hn; i++) {
        ge[i].copy_from(g[2 * i]);
        go[i].copy_from(g[2 * i + 1]);
    }
    poly_mul_bi(te, Fp, ge, hn);
    poly_mul_bi(to, Fp, go, hn);
    for (int i = 0; i < hn; i++) {
        F[2 * i].copy_from(te[i]);
        F[2 * i + 1].copy_from(to[i]);
        if (F[2 * i + 1].len) F[2 * i + 1].neg ^= 1;
    }

    for (int i = 0; i < hn; i++) {
        ge[i].copy_from(f[2 * i]);
        go[i].copy_from(f[2 * i + 1]);
    }
    poly_mul_bi(te, Gp, ge, hn);
    poly_mul_bi(to, Gp, go, hn);
    for (int i = 0; i < hn; i++) {
        G[2 * i].copy_from(te[i]);
        G[2 * i + 1].copy_from(to[i]);
        if (G[2 * i + 1].len) G[2 * i + 1].neg ^= 1;
    }

    glorp_free(scratch);
    glorp_free(fp);

    babai_reduce(F, G, f, g, logn);
    return true;
}

// Centered binomial with variance 16.0 (sigma_fg = 4.00, matching Falcon-512 1.17*sqrt(q/(2N)) = 4.05)
static int8_t sample_fg_coeff(Shake256Ctx *sc) {
    uint8_t buf[8];
    shake256_extract(sc, buf, 8);
    uint32_t a, b;
    memcpy(&a, buf, 4);
    memcpy(&b, buf + 4, 4);
    return static_cast<int8_t>(__builtin_popcount(a) - __builtin_popcount(b));
}

static bool check_gs_norm(const int8_t *f, const int8_t *g) {
    double norm1 = 0.0;
    for (int i = 0; i < N; i++) {
        double fi = static_cast<double>(f[i]);
        double gi = static_cast<double>(g[i]);
        norm1 += fi * fi + gi * gi;
    }
    if (norm1 > GS_NORM_BOUND_SQ) return false;

    double ff[N], gg[N], inv_n2[N];
    for (int i = 0; i < N; i++) {
        ff[i] = static_cast<double>(f[i]);
        gg[i] = static_cast<double>(g[i]);
    }
    fft(ff, LOGN);
    fft(gg, LOGN);
    poly_invnorm2_fft(inv_n2, ff, gg, LOGN);

    double sum_inv = 0.0;
    for (int i = 0; i < HN; i++) {
        sum_inv += inv_n2[i];
    }
    double norm2 = (static_cast<double>(Q) * static_cast<double>(Q) * sum_inv) / static_cast<double>(HN);
    return norm2 <= GS_NORM_BOUND_SQ;
}

} // anonymous namespace

bool falcon_keygen(SecretKey *sk, Shake256Ctx *seed_ctx) {
    fft_init_tables();
    ntt_init_tables();

    BigInt *bf = static_cast<BigInt *>(glorp_malloc(sizeof(BigInt) * N * 4));
    BigInt *bg = bf + N;
    BigInt *bF = bg + N;
    BigInt *bG = bF + N;

    for (int attempt = 0; attempt < 256; attempt++) {
        for (int i = 0; i < N; i++) sk->f[i] = sample_fg_coeff(seed_ctx);
        for (int i = 0; i < N; i++) sk->g[i] = sample_fg_coeff(seed_ctx);

        // Enforce odd parity of sum(f) or sum(g) so resultants aren't both even
        int parity_f = 0, parity_g = 0;
        for (int i = 0; i < N; i++) {
            parity_f ^= (sk->f[i] & 1);
            parity_g ^= (sk->g[i] & 1);
        }
        if (parity_f == 0 && parity_g == 0) continue;

        if (!check_gs_norm(sk->f, sk->g)) continue;

        uint16_t fq[N], gq[N], finv[N];
        for (int i = 0; i < N; i++) {
            int fv = sk->f[i];
            int gv = sk->g[i];
            fq[i] = static_cast<uint16_t>(fv < 0 ? fv + static_cast<int>(Q) : fv);
            gq[i] = static_cast<uint16_t>(gv < 0 ? gv + static_cast<int>(Q) : gv);
        }
        if (!poly_inv_ntt(finv, fq)) continue;

        for (int i = 0; i < N; i++) {
            bf[i].set_i64(sk->f[i]);
            bg[i].set_i64(sk->g[i]);
        }
        if (!ntru_solve_rec(bF, bG, bf, bg, LOGN)) continue;

        bool fits = true;
        for (int i = 0; i < N; i++) {
            if (bF[i].bit_length() > 7 || bG[i].bit_length() > 7) {
                fits = false;
                break;
            }
            int64_t Fv = bF[i].to_i64();
            int64_t Gv = bG[i].to_i64();
            if (Fv < -127 || Fv > 127 || Gv < -127 || Gv > 127) {
                fits = false;
                break;
            }
            sk->F[i] = static_cast<int8_t>(Fv);
            sk->G[i] = static_cast<int8_t>(Gv);
        }
        if (!fits) continue;

        if (!verify_ntru_equation(sk->f, sk->g, sk->F, sk->G)) continue;

        poly_mul_ntt(sk->h, gq, finv);

        glorp_free(bf);
        return true;
    }

    glorp_free(bf);
    return false;
}

} // namespace falcon
