module mldsa;

import params;
import fips202;
import ntt;
import packing;
import sampling;

// Reusable scratch workspace (zero dynamic allocation, 100% deterministic & idempotent)
struct MlDsaWorkspace {
    ntt::PolyVecL[params::K] mat;
    ntt::PolyVecL s1;
    ntt::PolyVecL s1hat;
    ntt::PolyVecL y;
    ntt::PolyVecL z;
    ntt::PolyVecK s2;
    ntt::PolyVecK t0;
    ntt::PolyVecK t1;
    ntt::PolyVecK w1;
    ntt::PolyVecK w0;
    ntt::PolyVecK h;
    ntt::Poly cp;
}

struct SignResult {
    uint sig_len;
    uint rejections;
}

// FIPS 204 ML-DSA-65 KeyGen_internal(xi)
fn void keygen_internal(MlDsaWorkspace* ws, char* pk, char* sk, char* xi) {
    char[2 * params::SEEDBYTES + params::CRHBYTES] seedbuf;
    char[params::TRBYTES] tr;
    char[params::SEEDBYTES + 2] ext_xi;

    for (uint i = 0; i < params::SEEDBYTES; i++) ext_xi[i] = xi[i];
    ext_xi[params::SEEDBYTES] = (char)params::K;
    ext_xi[params::SEEDBYTES + 1] = (char)params::L;

    fips202::shake256(&seedbuf[0], 2 * params::SEEDBYTES + params::CRHBYTES, &ext_xi[0], params::SEEDBYTES + 2);
    char* rho = &seedbuf[0];
    char* rhoprime = &seedbuf[params::SEEDBYTES];
    char* key = &seedbuf[params::SEEDBYTES + params::CRHBYTES];

    // Expand 6x5 matrix A_hat
    sampling::polyvec_matrix_expand(&ws.mat[0], rho);

    // Sample secret vectors s1 (L=5) and s2 (K=6)
    sampling::polyvecl_uniform_eta(&ws.s1, rhoprime, 0);
    sampling::polyveck_uniform_eta(&ws.s2, rhoprime, (ushort)params::L);

    // Compute t = A * s1 + s2
    ws.s1hat = ws.s1;
    ntt::polyvecl_ntt(&ws.s1hat);
    ntt::polyvec_matrix_pointwise_montgomery(&ws.t1, &ws.mat[0], &ws.s1hat);
    ntt::polyveck_reduce(&ws.t1);
    ntt::polyveck_invntt_tomont(&ws.t1);

    ntt::polyveck_add(&ws.t1, &ws.t1, &ws.s2);
    ntt::polyveck_caddq(&ws.t1);
    ntt::polyveck_power2round(&ws.t1, &ws.t0, &ws.t1);

    packing::pack_pk(pk, rho, &ws.t1);
    fips202::shake256(&tr[0], params::TRBYTES, pk, params::CRYPTO_PUBLICKEYBYTES);
    packing::pack_sk(sk, rho, &tr[0], key, &ws.t0, &ws.s1, &ws.s2);
}

// FIPS 204 ML-DSA-65 Sign_internal(sk, msg, rnd) with deterministic rejection sampling
fn SignResult sign_internal(MlDsaWorkspace* ws, char* sig, char* msg, uint msglen, char* rnd, char* sk) {
    char[params::SEEDBYTES] rho;
    char[params::TRBYTES] tr;
    char[params::SEEDBYTES] key;
    char[params::CRHBYTES] mu;
    char[params::CRHBYTES] rhoprime;
    char[params::K * params::POLYW1_PACKEDBYTES] w1_packed;
    fips202::KeccakState st;

    packing::unpack_sk(&rho[0], &tr[0], &key[0], &ws.t0, &ws.s1, &ws.s2, sk);

    // mu = SHAKE256(tr || msg, 64)
    fips202::shake256_init(&st);
    fips202::shake256_absorb(&st, &tr[0], params::TRBYTES);
    fips202::shake256_absorb(&st, msg, msglen);
    fips202::shake256_finalize(&st);
    fips202::shake256_squeeze(&st, &mu[0], params::CRHBYTES);

    // rhoprime = SHAKE256(key || rnd || mu, 64)
    fips202::shake256_init(&st);
    fips202::shake256_absorb(&st, &key[0], params::SEEDBYTES);
    fips202::shake256_absorb(&st, rnd, params::RNDBYTES);
    fips202::shake256_absorb(&st, &mu[0], params::CRHBYTES);
    fips202::shake256_finalize(&st);
    fips202::shake256_squeeze(&st, &rhoprime[0], params::CRHBYTES);

    // Precompute matrix A_hat and NTT of s1, s2, t0 (NTT cache across rejection loop)
    sampling::polyvec_matrix_expand(&ws.mat[0], &rho[0]);
    ntt::polyvecl_ntt(&ws.s1);
    ntt::polyveck_ntt(&ws.s2);
    ntt::polyveck_ntt(&ws.t0);

    ushort nonce = 0;
    uint rejections = 0;

    while (true) {
        // Sample mask vector y
        sampling::polyvecl_uniform_gamma1(&ws.y, &rhoprime[0], nonce);
        nonce++;

        // w = A * y
        ws.z = ws.y;
        ntt::polyvecl_ntt(&ws.z);
        ntt::polyvec_matrix_pointwise_montgomery(&ws.w1, &ws.mat[0], &ws.z);
        ntt::polyveck_reduce(&ws.w1);
        ntt::polyveck_invntt_tomont(&ws.w1);

        // Decompose w into (w1, w0)
        ntt::polyveck_caddq(&ws.w1);
        ntt::polyveck_decompose(&ws.w1, &ws.w0, &ws.w1);
        packing::polyveck_pack_w1(&w1_packed[0], &ws.w1);

        // c_tilde = SHAKE256(mu || w1_packed, 48)
        fips202::shake256_init(&st);
        fips202::shake256_absorb(&st, &mu[0], params::CRHBYTES);
        fips202::shake256_absorb(&st, &w1_packed[0], params::K * params::POLYW1_PACKEDBYTES);
        fips202::shake256_finalize(&st);
        fips202::shake256_squeeze(&st, sig, params::CTILDEBYTES);

        sampling::poly_challenge(&ws.cp, sig);
        ntt::poly_ntt(&ws.cp);

        // z = y + c * s1
        ntt::polyvecl_pointwise_poly_montgomery(&ws.z, &ws.cp, &ws.s1);
        ntt::polyvecl_invntt_tomont(&ws.z);
        ntt::polyvecl_add(&ws.z, &ws.z, &ws.y);
        ntt::polyvecl_reduce(&ws.z);
        if (ntt::polyvecl_chknorm(&ws.z, params::GAMMA1 - params::BETA) != 0) {
            rejections++;
            continue;
        }

        // r0 = w0 - c * s2; check ||r0||_inf < GAMMA2 - BETA
        ntt::polyveck_pointwise_poly_montgomery(&ws.h, &ws.cp, &ws.s2);
        ntt::polyveck_invntt_tomont(&ws.h);
        ntt::polyveck_sub(&ws.w0, &ws.w0, &ws.h);
        ntt::polyveck_reduce(&ws.w0);
        if (ntt::polyveck_chknorm(&ws.w0, params::GAMMA2 - params::BETA) != 0) {
            rejections++;
            continue;
        }

        // Compute hints for c * t0
        ntt::polyveck_pointwise_poly_montgomery(&ws.h, &ws.cp, &ws.t0);
        ntt::polyveck_invntt_tomont(&ws.h);
        ntt::polyveck_reduce(&ws.h);
        if (ntt::polyveck_chknorm(&ws.h, params::GAMMA2) != 0) {
            rejections++;
            continue;
        }

        ntt::polyveck_add(&ws.w0, &ws.w0, &ws.h);
        uint n_hints = ntt::polyveck_make_hint(&ws.h, &ws.w0, &ws.w1);
        if (n_hints > (uint)params::OMEGA) {
            rejections++;
            continue;
        }

        packing::pack_sig(sig, sig, &ws.z, &ws.h);
        return { params::CRYPTO_BYTES, rejections };
    }
}

