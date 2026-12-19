module ntt;

import params;

alias Int4 = int[<4>];
alias Long2 = long[<2>];

struct Poly {
    int[256] coeffs;
}

struct PolyVecL {
    Poly[5] vec;
}

struct PolyVecK {
    Poly[6] vec;
}

// Exact FIPS 204 ML-DSA NTT zetas in Montgomery domain (zeta = 1753, R = 2^32 mod 8380417)
const int[256] ZETAS = {
    0, 25847, -2608894, -518909, 237124, -777960, -876248, 466468,
    1826347, 2353451, -359251, -2091905, 3119733, -2884855, 3111497, 2680103,
    2725464, 1024112, -1079900, 3585928, -549488, -1119584, 2619752, -2108549,
    -2118186, -3859737, -1399561, -3277672, 1757237, -19422, 4010497, 280005,
    2706023, 95776, 3077325, 3530437, -1661693, -3592148, -2537516, 3915439,
    -3861115, -3043716, 3574422, -2867647, 3539968, -300467, 2348700, -539299,
    -1699267, -1643818, 3505694, -3821735, 3507263, -2140649, -1600420, 3699596,
    811944, 531354, 954230, 3881043, 3900724, -2556880, 2071892, -2797779,
    -3930395, -1528703, -3677745, -3041255, -1452451, 3475950, 2176455, -1585221,
    -1257611, 1939314, -4083598, -1000202, -3190144, -3157330, -3632928, 126922,
    3412210, -983419, 2147896, 2715295, -2967645, -3693493, -411027, -2477047,
    -671102, -1228525, -22981, -1308169, -381987, 1349076, 1852771, -1430430,
    -3343383, 264944, 508951, 3097992, 44288, -1100098, 904516, 3958618,
    -3724342, -8578, 1653064, -3249728, 2389356, -210977, 759969, -1316856,
    189548, -3553272, 3159746, -1851402, -2409325, -177440, 1315589, 1341330,
    1285669, -1584928, -812732, -1439742, -3019102, -3881060, -3628969, 3839961,
    2091667, 3407706, 2316500, 3817976, -3342478, 2244091, -2446433, -3562462,
    266997, 2434439, -1235728, 3513181, -3520352, -3759364, -1197226, -3193378,
    900702, 1859098, 909542, 819034, 495491, -1613174, -43260, -522500,
    -655327, -3122442, 2031748, 3207046, -3556995, -525098, -768622, -3595838,
    342297, 286988, -2437823, 4108315, 3437287, -3342277, 1735879, 203044,
    2842341, 2691481, -2590150, 1265009, 4055324, 1247620, 2486353, 1595974,
    -3767016, 1250494, 2635921, -3548272, -2994039, 1869119, 1903435, -1050970,
    -1333058, 1237275, -3318210, -1430225, -451100, 1312455, 3306115, -1962642,
    -1279661, 1917081, -2546312, -1374803, 1500165, 777191, 2235880, 3406031,
    -542412, -2831860, -1671176, -1846953, -2584293, -3724270, 594136, -3776993,
    -2013608, 2432395, 2454455, -164721, 1957272, 3369112, 185531, -1207385,
    -3183426, 162844, 1616392, 3014001, 810149, 1652634, -3694233, -1799107,
    -3038916, 3523897, 3866901, 269760, 2213111, -975884, 1717735, 472078,
    -426683, 1723600, -1803090, 1910376, -1667432, -1104333, -260646, -3833893,
    -2939036, -2235985, -420899, -2286327, 183443, -976891, 1612842, -3545687,
    -554416, 3919660, -48306, -1362209, 3937738, 1400424, -846154, 1976782
};

