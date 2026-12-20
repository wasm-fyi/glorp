module main;

import arena;
import bigint;
import karatsuba;
import knuth_div;

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn BigInt random_bigint(uint n_limbs, ulong* rng) {
    uint* p = arena::alloc_limbs(n_limbs);
    for (uint i = 0; i < n_limbs; i++) {
        uint v = (uint)(splitmix64(rng) >> 32);
        if (i + 1 == n_limbs && v == 0) v = 1;
        p[i] = v;
    }
    return bigint::normalize(p, n_limbs, 1);
}

// Product-tree exact factorial: prod_{k=lo..hi} k using Karatsuba multiplication
fn BigInt product_range(uint lo, uint hi) {
    if (lo > hi) return bigint::from_u64(1);
    if (lo == hi) return bigint::from_u64((ulong)lo);
    if (hi - lo <= 8) {
        BigInt acc = bigint::from_u64((ulong)lo);
        for (uint k = lo + 1; k <= hi; k++) {
            acc = bigint::mul_u32(acc, k);
        }
        return acc;
    }
    uint mid = lo + ((hi - lo) >> 1);
    BigInt left = product_range(lo, mid);
    BigInt right = product_range(mid + 1, hi);
    return karatsuba::mul(left, right);
}

fn BigInt factorial(uint n) {
    return product_range(2, n);
}

fn BigInt binomial(uint n, uint k) {
    if (k > n) return bigint::zero();
    if (k == 0 || k == n) return bigint::from_u64(1);
    if (k > n - k) k = n - k;
    BigInt num = product_range(n - k + 1, n);
    BigInt den = factorial(k);
    DivResult dr = knuth_div::divmod(num, den);
    return dr.q;
}

fn ulong benchmark() @export("benchmark") {
    arena::reset();
    ulong h = 14695981039346656037;
    ulong rng = 0x517cc1b727220a95;

    // 1. Cross-check Karatsuba vs Schoolbook & Algebraic Identity (A+B)(A-B) == A^2 - B^2
    //    plus Knuth Algorithm D: N == Q * D + R with 0 <= R < D on 2048-bit..4096-bit integers
    uint[4] limb_sizes = { 32, 48, 64, 96 };
    for (uint s = 0; s < 4; s++) {
        uint nl = limb_sizes[s];
        BigInt a = random_bigint(nl, &rng);
        BigInt b = random_bigint(nl - 4, &rng);

        BigInt prod_sb = karatsuba::mul_schoolbook(a, b);
        BigInt prod_ka = karatsuba::mul(a, b);
        if (bigint::cmp(prod_sb, prod_ka) != 0) return 0xDEAD0001 | s;

        BigInt lhs = karatsuba::mul(bigint::add(a, b), bigint::sub(a, b));
        BigInt rhs = bigint::sub(karatsuba::sqr(a), karatsuba::sqr(b));
        if (bigint::cmp(lhs, rhs) != 0) return 0xDEAD0010 | s;

        // Divide 2*nl-limb product-like number by (nl-4)-limb b
        BigInt big_num = bigint::add(prod_ka, random_bigint(nl / 2, &rng));
        DivResult dr = knuth_div::divmod(big_num, b);
        if (bigint::cmp_abs(dr.r, b) >= 0) return 0xDEAD0020 | s;
        BigInt recon = bigint::add(karatsuba::mul(dr.q, b), dr.r);
        if (bigint::cmp(recon, big_num) != 0) return 0xDEAD0030 | s;

        h = bigint::hash_bigint(h, prod_ka);
        h = bigint::hash_bigint(h, dr.q);
        h = bigint::hash_bigint(h, dr.r);
    }

    // 2. Product-tree factorial 450! (3320+ bits) and exact division 450! / 250!
    BigInt f450 = factorial(450);
    BigInt f250 = factorial(250);
    BigInt f200 = factorial(200);
    BigInt c_450_200 = binomial(450, 200);
    DivResult dr_fact = knuth_div::divmod(f450, karatsuba::mul(f250, f200));
    if (dr_fact.r.len != 0 || bigint::cmp(dr_fact.q, c_450_200) != 0) {
        return 0xDEAD0040;
    }
    h = bigint::hash_bigint(h, f450);
    h = bigint::hash_bigint(h, c_450_200);

    // 3. Binomial sum identity: sum_{k=0}^{100} C(100, k) == 2^100
    BigInt bin_sum = bigint::zero();
    for (uint k = 0; k <= 100; k++) {
        BigInt c = binomial(100, k);
        bin_sum = bigint::add(bin_sum, c);
        if ((k & 7) == 0) h = bigint::hash_bigint(h, c);
    }
    BigInt pow2_100 = bigint::shl_bits(bigint::from_u64(1), 100);
    if (bigint::cmp(bin_sum, pow2_100) != 0) return 0xDEAD0050;

    // 4. 1024-bit modular exponentiation using Karatsuba + Knuth Division D
    BigInt mod_p = random_bigint(32, &rng);
    mod_p.limbs[0] |= 1;
    BigInt base_x = random_bigint(31, &rng);
    BigInt exp_e = random_bigint(8, &rng);
    BigInt pm = knuth_div::powmod(base_x, exp_e, mod_p);
    h = bigint::hash_bigint(h, pm);

    return h;
}