// FIPS 204 ML-DSA-65 Verify_internal(pk, msg, sig): returns 0 if valid, non-zero if invalid
fn int verify_internal(MlDsaWorkspace* ws, char* sig, uint siglen, char* msg, uint msglen, char* pk) {
    if (siglen != params::CRYPTO_BYTES) return -1;

    char[params::SEEDBYTES] rho;
    char[params::CRHBYTES] mu;
    char[params::CTILDEBYTES] c_tilde;
    char[params::CTILDEBYTES] c_tilde2;
    char[params::K * params::POLYW1_PACKEDBYTES] w1_packed;
    fips202::KeccakState st;

    packing::unpack_pk(&rho[0], &ws.t1, pk);
    if (packing::unpack_sig(&c_tilde[0], &ws.z, &ws.h, sig) != 0) return -2;
    if (ntt::polyvecl_chknorm(&ws.z, params::GAMMA1 - params::BETA) != 0) return -3;

    // mu = SHAKE256(SHAKE256(pk, 64) || msg, 64)
    fips202::shake256(&mu[0], params::TRBYTES, pk, params::CRYPTO_PUBLICKEYBYTES);
    fips202::shake256_init(&st);
    fips202::shake256_absorb(&st, &mu[0], params::TRBYTES);
    fips202::shake256_absorb(&st, msg, msglen);
    fips202::shake256_finalize(&st);
    fips202::shake256_squeeze(&st, &mu[0], params::CRHBYTES);

    // Reconstruct w'_approx = A * z - c * t1 * 2^D
    sampling::poly_challenge(&ws.cp, &c_tilde[0]);
    sampling::polyvec_matrix_expand(&ws.mat[0], &rho[0]);

    ntt::polyvecl_ntt(&ws.z);
    ntt::polyvec_matrix_pointwise_montgomery(&ws.w1, &ws.mat[0], &ws.z);

    ntt::poly_ntt(&ws.cp);
    ntt::polyveck_shiftl(&ws.t1);
    ntt::polyveck_ntt(&ws.t1);
    ntt::polyveck_pointwise_poly_montgomery(&ws.t1, &ws.cp, &ws.t1);

    ntt::polyveck_sub(&ws.w1, &ws.w1, &ws.t1);
    ntt::polyveck_reduce(&ws.w1);
    ntt::polyveck_invntt_tomont(&ws.w1);

    // Reconstruct w'1 using hint vector h
    ntt::polyveck_caddq(&ws.w1);
    ntt::polyveck_use_hint(&ws.w1, &ws.w1, &ws.h);
    packing::polyveck_pack_w1(&w1_packed[0], &ws.w1);

    // Recompute c'_tilde = SHAKE256(mu || w'1_packed, 48)
    fips202::shake256_init(&st);
    fips202::shake256_absorb(&st, &mu[0], params::CRHBYTES);
    fips202::shake256_absorb(&st, &w1_packed[0], params::K * params::POLYW1_PACKEDBYTES);
    fips202::shake256_finalize(&st);
    fips202::shake256_squeeze(&st, &c_tilde2[0], params::CTILDEBYTES);

    for (uint i = 0; i < params::CTILDEBYTES; i++) {
        if (c_tilde[i] != c_tilde2[i]) return -4;
    }
    return 0;
}
