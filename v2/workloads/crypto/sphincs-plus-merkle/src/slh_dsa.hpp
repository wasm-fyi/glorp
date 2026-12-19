#pragma once
#include "params.hpp"

namespace slh {

void slh_keygen(const uint8_t* sk_seed, const uint8_t* sk_prf, const uint8_t* pk_seed, SecretKey& sk, PublicKey& pk);
void slh_sign(const uint8_t* msg, size_t msg_len, const SecretKey& sk, const uint8_t* opt_rand, uint8_t* sig_out);
bool slh_verify(const uint8_t* msg, size_t msg_len, const uint8_t* sig, const PublicKey& pk);

} // namespace slh
