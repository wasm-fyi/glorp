#ifndef READ_SIMULATOR_HPP
#define READ_SIMULATOR_HPP

#include <stdint.h>

struct NoisyRead {
    uint8_t *seq;
    int32_t len;
    uint32_t weight;
};

struct LocusReadSet {
    uint8_t *truth;
    int32_t truth_len;
    NoisyRead *reads;
    int32_t n_reads;
};

struct PoaCorpus {
    LocusReadSet *loci;
    int32_t n_loci;
};

PoaCorpus generate_poa_corpus(uint64_t seed);

// Computes exact Levenshtein edit distance between consensus and ground truth to measure polishing quality
int32_t compute_edit_distance(const uint8_t *a, int32_t la, const uint8_t *b, int32_t lb);

#endif // READ_SIMULATOR_HPP
