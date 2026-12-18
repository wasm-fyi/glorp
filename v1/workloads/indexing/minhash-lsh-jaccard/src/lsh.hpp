#pragma once

#include "minhash.hpp"

struct LshStats {
    uint32_t candidate_pairs;
    uint32_t verified_pairs;
    uint32_t cluster_count;
    uint64_t checksum;
};

LshStats run_lsh_clustering(const MinHashCorpus *corpus, double threshold);
