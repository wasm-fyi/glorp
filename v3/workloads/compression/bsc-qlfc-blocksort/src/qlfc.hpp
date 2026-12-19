#pragma once

#include <stdint.h>
#include <stddef.h>

namespace bsc {

struct BwtBlock {
    uint32_t orig_ptr;
    uint32_t nblock;
    uint8_t* last_col;
};

struct QlfcStats {
    uint64_t zero_ranks;
    uint64_t nonzero_ranks;
    uint64_t total_bits_approx;
    uint64_t ema_sum;
};

// Forward BWT using bzip2's BZ2_blockSort
bool bwt_forward_bz2(const uint8_t* input, uint32_t len, uint8_t* out_last_col, uint32_t* out_orig_ptr);

// Inverse BWT via LF-mapping
void bwt_inverse(const uint8_t* last_col, uint32_t len, uint32_t orig_ptr, uint8_t* out_orig);

// QLFC forward: BWT last-column -> Range-coded compressed stream
size_t qlfc_encode(const uint8_t* bwt_in, uint32_t len, uint8_t* out_buf, size_t out_cap, QlfcStats* stats);

// QLFC inverse: Range-coded stream -> BWT last-column
bool qlfc_decode(const uint8_t* comp_in, size_t comp_len, uint32_t expected_len, uint8_t* out_bwt);

} // namespace bsc
