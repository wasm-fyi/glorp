#ifndef NTHASH_H
#define NTHASH_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    const char *seq;
    size_t len;
    size_t pos;       /* index of next base to consume */
    uint32_t k;
    uint32_t valid_run;
    uint64_t fh;
    uint64_t rh;
    uint64_t canon;
} NtHashIter;

void nthash_init(NtHashIter *it, const char *seq, size_t len, uint32_t k);
bool nthash_next(NtHashIter *it);

/* From-scratch ntHash reference for exact rolling verification */
bool nthash_single(const char *kmer, uint32_t k, uint64_t *out_fh, uint64_t *out_rh, uint64_t *out_canon);

char dna_complement(char b);

#endif /* NTHASH_H */
