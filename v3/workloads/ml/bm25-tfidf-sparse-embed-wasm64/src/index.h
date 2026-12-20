#ifndef SPARSE_INDEX_H
#define SPARSE_INDEX_H

#include <stdint.h>
#include <stddef.h>

#define NUM_DOCS 2048u
#define VOCAB_SIZE 1024u
#define BLOCK_SIZE 32u
#define NUM_TOPICS 16u

typedef struct PostingBlock {
    uint32_t max_doc_id;
    uint16_t count;
    float block_max_bm25;
    float block_max_splade;
    uint32_t doc_ids[BLOCK_SIZE];
    uint8_t impacts[BLOCK_SIZE];
    uint8_t tfs[BLOCK_SIZE];
} PostingBlock;

typedef struct PostingList {
    uint32_t df;
    uint32_t num_blocks;
    float idf;
    float list_max_bm25;
    float list_max_splade;
    PostingBlock *blocks;
} PostingList;

typedef struct SparseIndex {
    uint32_t num_docs;
    uint32_t vocab_size;
    float avg_doc_len;
    float *doc_norm_k;     /* k1 * (1 - b + b * dl / avgdl) */
    PostingList *lists;    /* [VOCAB_SIZE] */
} SparseIndex;

SparseIndex *build_synthetic_sparse_index(uint64_t seed);

#endif /* SPARSE_INDEX_H */
