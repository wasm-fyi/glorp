#include "falcon_params.hpp"
#include "shake256.hpp"
#include "fft_simd.hpp"
#include "ntru_keygen.hpp"
#include "falcon_tree.hpp"
#include "codec_verify.hpp"
#include "glorp_shim.h"
#include "blake3.h"
#include <string.h>

// Freestanding C++ new/delete backed by glorp's resettable arena
void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

using namespace falcon;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    // Deterministic master seed via vendored BLAKE3 -> SHAKE256
    static const char MASTER_DOMAIN[] = "glorp-v3-falcon512-fft-sign-relaxed-simd-2026";
    uint8_t master_seed[32];
    blake3_hasher b3_seed;
    blake3_hasher_init(&b3_seed);
    blake3_hasher_update(&b3_seed, MASTER_DOMAIN, sizeof(MASTER_DOMAIN) - 1);
    blake3_hasher_finalize(&b3_seed, master_seed, sizeof(master_seed));

    Shake256Ctx key_seed;
    shake256_init(&key_seed);
    shake256_inject(&key_seed, master_seed, sizeof(master_seed));
    shake256_flip(&key_seed);

    // Allocate SecretKey on resettable arena (holds NTRU basis + depth-9 Falcon LDL* tree)
    SecretKey *sk = static_cast<SecretKey *>(glorp_malloc(sizeof(SecretKey)));
    if (FALCON_UNLIKELY(!sk)) return 0xdeadbeef00000001ULL;

    // 1. Full Falcon-512 NTRU keygen (f*G - g*F = 12289 via tower NTRUSolve + Babai FFT)
    if (FALCON_UNLIKELY(!falcon_keygen(sk, &key_seed))) {
        return 0xdeadbeef00000002ULL;
    }

    // 2. Fast Fourier Orthogonalization (ffLDL* depth-9 Falcon Tree via relaxed-simd FMA)
    falcon_expand_privkey(sk);

    // Transcript hasher using vendored BLAKE3
    blake3_hasher transcript;
    blake3_hasher_init(&transcript);
    blake3_hasher_update(&transcript, sk->h, sizeof(sk->h));

    // Also mix Falcon LDL* tree leaves (rounded to fixed-point milli-units) into transcript
    for (size_t i = 0; i < ffldl_tree_size(LOGN); i += 16) {
        int64_t qv = falcon_rint(sk->tree[i] * 1024.0);
        blake3_hasher_update(&transcript, &qv, sizeof(qv));
    }

    // 3. Sign & verify 12 distinct structured messages using Klein-Gentry ffSampling
    Shake256Ctx sign_rng;
    shake256_init(&sign_rng);
    shake256_inject(&sign_rng, master_seed, sizeof(master_seed));
    static const char SIGN_TAG[] = "sign-session";
    shake256_inject(&sign_rng, reinterpret_cast<const uint8_t *>(SIGN_TAG), sizeof(SIGN_TAG) - 1);
    shake256_flip(&sign_rng);

    uint8_t msg[256];
    uint8_t sig[SIG_COMPRESSED_MAX];
    uint32_t total_attempts = 0;

    for (uint32_t m_idx = 0; m_idx < 12; m_idx++) {
        // Synthesize deterministic message payload via BLAKE3 XOF
        blake3_hasher mh;
        blake3_hasher_init(&mh);
        blake3_hasher_update(&mh, master_seed, sizeof(master_seed));
        blake3_hasher_update(&mh, &m_idx, sizeof(m_idx));
        size_t mlen = 64 + static_cast<size_t>((m_idx * 17) % 160);
        blake3_hasher_finalize(&mh, msg, mlen);

        uint32_t attempts = 0;
        size_t sig_len = falcon_sign_tree(sig, sizeof(sig), sk, msg, mlen, &sign_rng, &attempts);
        if (FALCON_UNLIKELY(sig_len != SIG_COMPRESSED_MAX)) {
            return 0xdeadbeef00000003ULL + m_idx;
        }
        total_attempts += attempts;

        // Verify authentic signature via NTT mod 12289 + L2 norm check
        if (FALCON_UNLIKELY(!falcon_verify(sk->h, msg, mlen, sig, sig_len))) {
            return 0xdeadbeef00000010ULL + m_idx;
        }

        // Negative tamper checks:
        // (a) Flip 1 bit in message -> must reject
        msg[m_idx % mlen] ^= 0x01;
        if (FALCON_UNLIKELY(falcon_verify(sk->h, msg, mlen, sig, sig_len))) {
            return 0xdeadbeef00000020ULL + m_idx;
        }
        msg[m_idx % mlen] ^= 0x01;

        // (b) Flip 1 bit in signature nonce -> must reject
        sig[1 + (m_idx % NONCE_LEN)] ^= 0x40;
        if (FALCON_UNLIKELY(falcon_verify(sk->h, msg, mlen, sig, sig_len))) {
            return 0xdeadbeef00000030ULL + m_idx;
        }
        sig[1 + (m_idx % NONCE_LEN)] ^= 0x40;

        // Hash verified 666-byte compressed Falcon-512 signature into BLAKE3 transcript
        blake3_hasher_update(&transcript, sig, sig_len);
    }

    blake3_hasher_update(&transcript, &total_attempts, sizeof(total_attempts));

    uint8_t digest[32];
    blake3_hasher_finalize(&transcript, digest, sizeof(digest));

    uint64_t checksum = 0;
    memcpy(&checksum, digest, sizeof(checksum));
    return checksum;
}
