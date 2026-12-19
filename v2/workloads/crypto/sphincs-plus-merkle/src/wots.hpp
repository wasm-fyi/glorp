#pragma once
#include "params.hpp"
#include "shake256.hpp"

namespace slh {

void base_2b(const uint8_t* x, uint32_t b, uint32_t* out, size_t out_len);
void wots_pk_gen(const uint8_t* sk_seed, const uint8_t* pk_seed, Adrs& adrs, uint8_t* pk_out);
void wots_sign(const uint8_t* msg, const uint8_t* sk_seed, const uint8_t* pk_seed, Adrs& adrs, uint8_t* sig_out);
void wots_pk_from_sig(const uint8_t* sig, const uint8_t* msg, const uint8_t* pk_seed, Adrs& adrs, uint8_t* pk_out);

} // namespace slh
