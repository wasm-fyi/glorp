#ifndef FALCON_CODEC_VERIFY_HPP
#define FALCON_CODEC_VERIFY_HPP

#include "falcon_params.hpp"
#include "shake256.hpp"

namespace falcon {

// Golomb-Rice compression & decompression for Falcon-512 s2 polynomial
size_t comp_encode(uint8_t *out, size_t max_out_len, const int16_t *x, int n);
bool comp_decode(int16_t *x, int n, const uint8_t *in, size_t in_len);

// Sign a message using the precomputed Falcon LDL* tree; writes a 666-byte
// compressed Falcon-512 signature (header + 40-byte nonce + Golomb-Rice s2).
// Returns total signature byte length (666), or 0 on failure.
size_t falcon_sign_tree(
    uint8_t *sig, size_t sig_max,
    const SecretKey *sk,
    const uint8_t *msg, size_t msg_len,
    Shake256Ctx *rng_seed,
    uint32_t *attempts_out);

// Verify a compressed Falcon-512 signature against public key h using NTT mod 12289
// and the exact L2 norm bound ||(s1, s2)||^2 <= 34034726.
bool falcon_verify(
    const uint16_t *h,
    const uint8_t *msg, size_t msg_len,
    const uint8_t *sig, size_t sig_len);

} // namespace falcon

#endif // FALCON_CODEC_VERIFY_HPP
