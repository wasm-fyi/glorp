#pragma once

#include <stddef.h>
#include <stdint.h>

namespace bwt {

struct BwtEncoded {
    uint8_t* bwt;
    uint32_t* sa;
    size_t n;
    uint32_t primary_idx;
    uint32_t run_count;
    uint32_t mtf_zero_runs;
    uint32_t max_run_len;
};

struct RankOccTable {
    static constexpr size_t CHECKPOINT_STEP = 64;
    uint32_t c_table[256];
    uint8_t alphabet[256];
    uint8_t char_to_sym[256];
    size_t alpha_size;
    size_t num_checkpoints;
    uint32_t* occ; // [num_checkpoints * alpha_size]
};

bool build_cyclic_sa_doubling(const uint8_t* text, size_t n, uint32_t* out_sa);
bool encode_bwt(const uint8_t* text, size_t n, BwtEncoded* out);
void free_bwt(BwtEncoded* enc);

bool build_rank_occ_table(const uint8_t* bwt, size_t n, RankOccTable* tbl);
void free_rank_occ_table(RankOccTable* tbl);

uint32_t occ_query(const RankOccTable* tbl, const uint8_t* bwt, uint8_t ch, size_t idx);
bool decode_bwt_lf(const uint8_t* bwt, size_t n, uint32_t primary_idx, uint8_t* out_text);
bool verify_lf_checkpoints(const RankOccTable* tbl, const uint8_t* bwt, size_t n, uint32_t primary_idx, const uint8_t* expected);

} // namespace bwt
