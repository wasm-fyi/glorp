#include "codec_verify.hpp"
#include "fft_simd.hpp"
#include "ntru_keygen.hpp"
#include "sampler.hpp"
#include <string.h>
#include <wasm_simd128.h>

namespace falcon {

size_t comp_encode(uint8_t *out, size_t max_out_len, const int16_t *x, int n) {
    // Reject out-of-range coefficients (Falcon requires |x[i]| <= 2047)
    for (int i = 0; i < n; i++) {
        if (FALCON_UNLIKELY(x[i] < -2047 || x[i] > 2047)) return 0;
    }

    uint32_t acc = 0;
    unsigned acc_len = 0;
    size_t v = 0;

    for (int i = 0; i < n; i++) {
        int t = x[i];
        // 1 sign bit (1 for negative, 0 for non-negative)
        acc <<= 1;
        uint32_t w;
        if (t < 0) {
            acc |= 1u;
            w = static_cast<uint32_t>(-t);
        } else {
            w = static_cast<uint32_t>(t);
        }

        // 7 low bits
        acc = (acc << 7) | (w & 0x7fu);
        w >>= 7;
        acc_len += 8;

        // Unary high bits: w zeros followed by a 1
        acc <<= (w + 1);
        acc |= 1u;
        acc_len += w + 1;

        while (acc_len >= 8) {
            acc_len -= 8;
            if (FALCON_UNLIKELY(v >= max_out_len)) return 0;
            out[v++] = static_cast<uint8_t>(acc >> acc_len);
        }
    }

    if (acc_len > 0) {
        if (FALCON_UNLIKELY(v >= max_out_len)) return 0;
        out[v++] = static_cast<uint8_t>(acc << (8 - acc_len));
    }
    return v;
}

bool comp_decode(int16_t *x, int n, const uint8_t *in, size_t in_len) {
    uint32_t acc = 0;
    unsigned acc_len = 0;
    size_t v = 0;

    for (int i = 0; i < n; i++) {
        if (FALCON_UNLIKELY(v >= in_len)) return false;
        acc = (acc << 8) | in[v++];
        unsigned b = acc >> acc_len;
        unsigned s = b & 0x80u;
        unsigned m = b & 0x7fu;

        // Read unary high bits until a '1' bit is encountered
        for (;;) {
            if (acc_len == 0) {
                if (FALCON_UNLIKELY(v >= in_len)) return false;
                acc = (acc << 8) | in[v++];
                acc_len = 8;
            }
            acc_len--;
            if (((acc >> acc_len) & 1u) != 0) break;
            m += 128u;
            if (FALCON_UNLIKELY(m > 2047u)) return false;
        }

        // Reject non-canonical "-0"
        if (FALCON_UNLIKELY(s != 0 && m == 0)) return false;
        x[i] = static_cast<int16_t>(s ? -static_cast<int>(m) : static_cast<int>(m));
    }

    // Verify remaining padding bits in current byte and trailing bytes are zero
    if (acc_len > 0) {
        uint32_t mask = (1u << acc_len) - 1u;
        if (FALCON_UNLIKELY((acc & mask) != 0)) return false;
    }
    while (v < in_len) {
        if (FALCON_UNLIKELY(in[v++] != 0)) return false;
    }
    return true;
}

size_t falcon_sign_tree(
    uint8_t *sig, size_t sig_max,
    const SecretKey *sk,
    const uint8_t *msg, size_t msg_len,
    Shake256Ctx *rng_seed,
    uint32_t *attempts_out) {
    if (FALCON_UNLIKELY(sig_max < SIG_COMPRESSED_MAX)) return 0;

    // 1. Generate 40-byte deterministic nonce from seed XOF
    uint8_t nonce[NONCE_LEN];
    shake256_extract(rng_seed, nonce, NONCE_LEN);

    // 2. HashToPoint: c = HashToPoint(nonce || msg) in Z_q[x]/(x^512 + 1)
    Shake256Ctx hctx;
    shake256_init(&hctx);
    shake256_inject(&hctx, nonce, NONCE_LEN);
    shake256_inject(&hctx, msg, msg_len);
    shake256_flip(&hctx);

    uint16_t hm[N];
    hash_to_point(&hctx, hm, N);

    // 3. Map target t = (hm, 0) * B^-1 in FFT domain:
    //    t0 = (-1/q) * FFT(hm) * FFT(F) = (1/q) * FFT(hm) * b11
    //    t1 = ( 1/q) * FFT(hm) * FFT(f) = (-1/q) * FFT(hm) * b01
    double hm_fft[N], t0[N], t1[N];
    for (int i = 0; i < N; i++) {
        hm_fft[i] = static_cast<double>(hm[i]);
    }
    fft(hm_fft, LOGN);

    double inv_q = 1.0 / static_cast<double>(Q);
    memcpy(t0, hm_fft, sizeof(t0));
    poly_mul_fft(t0, sk->b11, LOGN);
    poly_mulconst(t0, inv_q, LOGN);

    memcpy(t1, hm_fft, sizeof(t1));
    poly_mul_fft(t1, sk->b01, LOGN);
    poly_mulconst(t1, -inv_q, LOGN);

    // 4. Initialize ChaCha20 Falcon PRNG for discrete Gaussian sampling
    FalconPrng prng;
    prng_init(&prng, rng_seed);

    double z0[N], z1[N], tx0[N], tx1[N], s1_d[N], s2_d[N];
    double tmp[8 * N];
    int16_t s1[N], s2[N];

    for (uint32_t attempt = 1; attempt <= 64; attempt++) {
        // Klein-Gentry / Ducas-Prest Fast Fourier discrete Gaussian sampling
        ff_sampling_fft(&prng, z0, z1, sk->tree, t0, t1, LOGN, tmp);

        // Compute residual (tx0, tx1) = (t0 - z0, t1 - z1)
        for (int i = 0; i < N; i += 2) {
            wasm_v128_store(tx0 + i, wasm_f64x2_sub(wasm_v128_load(t0 + i), wasm_v128_load(z0 + i)));
            wasm_v128_store(tx1 + i, wasm_f64x2_sub(wasm_v128_load(t1 + i), wasm_v128_load(z1 + i)));
        }

        // Compute short signature (s1, s2) = (t - z) * B in FFT domain:
        //   s1 = tx0*b00 + tx1*b10
        //   s2 = tx0*b01 + tx1*b11
        memcpy(s1_d, tx0, sizeof(s1_d));
        poly_mul_fft(s1_d, sk->b00, LOGN);
        memcpy(s2_d, tx1, sizeof(s2_d));
        poly_mul_fft(s2_d, sk->b10, LOGN);
        poly_add(s1_d, s2_d, LOGN);

        double u1[N];
        memcpy(s2_d, tx0, sizeof(s2_d));
        poly_mul_fft(s2_d, sk->b01, LOGN);
        memcpy(u1, tx1, sizeof(u1));
        poly_mul_fft(u1, sk->b11, LOGN);
        poly_add(s2_d, u1, LOGN);

        ifft(s1_d, LOGN);
        ifft(s2_d, LOGN);

        // Round to exact integer polynomials and verify L2 norm bound
        uint64_t norm_sq = 0;
        for (int i = 0; i < N; i++) {
            int64_t v1 = falcon_rint(s1_d[i]);
            int64_t v2 = falcon_rint(s2_d[i]);
            s1[i] = static_cast<int16_t>(v1);
            s2[i] = static_cast<int16_t>(v2);
            norm_sq += static_cast<uint64_t>(v1 * v1) + static_cast<uint64_t>(v2 * v2);
        }

        if (FALCON_UNLIKELY(norm_sq > SIG_L2_BOUND)) {
            continue;
        }

        // Compress s2 into Golomb-Rice body (max 625 bytes: 1 + 40 + 625 = 666)
        size_t body_cap = SIG_COMPRESSED_MAX - 1 - NONCE_LEN;
        size_t enc_len = comp_encode(sig + 1 + NONCE_LEN, body_cap, s2, N);
        if (FALCON_UNLIKELY(enc_len == 0)) {
            continue;
        }

        sig[0] = static_cast<uint8_t>(0x30 + LOGN); // 0x39: Falcon-512 compressed header
        memcpy(sig + 1, nonce, NONCE_LEN);
        // Zero-pad remainder to fixed 666-byte Falcon-512 signature size
        if (enc_len < body_cap) {
            memset(sig + 1 + NONCE_LEN + enc_len, 0, body_cap - enc_len);
        }
        if (attempts_out) *attempts_out = attempt;
        return SIG_COMPRESSED_MAX;
    }

    return 0;
}

bool falcon_verify(
    const uint16_t *h,
    const uint8_t *msg, size_t msg_len,
    const uint8_t *sig, size_t sig_len) {
    if (FALCON_UNLIKELY(sig_len != SIG_COMPRESSED_MAX)) return false;
    if (FALCON_UNLIKELY(sig[0] != static_cast<uint8_t>(0x30 + LOGN))) return false;

    const uint8_t *nonce = sig + 1;
    const uint8_t *body = sig + 1 + NONCE_LEN;
    size_t body_len = sig_len - 1 - NONCE_LEN;

    // 1. Decompress Golomb-Rice s2 polynomial
    int16_t s2[N];
    if (FALCON_UNLIKELY(!comp_decode(s2, N, body, body_len))) {
        return false;
    }

    // 2. Recompute challenge c = HashToPoint(nonce || msg)
    Shake256Ctx hctx;
    shake256_init(&hctx);
    shake256_inject(&hctx, nonce, NONCE_LEN);
    shake256_inject(&hctx, msg, msg_len);
    shake256_flip(&hctx);

    uint16_t c[N];
    hash_to_point(&hctx, c, N);

    // 3. Compute s1 = c - s2 * h (mod q) in NTT domain
    uint16_t s2_q[N], prod[N];
    for (int i = 0; i < N; i++) {
        int v = s2[i];
        s2_q[i] = static_cast<uint16_t>(v < 0 ? v + static_cast<int>(Q) : v);
    }
    poly_mul_ntt(prod, s2_q, h);

    // 4. Center s1 in [-q/2, q/2] and check ||(s1, s2)||^2 <= SIG_L2_BOUND
    uint64_t norm_sq = 0;
    for (int i = 0; i < N; i++) {
        int32_t s1_mod = static_cast<int32_t>(c[i]) - static_cast<int32_t>(prod[i]);
        if (s1_mod < 0) s1_mod += static_cast<int32_t>(Q);
        if (s1_mod > static_cast<int32_t>(Q >> 1)) s1_mod -= static_cast<int32_t>(Q);
        int64_t v1 = static_cast<int64_t>(s1_mod);
        int64_t v2 = static_cast<int64_t>(s2[i]);
        norm_sq += static_cast<uint64_t>(v1 * v1) + static_cast<uint64_t>(v2 * v2);
    }

    return norm_sq <= SIG_L2_BOUND;
}

} // namespace falcon
