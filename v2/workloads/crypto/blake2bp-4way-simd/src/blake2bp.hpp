#ifndef BLAKE2BP_HPP
#define BLAKE2BP_HPP

#include <stdint.h>
#include <stddef.h>

struct Blake2bNode {
    uint64_t h[8];
    uint64_t t[2];
    uint64_t f[2];
    uint8_t buf[128];
    size_t buflen;
    size_t outlen;
};

struct Blake2bpState {
    Blake2bNode S[4];
    Blake2bNode R;
    uint8_t buf[512];
    size_t buflen;
    size_t outlen;
};

void blake2bp_init(Blake2bpState *ctx, size_t outlen, const uint8_t *key, size_t keylen);
void blake2bp_update(Blake2bpState *ctx, const uint8_t *in, size_t inlen);
void blake2bp_final(Blake2bpState *ctx, uint8_t *out, size_t outlen);

// Scalar reference for differential self-check
void blake2bp_scalar_hash(uint8_t *out, size_t outlen, const uint8_t *in, size_t inlen, const uint8_t *key, size_t keylen);

#endif
