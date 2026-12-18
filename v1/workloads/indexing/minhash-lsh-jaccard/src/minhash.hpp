#pragma once

#include <stdint.h>
#include <stddef.h>

static constexpr uint32_t NUM_DOCS = 256;
static constexpr uint32_t NUM_PERM = 128;
static constexpr uint32_t LSH_BANDS = 32;
static constexpr uint32_t LSH_ROWS = 4;

struct ShingleSet {
    uint64_t *items;
    uint32_t len;
};

struct MinHashCorpus {
    ShingleSet docs[NUM_DOCS];
    uint32_t sigs[NUM_DOCS][NUM_PERM];
    uint64_t perm_a[NUM_PERM];
    uint64_t perm_b[NUM_PERM];
};

void build_minhash_corpus(MinHashCorpus *corpus);
double exact_jaccard(const ShingleSet &a, const ShingleSet &b);
double estimated_jaccard(const uint32_t *sig_a, const uint32_t *sig_b);