// SIMD128 2-lane Montgomery multiply: (a0*z, a1*z) * R^-1 mod Q
fn Long2 montmul_2x(Long2 a, Long2 z) @inline {
    Long2 prod = a * z;
    Long2 qinv = { (long)params::QINV, (long)params::QINV };
    Long2 qvec = { (long)params::Q, (long)params::Q };
    // Extract low 32 bits signed: ((int)prod) * QINV -> low 32 bits signed
    int t0 = (int)((uint)(ulong)prod[0] * (uint)params::QINV);
    int t1 = (int)((uint)(ulong)prod[1] * (uint)params::QINV);
    Long2 t = { (long)t0, (long)t1 };
    return (prod - t * qvec) >> 32;
}

// SIMD128 4-lane Montgomery multiply by broadcast scalar zeta
fn Int4 montmul_4x_scalar(Int4 b, int zeta) @inline {
    Long2 z2 = { (long)zeta, (long)zeta };
    Long2 lo = montmul_2x({ (long)b[0], (long)b[1] }, z2);
    Long2 hi = montmul_2x({ (long)b[2], (long)b[3] }, z2);
    return { (int)lo[0], (int)lo[1], (int)hi[0], (int)hi[1] };
}

// SIMD128 4-lane Montgomery pointwise multiply
fn Int4 montmul_4x_vec(Int4 a, Int4 b) @inline {
    Long2 lo = montmul_2x({ (long)a[0], (long)a[1] }, { (long)b[0], (long)b[1] });
    Long2 hi = montmul_2x({ (long)a[2], (long)a[3] }, { (long)b[2], (long)b[3] });
    return { (int)lo[0], (int)lo[1], (int)hi[0], (int)hi[1] };
}

// Forward NTT (Cooley-Tukey) with SIMD128 vectorized upper stages (len >= 4)
fn void poly_ntt(Poly* a) {
    uint k = 0;
    // Stages len = 128, 64, 32, 16, 8, 4: vectorized 4-wide using Int4 SIMD128!
    for (uint len = 128; len >= 4; len >>= 1) {
        for (uint start = 0; start < 256; start += 2 * len) {
            k++;
            int zeta = ZETAS[k];
            for (uint j = start; j < start + len; j += 4) {
                Int4 u = { a.coeffs[j], a.coeffs[j + 1], a.coeffs[j + 2], a.coeffs[j + 3] };
                Int4 v = { a.coeffs[j + len], a.coeffs[j + len + 1], a.coeffs[j + len + 2], a.coeffs[j + len + 3] };
                Int4 t = montmul_4x_scalar(v, zeta);
                Int4 r_hi = u - t;
                Int4 r_lo = u + t;
                a.coeffs[j]           = r_lo[0];
                a.coeffs[j + 1]       = r_lo[1];
                a.coeffs[j + 2]       = r_lo[2];
                a.coeffs[j + 3]       = r_lo[3];
                a.coeffs[j + len]     = r_hi[0];
                a.coeffs[j + len + 1] = r_hi[1];
                a.coeffs[j + len + 2] = r_hi[2];
                a.coeffs[j + len + 3] = r_hi[3];
            }
        }
    }
    // Stages len = 2 and len = 1
    for (uint len = 2; len >= 1; len >>= 1) {
        for (uint start = 0; start < 256; start += 2 * len) {
            k++;
            int zeta = ZETAS[k];
            for (uint j = start; j < start + len; j++) {
                int t = params::montgomery_reduce((long)zeta * (long)a.coeffs[j + len]);
                a.coeffs[j + len] = a.coeffs[j] - t;
                a.coeffs[j] = a.coeffs[j] + t;
            }
        }
    }
}

