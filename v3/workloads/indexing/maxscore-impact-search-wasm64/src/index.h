#ifndef MAXSCORE_INDEX_H
#define MAXSCORE_INDEX_H

#include "glorp_shim.h"

#define NUM_DOCS      4096u
#define NUM_TERMS     256u
#define BLOCK_SIZE    64u
#define MAX_QUERY_LEN 12u
#define TOP_K         10u
#define SENTINEL_DOC  0xFFFFFFFFu

typedef struct {
    uint32_t max_doc_id;
    uint32_t count;
    float    max_impact;
    uint32_t comp_bytes;
    uint8_t *comp_data;
} SkipBlock;

typedef struct {
    uint64_t   term_hash;
    uint32_t   doc_freq;
    float      idf;
    float      max_score;
    uint32_t   num_blocks;
    SkipBlock *blocks;
} PostingList;

typedef struct {
    uint32_t     num_docs;
    uint32_t     num_terms;
    float        avg_doc_len;
    uint16_t    *doc_lens;
    PostingList *lists;
} InvertedIndex;

typedef struct {
    uint32_t doc_id;
    float    score;
} ScoredDoc;

typedef struct {
    uint32_t count;
    uint32_t blocks_decoded;
    uint32_t blocks_skipped;
    uint32_t docs_scored;
    uint32_t non_essential_pruned;
    ScoredDoc hits[TOP_K];
} SearchResult;

InvertedIndex *build_synthetic_index(uint32_t seed);
uint32_t lookup_term_by_hash(const InvertedIndex *idx, uint64_t h);

SearchResult search_maxscore(const InvertedIndex *idx, const uint32_t *term_ids, uint32_t n_terms);
SearchResult search_exhaustive(const InvertedIndex *idx, const uint32_t *term_ids, uint32_t n_terms);

uint32_t simd_find_doc_ge(const uint32_t *docs, uint32_t count, uint32_t start_pos, uint32_t target);
float simd_max_f32(const float *vals, uint32_t count);

#endif
