#pragma once
#include "params.hpp"

namespace slh {

void xmss_node(const uint8_t* sk_seed, uint32_t i, uint32_t z, const uint8_t* pk_seed, Adrs& adrs, uint8_t* out);
void ht_sign(const uint8_t* msg, const uint8_t* sk_seed, const uint8_t* pk_seed, uint64_t idx_tree, uint32_t idx_leaf, uint8_t* sig_out);
bool ht_verify(const uint8_t* msg, const uint8_t* sig, const uint8_t* pk_seed, uint64_t idx_tree, uint32_t idx_leaf, const uint8_t* pk_root);

} // namespace slh