// Inverse NTT (Gentleman-Sande) to Montgomery domain with SIMD128
fn void poly_invntt_tomont(Poly* a) {
    const int F = 41978; // mont^2 / 256 mod Q
    uint k = 256;

    // Stages len = 1 and len = 2
    for (uint len = 1; len <= 2; len <<= 1) {
        for (uint start = 0; start < 256; start += 2 * len) {
            k--;
            int zeta = -ZETAS[k];
            for (uint j = start; j < start + len; j++) {
                int t = a.coeffs[j];
                a.coeffs[j] = t + a.coeffs[j + len];
                a.coeffs[j + len] = t - a.coeffs[j + len];
                a.coeffs[j + len] = params::montgomery_reduce((long)zeta * (long)a.coeffs[j + len]);
            }
        }
    }

    // Stages len = 4, 8, 16, 32, 64, 128: vectorized 4-wide using Int4 SIMD128!
    for (uint len = 4; len < 256; len <<= 1) {
        for (uint start = 0; start < 256; start += 2 * len) {
            k--;
            int zeta = -ZETAS[k];
            for (uint j = start; j < start + len; j += 4) {
                Int4 u = { a.coeffs[j], a.coeffs[j + 1], a.coeffs[j + 2], a.coeffs[j + 3] };
                Int4 v = { a.coeffs[j + len], a.coeffs[j + len + 1], a.coeffs[j + len + 2], a.coeffs[j + len + 3] };
                Int4 sum = u + v;
                Int4 diff = montmul_4x_scalar(u - v, zeta);
                a.coeffs[j]           = sum[0];
                a.coeffs[j + 1]       = sum[1];
                a.coeffs[j + 2]       = sum[2];
                a.coeffs[j + 3]       = sum[3];
                a.coeffs[j + len]     = diff[0];
                a.coeffs[j + len + 1] = diff[1];
                a.coeffs[j + len + 2] = diff[2];
                a.coeffs[j + len + 3] = diff[3];
            }
        }
    }

    // Final scaling by F = R^2 / 256 mod Q using SIMD128
    for (uint j = 0; j < 256; j += 4) {
        Int4 u = { a.coeffs[j], a.coeffs[j + 1], a.coeffs[j + 2], a.coeffs[j + 3] };
        Int4 s = montmul_4x_scalar(u, F);
        a.coeffs[j]     = s[0];
        a.coeffs[j + 1] = s[1];
        a.coeffs[j + 2] = s[2];
        a.coeffs[j + 3] = s[3];
    }
}

// SIMD128 polynomial reduction
fn void poly_reduce(Poly* a) {
    Int4 bias = { 1 << 22, 1 << 22, 1 << 22, 1 << 22 };
    Int4 qvec = { params::Q, params::Q, params::Q, params::Q };
    for (uint i = 0; i < 256; i += 4) {
        Int4 v = { a.coeffs[i], a.coeffs[i + 1], a.coeffs[i + 2], a.coeffs[i + 3] };
        Int4 t = (v + bias) >> 23;
        Int4 r = v - t * qvec;
        a.coeffs[i]     = r[0];
        a.coeffs[i + 1] = r[1];
        a.coeffs[i + 2] = r[2];
        a.coeffs[i + 3] = r[3];
    }
}

// SIMD128 conditional add Q
fn void poly_caddq(Poly* a) {
    Int4 qvec = { params::Q, params::Q, params::Q, params::Q };
    for (uint i = 0; i < 256; i += 4) {
        Int4 v = { a.coeffs[i], a.coeffs[i + 1], a.coeffs[i + 2], a.coeffs[i + 3] };
        Int4 r = v + ((v >> 31) & qvec);
        a.coeffs[i]     = r[0];
        a.coeffs[i + 1] = r[1];
        a.coeffs[i + 2] = r[2];
        a.coeffs[i + 3] = r[3];
    }
}

// SIMD128 polynomial addition: c = a + b
fn void poly_add(Poly* c, Poly* a, Poly* b) {
    for (uint i = 0; i < 256; i += 4) {
        Int4 va = { a.coeffs[i], a.coeffs[i + 1], a.coeffs[i + 2], a.coeffs[i + 3] };
        Int4 vb = { b.coeffs[i], b.coeffs[i + 1], b.coeffs[i + 2], b.coeffs[i + 3] };
        Int4 vc = va + vb;
        c.coeffs[i]     = vc[0];
        c.coeffs[i + 1] = vc[1];
        c.coeffs[i + 2] = vc[2];
        c.coeffs[i + 3] = vc[3];
    }
}

