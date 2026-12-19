#ifndef FALCON_SHAKE256_HPP
#define FALCON_SHAKE256_HPP

#include <stddef.h>
#include <stdint.h>

namespace falcon {

// FIPS 202 SHAKE256 context (rate = 136 bytes)
struct Shake256Ctx {
    uint64_t st[25];
    size_t dptr;
    bool flipped;
};

void shake256_init(Shake256Ctx *ctx);
void shake256_inject(Shake256Ctx *ctx, const uint8_t *data, size_t len);
void shake256_flip(Shake256Ctx *ctx);
void shake256_extract(Shake256Ctx *ctx, uint8_t *out, size_t len);

// Falcon ChaCha20-based PRNG seeded from SHAKE256 (per NIST Falcon specification)
struct FalconPrng {
    uint8_t buf[512];
    size_t ptr;
    uint64_t state_d[32]; // 32-byte key + 8-byte counter/nonce state (ChaCha20)
};

void prng_init(FalconPrng *p, Shake256Ctx *seed_src);
void prng_refill(FalconPrng *p);
uint64_t prng_get_u64(FalconPrng *p);
uint8_t prng_get_u8(FalconPrng *p);

// NIST Falcon HashToPoint: maps SHAKE256(nonce || msg) to polynomial c in Z_q[x]/(x^512+1)
void hash_to_point(Shake256Ctx *sc, uint16_t *c, int n);

} // namespace falcon

#endif // FALCON_SHAKE256_HPP
