#ifndef SPARSE_SCORER_H
#define SPARSE_SCORER_H

#include "index.h"

#define MAX_QUERY_TERMS 24u
#define TOP_K 10u

typedef enum ScoreMode {
    MODE_BM25 = 0,
    MODE_SPLADE = 1
} ScoreMode;

typedef struct QueryTerm {
    uint32_t term_id;
    float weight;
} QueryTerm;

typedef struct SparseQuery {
    uint32_t num_terms;
    QueryTerm terms[MAX_QUERY_TERMS];
} SparseQuery;

typedef struct ScoredDoc {
    uint32_t doc_id;
    float score;
} ScoredDoc;

typedef struct QueryStats {
    uint32_t result_count;
    uint32_t blocks_evaluated;
    uint32_t blocks_skipped;
    uint32_t postings_scored;
    ScoredDoc topk[TOP_K];
} QueryStats;

void score_query_bmw(
    const SparseIndex *idx,
    const SparseQuery *q,
    ScoreMode mode,
    QueryStats *out_stats
);

void score_query_exhaustive(
    const SparseIndex *idx,
    const SparseQuery *q,
    ScoreMode mode,
    ScoredDoc out_topk[TOP_K],
    uint32_t *out_count
);

#endif /* SPARSE_SCORER_H */