// SIMD128 polynomial subtraction: c = a - b
fn void poly_sub(Poly* c, Poly* a, Poly* b) {
    for (uint i = 0; i < 256; i += 4) {
        Int4 va = { a.coeffs[i], a.coeffs[i + 1], a.coeffs[i + 2], a.coeffs[i + 3] };
        Int4 vb = { b.coeffs[i], b.coeffs[i + 1], b.coeffs[i + 2], b.coeffs[i + 3] };
        Int4 vc = va - vb;
        c.coeffs[i]     = vc[0];
        c.coeffs[i + 1] = vc[1];
        c.coeffs[i + 2] = vc[2];
        c.coeffs[i + 3] = vc[3];
    }
}

// SIMD128 multiply polynomial by 2^D
fn void poly_shiftl(Poly* a) {
    for (uint i = 0; i < 256; i += 4) {
        Int4 v = { a.coeffs[i], a.coeffs[i + 1], a.coeffs[i + 2], a.coeffs[i + 3] };
        Int4 r = v << params::D;
        a.coeffs[i]     = r[0];
        a.coeffs[i + 1] = r[1];
        a.coeffs[i + 2] = r[2];
        a.coeffs[i + 3] = r[3];
    }
}

// SIMD128 pointwise Montgomery multiply: c = a * b * R^-1 mod Q
fn void poly_pointwise_montgomery(Poly* c, Poly* a, Poly* b) {
    for (uint i = 0; i < 256; i += 4) {
        Int4 va = { a.coeffs[i], a.coeffs[i + 1], a.coeffs[i + 2], a.coeffs[i + 3] };
        Int4 vb = { b.coeffs[i], b.coeffs[i + 1], b.coeffs[i + 2], b.coeffs[i + 3] };
        Int4 vc = montmul_4x_vec(va, vb);
        c.coeffs[i]     = vc[0];
        c.coeffs[i + 1] = vc[1];
        c.coeffs[i + 2] = vc[2];
        c.coeffs[i + 3] = vc[3];
    }
}

// Check infinity norm: returns 1 if any |a[i]| >= B, else 0
fn int poly_chknorm(Poly* a, int b) {
    if (b > (params::Q - 1) / 8) return 1;
    for (uint i = 0; i < 256; i++) {
        int t = a.coeffs[i] >> 31;
        t = a.coeffs[i] - (t & (2 * a.coeffs[i]));
        if (t >= b) return 1;
    }
    return 0;
}

fn void poly_power2round(Poly* a1, Poly* a0, Poly* a) {
    for (uint i = 0; i < 256; i++) {
        params::SplitPair sp = params::power2round(a.coeffs[i]);
        a1.coeffs[i] = sp.hi;
        a0.coeffs[i] = sp.lo;
    }
}

fn void poly_decompose(Poly* a1, Poly* a0, Poly* a) {
    for (uint i = 0; i < 256; i++) {
        params::SplitPair sp = params::decompose(a.coeffs[i]);
        a1.coeffs[i] = sp.hi;
        a0.coeffs[i] = sp.lo;
    }
}

fn uint poly_make_hint(Poly* h, Poly* a0, Poly* a1) {
    uint s = 0;
    for (uint i = 0; i < 256; i++) {
        uint bit = params::make_hint(a0.coeffs[i], a1.coeffs[i]);
        h.coeffs[i] = (int)bit;
        s += bit;
    }
    return s;
}

fn void poly_use_hint(Poly* b, Poly* a, Poly* h) {
    for (uint i = 0; i < 256; i++) {
        b.coeffs[i] = params::use_hint(a.coeffs[i], (uint)h.coeffs[i]);
    }
}

// PolyVecL helpers (L = 5)
fn void polyvecl_ntt(PolyVecL* v) {
    for (uint i = 0; i < params::L; i++) poly_ntt(&v.vec[i]);
}

