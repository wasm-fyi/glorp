#pragma once
#include "params.hpp"

namespace slh {

struct ShakeCtx {
    uint64_t state[25];
    uint8_t buf[136]; // SHAKE256 rate = 136 bytes
    size_t pos;
};

void shake256_init(ShakeCtx& ctx);
void shake256_absorb(ShakeCtx& ctx, const uint8_t* data, size_t len);
void shake256_finalize(ShakeCtx& ctx);
void shake256_squeeze(ShakeCtx& ctx, uint8_t* out, size_t out_len);

// FIPS 205 Section 11.1 SHAKE256 Instantiation primitives
void prf(const uint8_t* pk_seed, const uint8_t* sk_seed, const Adrs& adrs, uint8_t* out);
void prf_msg(const uint8_t* sk_prf, const uint8_t* opt_rand, const uint8_t* msg, size_t msg_len, uint8_t* out);
void h_msg(const uint8_t* r, const uint8_t* pk_seed, const uint8_t* pk_root, const uint8_t* msg, size_t msg_len, uint8_t* out, size_t out_len);
void hash_f(const uint8_t* pk_seed, const Adrs& adrs, const uint8_t* m1, uint8_t* out);
void hash_h(const uint8_t* pk_seed, const Adrs& adrs, const uint8_t* m1, const uint8_t* m2, uint8_t* out);
void hash_tl(const uint8_t* pk_seed, const Adrs& adrs, const uint8_t* m_in, size_t m_blocks, uint8_t* out);

struct TweakOps {
    void (*f)(const uint8_t*, const Adrs&, const uint8_t*, uint8_t*);
    void (*h)(const uint8_t*, const Adrs&, const uint8_t*, const uint8_t*, uint8_t*);
    void (*tl)(const uint8_t*, const Adrs&, const uint8_t*, size_t, uint8_t*);
    void (*prf_fn)(const uint8_t*, const uint8_t*, const Adrs&, uint8_t*);
};

const TweakOps* get_shake_tweak_ops();

} // namespace slh
