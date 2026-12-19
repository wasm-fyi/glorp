module params;

// NIST FIPS 204 ML-DSA-65 (Dilithium3) parameters
const int N = 256;
const int Q = 8380417;
const int D = 13;
const int K = 6;
const int L = 5;
const int ETA = 4;
const int TAU = 49;
const int BETA = 196;          // TAU * ETA
const int GAMMA1 = 524288;     // 2^19
const int GAMMA2 = 261888;     // (Q - 1) / 32
const int OMEGA = 55;
const int CTILDEBYTES = 48;    // lambda / 4 = 192 / 4

const int SEEDBYTES = 32;
const int CRHBYTES = 64;
const int TRBYTES = 64;
const int RNDBYTES = 32;

const int POLYT1_PACKEDBYTES = 320;
const int POLYT0_PACKEDBYTES = 416;
const int POLYVECH_PACKEDBYTES = OMEGA + K; // 61
const int POLYZ_PACKEDBYTES = 640;
const int POLYW1_PACKEDBYTES = 128;
const int POLYETA_PACKEDBYTES = 128;

const int CRYPTO_PUBLICKEYBYTES = SEEDBYTES + K * POLYT1_PACKEDBYTES; // 1952
const int CRYPTO_SECRETKEYBYTES = 2 * SEEDBYTES + TRBYTES + L * POLYETA_PACKEDBYTES + K * POLYETA_PACKEDBYTES + K * POLYT0_PACKEDBYTES; // 4032
const int CRYPTO_BYTES = CTILDEBYTES + L * POLYZ_PACKEDBYTES + POLYVECH_PACKEDBYTES; // 3309

// Montgomery reduction constants for q = 8380417, R = 2^32
const int QINV = 58728449;     // q^(-1) mod 2^32
const int MONT = -4186625;     // 2^32 mod q

struct SplitPair {
    int hi;
    int lo;
}

// Montgomery reduction: for -2^31 * Q <= a <= 2^31 * Q, returns r = a * 2^-32 mod Q in (-Q, Q)
fn int montgomery_reduce(long a) @inline {
    int t = (int)((ulong)a * (ulong)(uint)QINV);
    long r = (a - (long)t * (long)Q) >> 32;
    return (int)r;
}

// Reduce a to [-6283008, 6283008] congruent to a mod Q
fn int reduce32(int a) @inline {
    int t = (a + (1 << 22)) >> 23;
    return a - t * Q;
}

// Add Q if input is negative
fn int caddq(int a) @inline {
    return a + ((a >> 31) & Q);
}

// Freeze a into [0, Q-1]
fn int freeze(int a) @inline {
    return caddq(reduce32(a));
}

// FIPS 204 Algorithm 35: Power2Round(r) -> (r1, r0) with r = r1 * 2^D + r0, -2^(D-1) < r0 <= 2^(D-1)
fn SplitPair power2round(int a) @noinline {
    int a1 = (a + (1 << (D - 1)) - 1) >> D;
    int a0 = a - (a1 << D);
    return { a1, a0 };
}

// FIPS 204 Algorithm 36: Decompose(r) for GAMMA2 = (Q-1)/32 = 261888 -> (r1, r0)
fn SplitPair decompose(int a) @noinline {
    int a1 = (a + 127) >> 7;
    a1 = (a1 * 1025 + (1 << 21)) >> 22;
    a1 &= 15;

    int a0 = a - a1 * 2 * GAMMA2;
    a0 -= (((Q - 1) / 2 - a0) >> 31) & Q;
    return { a1, a0 };
}

// FIPS 204 Algorithm 39: MakeHint
fn uint make_hint(int a0, int a1) @inline {
    if (a0 > GAMMA2 || a0 < -GAMMA2 || (a0 == -GAMMA2 && a1 != 0)) {
        return 1;
    }
    return 0;
}

// FIPS 204 Algorithm 40: UseHint
fn int use_hint(int a, uint hint) @inline {
    SplitPair d = decompose(a);
    int a1 = d.hi;
    int a0 = d.lo;
    if (hint == 0) {
        return a1;
    }
    if (a0 > 0) {
        return (a1 + 1) & 15;
    }
    return (a1 - 1) & 15;
}