fn void polyvecl_invntt_tomont(PolyVecL* v) {
    for (uint i = 0; i < params::L; i++) poly_invntt_tomont(&v.vec[i]);
}

fn void polyvecl_reduce(PolyVecL* v) {
    for (uint i = 0; i < params::L; i++) poly_reduce(&v.vec[i]);
}

fn void polyvecl_add(PolyVecL* w, PolyVecL* u, PolyVecL* v) {
    for (uint i = 0; i < params::L; i++) poly_add(&w.vec[i], &u.vec[i], &v.vec[i]);
}

fn void polyvecl_pointwise_poly_montgomery(PolyVecL* r, Poly* a, PolyVecL* v) {
    for (uint i = 0; i < params::L; i++) poly_pointwise_montgomery(&r.vec[i], a, &v.vec[i]);
}

fn void polyvecl_pointwise_acc_montgomery(Poly* w, PolyVecL* u, PolyVecL* v) {
    Poly t;
    poly_pointwise_montgomery(w, &u.vec[0], &v.vec[0]);
    for (uint i = 1; i < params::L; i++) {
        poly_pointwise_montgomery(&t, &u.vec[i], &v.vec[i]);
        poly_add(w, w, &t);
    }
}

fn int polyvecl_chknorm(PolyVecL* v, int bound) {
    for (uint i = 0; i < params::L; i++) {
        if (poly_chknorm(&v.vec[i], bound) != 0) return 1;
    }
    return 0;
}

// PolyVecK helpers (K = 6)
fn void polyveck_ntt(PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_ntt(&v.vec[i]);
}

fn void polyveck_invntt_tomont(PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_invntt_tomont(&v.vec[i]);
}

fn void polyveck_reduce(PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_reduce(&v.vec[i]);
}

fn void polyveck_caddq(PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_caddq(&v.vec[i]);
}

fn void polyveck_add(PolyVecK* w, PolyVecK* u, PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_add(&w.vec[i], &u.vec[i], &v.vec[i]);
}

fn void polyveck_sub(PolyVecK* w, PolyVecK* u, PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_sub(&w.vec[i], &u.vec[i], &v.vec[i]);
}

fn void polyveck_shiftl(PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_shiftl(&v.vec[i]);
}

fn void polyveck_pointwise_poly_montgomery(PolyVecK* r, Poly* a, PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_pointwise_montgomery(&r.vec[i], a, &v.vec[i]);
}

fn int polyveck_chknorm(PolyVecK* v, int bound) {
    for (uint i = 0; i < params::K; i++) {
        if (poly_chknorm(&v.vec[i], bound) != 0) return 1;
    }
    return 0;
}

fn void polyveck_power2round(PolyVecK* v1, PolyVecK* v0, PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_power2round(&v1.vec[i], &v0.vec[i], &v.vec[i]);
}

fn void polyveck_decompose(PolyVecK* v1, PolyVecK* v0, PolyVecK* v) {
    for (uint i = 0; i < params::K; i++) poly_decompose(&v1.vec[i], &v0.vec[i], &v.vec[i]);
}

fn uint polyveck_make_hint(PolyVecK* h, PolyVecK* v0, PolyVecK* v1) {
    uint s = 0;
    for (uint i = 0; i < params::K; i++) s += poly_make_hint(&h.vec[i], &v0.vec[i], &v1.vec[i]);
    return s;
}

fn void polyveck_use_hint(PolyVecK* w, PolyVecK* u, PolyVecK* h) {
    for (uint i = 0; i < params::K; i++) poly_use_hint(&w.vec[i], &u.vec[i], &h.vec[i]);
}

fn void polyvec_matrix_pointwise_montgomery(PolyVecK* t, PolyVecL* mat, PolyVecL* v) {
    for (uint i = 0; i < params::K; i++) {
        polyvecl_pointwise_acc_montgomery(&t.vec[i], &mat[i], v);
    }
}
