#pragma once
#include "params.hpp"
#include "shake256.hpp"

namespace slh {

void fors_sign(const uint8_t* md, const uint8_t* sk_seed, const uint8_t* pk_seed, Adrs& adrs, uint8_t* sig_out);
void fors_pk_from_sig(const uint8_t* sig, const uint8_t* md, const uint8_t* pk_seed, Adrs& adrs, uint8_t* pk_out);

} // namespace slh
