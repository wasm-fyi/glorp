#ifndef SSZ_SHA256_HPP
#define SSZ_SHA256_HPP

#include <stddef.h>
#include <stdint.h>

struct Bytes32 {
    uint8_t b[32];
};

void sha256_hash(const uint8_t *data, size_t len, uint8_t out[32]);
void sha256_pair(const Bytes32 &left, const Bytes32 &right, Bytes32 &out);
void init_zero_hashes(Bytes32 zero_hashes[32]);

#endif
