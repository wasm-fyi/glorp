module sampling;

import params;
import fips202;
import ntt;
import packing;

// Rejection sampling of uniform coefficients in [0, Q-1] from 3-byte chunks
fn uint rej_uniform(int* a, uint len, char* buf, uint buflen) {
    uint ctr = 0;
    uint pos = 0;
    while (ctr < len && pos + 3 <= buflen) {
        uint t = (uint)buf[pos++];
        t |= ((uint)(uint)buf[pos++]) << 8;
        t |= ((uint)(uint)buf[pos++]) << 16;
        t &= 0x7FFFFF;
        if (t < (uint)params::Q) {
            a[ctr++] = (int)t;
        }
    }
    return ctr;
}

fn void poly_uniform(ntt::Poly* a, char* seed, ushort nonce) {
    const uint NBLOCKS = 5; // 5 * 168 = 840 bytes (enough for almost all 256 samples)
    char[NBLOCKS * fips202::SHAKE128_RATE + 2] buf;
    fips202::KeccakState st;
    fips202::shake128_stream_init(&st, seed, nonce);
    fips202::shake128_squeezeblocks(&st, &buf[0], NBLOCKS);

    uint buflen = NBLOCKS * fips202::SHAKE128_RATE;
    uint ctr = rej_uniform(&a.coeffs[0], params::N, &buf[0], buflen);

    while (ctr < params::N) {
        uint off = buflen % 3;
        for (uint i = 0; i < off; i++) buf[i] = buf[buflen - off + i];
        fips202::shake128_squeezeblocks(&st, &buf[off], 1);
        buflen = fips202::SHAKE128_RATE + off;
        ctr += rej_uniform(&a.coeffs[ctr], params::N - ctr, &buf[0], buflen);
    }
}

// Expand 6x5 matrix A_hat in NTT domain from 32-byte seed rho
fn void polyvec_matrix_expand(ntt::PolyVecL* mat, char* rho) {
    for (uint i = 0; i < params::K; i++) {
        for (uint j = 0; j < params::L; j++) {
            ushort nonce = (ushort)((i << 8) + j);
            poly_uniform(&mat[i].vec[j], rho, nonce);
        }
    }
}

// Rejection sampling of coefficients in [-ETA, ETA] for ETA = 4
fn uint rej_eta(int* a, uint len, char* buf, uint buflen) {
    uint ctr = 0;
    uint pos = 0;
    while (ctr < len && pos < buflen) {
        uint b = (uint)buf[pos++];
        uint t0 = b & 0x0F;
        uint t1 = b >> 4;
        if (t0 < 9) {
            a[ctr++] = 4 - (int)t0;
        }
        if (t1 < 9 && ctr < len) {
            a[ctr++] = 4 - (int)t1;
        }
    }
    return ctr;
}

fn void poly_uniform_eta(ntt::Poly* a, char* seed, ushort nonce) {
    const uint NBLOCKS = 2; // 2 * 136 = 272 bytes
    char[NBLOCKS * fips202::SHAKE256_RATE] buf;
    fips202::KeccakState st;
    fips202::shake256_stream_init(&st, seed, nonce);
    fips202::shake256_squeezeblocks(&st, &buf[0], NBLOCKS);

    uint ctr = rej_eta(&a.coeffs[0], params::N, &buf[0], NBLOCKS * fips202::SHAKE256_RATE);
    while (ctr < params::N) {
        fips202::shake256_squeezeblocks(&st, &buf[0], 1);
        ctr += rej_eta(&a.coeffs[ctr], params::N - ctr, &buf[0], fips202::SHAKE256_RATE);
    }
}

fn void polyvecl_uniform_eta(ntt::PolyVecL* v, char* seed, ushort nonce) {
    for (uint i = 0; i < params::L; i++) {
        poly_uniform_eta(&v.vec[i], seed, (ushort)(nonce + i));
    }
}

fn void polyveck_uniform_eta(ntt::PolyVecK* v, char* seed, ushort nonce) {
    for (uint i = 0; i < params::K; i++) {
        poly_uniform_eta(&v.vec[i], seed, (ushort)(nonce + i));
    }
}

// Mask polynomial sampling for GAMMA1 = 2^19 (POLYZ_PACKEDBYTES = 640 bytes -> 5 blocks of 136)
fn void poly_uniform_gamma1(ntt::Poly* a, char* seed, ushort nonce) {
    const uint NBLOCKS = (params::POLYZ_PACKEDBYTES + fips202::SHAKE256_RATE - 1) / fips202::SHAKE256_RATE; // 5
    char[NBLOCKS * fips202::SHAKE256_RATE] buf;
    fips202::KeccakState st;
    fips202::shake256_stream_init(&st, seed, nonce);
    fips202::shake256_squeezeblocks(&st, &buf[0], NBLOCKS);
    packing::polyz_unpack(a, &buf[0]);
}

fn void polyvecl_uniform_gamma1(ntt::PolyVecL* v, char* seed, ushort nonce) {
    for (uint i = 0; i < params::L; i++) {
        poly_uniform_gamma1(&v.vec[i], seed, (ushort)(params::L * nonce + i));
    }
}

// FIPS 204 Algorithm 29: SampleInBall (challenge polynomial with TAU = 49 coeffs in {-1, +1})
fn void poly_challenge(ntt::Poly* c, char* seed) {
    char[fips202::SHAKE256_RATE] buf;
    fips202::KeccakState st;
    fips202::shake256_init(&st);
    fips202::shake256_absorb(&st, seed, params::CTILDEBYTES);
    fips202::shake256_finalize(&st);
    fips202::shake256_squeezeblocks(&st, &buf[0], 1);

    ulong signs = 0;
    for (uint i = 0; i < 8; i++) {
        signs |= ((ulong)(uint)buf[i]) << (8 * i);
    }
    uint pos = 8;

    for (uint i = 0; i < params::N; i++) c.coeffs[i] = 0;
    for (uint i = params::N - params::TAU; i < params::N; i++) {
        uint b;
        while (true) {
            if (pos >= fips202::SHAKE256_RATE) {
                fips202::shake256_squeezeblocks(&st, &buf[0], 1);
                pos = 0;
            }
            b = (uint)buf[pos++];
            if (b <= i) break;
        }
        c.coeffs[i] = c.coeffs[b];
        c.coeffs[b] = 1 - 2 * (int)(signs & 1);
        signs >>= 1;
    }
}
