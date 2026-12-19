#ifndef GLORP_LZFSE_H
#define GLORP_LZFSE_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

#define LZFSE_MAGIC_BVX2 0x32787662u /* "bvx2" */
#define LZFSE_MAGIC_BVXN 0x6E787662u /* "bvxn" */
#define LZFSE_MAGIC_BVXR 0x2D787662u /* "bvx-" */
#define LZFSE_MAGIC_EOS  0x24787662u /* "bvx$" */

#define FSE_LOG 10u
#define FSE_TAB_SIZE (1u << FSE_LOG) /* 1024 */
#define FSE_MAX_SYMS 256u

typedef struct {
    uint64_t accum;
    uint32_t nbits;
    uint32_t byte_pos;
    uint32_t byte_len;
    const uint8_t *buf;
} FseBitReader;

/* Wasm 3.0 branch-hinted helpers from src/lzfse_hint.wat */
void fse_hint_refill_lsb(FseBitReader *br);
uint32_t lzvn_hint_match_len(const uint8_t *a, const uint8_t *b, uint32_t max_len);

typedef struct {
    uint16_t symbol;
    uint8_t nbits;
    uint16_t new_state_base;
} FseDecEntry;

typedef struct {
    uint32_t num_syms;
    uint16_t norm_freq[FSE_MAX_SYMS];
    uint16_t cum_freq[FSE_MAX_SYMS + 1];
    /* Encode lookup: state_table[cum_freq[s] + occ] = (FSE_TAB_SIZE + slot) */
    uint16_t state_table[FSE_TAB_SIZE];
    /* Decode table */
    FseDecEntry dec[FSE_TAB_SIZE];
} FseTable;

typedef struct {
    uint8_t *bits;
    uint32_t len;
    uint32_t cap;
} BitStack;

void fse_normalize_freq(const uint32_t *counts, uint32_t num_syms, uint16_t *norm_out);
void fse_build_table(FseTable *tbl, const uint16_t *norm_freq, uint32_t num_syms);

void bitstack_init(BitStack *bs, uint32_t cap);
void bitstack_push_bits(BitStack *bs, uint32_t val, uint32_t nbits);
uint32_t bitstack_pack_lsb(const BitStack *bs, uint8_t *out);

uint32_t fse_read_bits(FseBitReader *br, uint32_t nbits);

/* 4-way interleaved FSE literal stream */
uint32_t fse_encode_literals_4way(const uint8_t *lits, uint32_t n_lits, uint8_t *out);
uint32_t fse_decode_literals_4way(const uint8_t *in, uint32_t in_len, uint8_t *out, uint32_t n_lits);

/* LMD tuple encoding/decoding */
typedef struct {
    uint16_t l;
    uint16_t m;
    uint32_t d;
} LzfseLmd;

uint32_t lzfse_lz77_match(const uint8_t *src, uint32_t len, uint8_t *lit_out, uint32_t *n_lits_out,
                          LzfseLmd *lmd_out, uint32_t *n_lmds_out);

uint32_t fse_encode_lmd_stream(const LzfseLmd *lmds, uint32_t n_lmds, uint8_t *out);
uint32_t fse_decode_lmd_stream(const uint8_t *in, uint32_t in_len, LzfseLmd *lmds, uint32_t n_lmds);

/* Apple LZVN (bvxn) block codec */
uint32_t lzvn_encode(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap);
uint32_t lzvn_decode(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap);

/* Top-level LZFSE multi-block framing & tail-call decoder */
uint32_t lzfse_encode_blocks(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap);
uint32_t lzfse_decode_blocks(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap);

#endif
