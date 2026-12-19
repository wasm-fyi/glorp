#pragma once
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" {
void pm_reset(uint32_t bytes);
void pm_write_phrase(uint32_t idx, uint32_t src_phrase, uint32_t len, uint32_t end_pos, uint32_t ch);
void pm_read_phrase(uint32_t idx, void *out_ptr);
uint32_t pm_find_phrase_for_pos(uint32_t num_phrases, uint32_t pos);
}

struct LzEndPhrase {
    uint32_t src_phrase; // 0xFFFFFFFF if len == 0
    uint32_t len;
    uint32_t end_pos;
    uint32_t next_char;
};

struct RevSuffixIndex {
    uint32_t n;       // length including trailing sentinel 0
    uint32_t *sa;     // suffix array of reversed text T^rev
    uint32_t *isa;    // inverse suffix array of T^rev
    uint8_t *bwt;     // BWT of T^rev
    uint32_t c_tab[257];
    // Sampled rank checkpoints every 64 positions: rank_blk[block * 256 + sym]
    uint32_t num_blocks;
    uint32_t *rank_blk;
};

void build_rev_suffix_index(const uint8_t *text, uint32_t text_len, RevSuffixIndex *idx);
uint32_t bwt_rev_rank(const RevSuffixIndex *idx, uint8_t c, uint32_t pos);

uint32_t lzend_compress(const uint8_t *text, uint32_t text_len, const RevSuffixIndex *idx);
void lzend_decompress_all(uint32_t num_phrases, uint8_t *out, uint32_t out_len);
void lzend_extract_substr(uint32_t num_phrases, uint32_t pos, uint32_t len, uint8_t *out);
