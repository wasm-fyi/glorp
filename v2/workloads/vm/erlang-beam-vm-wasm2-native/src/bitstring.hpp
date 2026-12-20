#pragma once
#include "heap.hpp"

namespace beam {

enum BsFlags : uint32_t {
    BS_UNSIGNED = 0u,
    BS_SIGNED   = 1u,
    BS_BIG      = 0u,
    BS_LITTLE   = 2u
};

void bs_resolve(const ProcHeap& h, Term bin_term, uint8_t*& base_bytes, uint32_t& base_bit_off, uint32_t& bit_len);
void bs_resolve_mut(ProcHeap& h, Term bin_term, uint8_t*& base_bytes, uint32_t& base_bit_off, uint32_t& bit_len);

void bs_put_int(uint8_t* dst, uint32_t bit_pos, uint32_t num_bits, int64_t val, uint32_t flags);
bool bs_get_int(const uint8_t* src, uint32_t bit_pos, uint32_t end_bit, uint32_t num_bits, uint32_t flags, int64_t& out);
void bs_copy_bits(uint8_t* dst, uint32_t dst_bit, const uint8_t* src, uint32_t src_bit, uint32_t num_bits);

} // namespace beam
