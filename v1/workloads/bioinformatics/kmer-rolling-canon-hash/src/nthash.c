#include "nthash.h"

/* Mohamadi et al. (2016) ntHash 64-bit base seed constants (A, C, G, T) */
static const uint64_t SEED_TAB[4] = {
    0x3c8bfbb395c60474ULL, /* A */
    0x3193c18562a02b4cULL, /* C */
    0x20323ed082572324ULL, /* G */
    0x295549f54be24456ULL  /* T */
};

static inline uint64_t rol64(uint64_t v, uint32_t r) {
    r &= 63U;
    return (r == 0U) ? v : ((v << r) | (v >> (64U - r)));
}

static inline uint64_t ror64(uint64_t v, uint32_t r) {
    r &= 63U;
    return (r == 0U) ? v : ((v >> r) | (v << (64U - r)));
}

static inline int base_code(char b) {
    switch (b) {
    case 'A': case 'a': return 0;
    case 'C': case 'c': return 1;
    case 'G': case 'g': return 2;
    case 'T': case 't': return 3;
    default: return -1;
    }
}

char dna_complement(char b) {
    switch (b) {
    case 'A': return 'T';
    case 'T': return 'A';
    case 'C': return 'G';
    case 'G': return 'C';
    case 'a': return 't';
    case 't': return 'a';
    case 'c': return 'g';
    case 'g': return 'c';
    default: return 'N';
    }
}

void nthash_init(NtHashIter *it, const char *seq, size_t len, uint32_t k) {
    it->seq = seq;
    it->len = len;
    it->pos = 0;
    it->k = k;
    it->valid_run = 0;
    it->fh = 0;
    it->rh = 0;
    it->canon = 0;
}

bool nthash_single(const char *kmer, uint32_t k, uint64_t *out_fh, uint64_t *out_rh, uint64_t *out_canon) {
    uint64_t fh = 0;
    uint64_t rh = 0;
    for (uint32_t i = 0; i < k; ++i) {
        int code = base_code(kmer[i]);
        if (code < 0) return false;
        int comp = code ^ 3;
        fh ^= rol64(SEED_TAB[code], k - 1U - i);
        rh ^= rol64(SEED_TAB[comp], i);
    }
    *out_fh = fh;
    *out_rh = rh;
    *out_canon = (fh < rh) ? fh : rh;
    return true;
}

bool nthash_next(NtHashIter *it) {
    const uint32_t k = it->k;
    while (it->pos < it->len) {
        int in_code = base_code(it->seq[it->pos]);
        if (in_code < 0) {
            it->valid_run = 0;
            it->fh = 0;
            it->rh = 0;
            it->pos++;
            continue;
        }

        if (it->valid_run < k) {
            int in_comp = in_code ^ 3;
            it->fh = rol64(it->fh, 1U) ^ SEED_TAB[in_code];
            it->rh ^= rol64(SEED_TAB[in_comp], it->valid_run);
            it->valid_run++;
            it->pos++;
            if (it->valid_run == k) {
                it->canon = (it->fh < it->rh) ? it->fh : it->rh;
                return true;
            }
        } else {
            int out_code = base_code(it->seq[it->pos - k]);
            int out_comp = out_code ^ 3;
            int in_comp = in_code ^ 3;
            it->fh = rol64(it->fh, 1U) ^ rol64(SEED_TAB[out_code], k) ^ SEED_TAB[in_code];
            it->rh = ror64(it->rh, 1U) ^ ror64(SEED_TAB[out_comp], 1U) ^ rol64(SEED_TAB[in_comp], k - 1U);
            it->pos++;
            it->canon = (it->fh < it->rh) ? it->fh : it->rh;
            return true;
        }
    }
    return false;
}
