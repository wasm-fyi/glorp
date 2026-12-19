#ifndef SW_H
#define SW_H

#include <stdint.h>

#define MAX_PROT_LEN 256
#define NUM_PAIRS    16

typedef struct {
    const char *query;
    int32_t qlen;
    const char *target;
    int32_t tlen;
} ProteinPair;

typedef struct {
    int32_t score;
    int32_t q_start;
    int32_t q_end;
    int32_t t_start;
    int32_t t_end;
    int32_t aln_len;
    int32_t identities;
    int32_t positives;
    int32_t gaps;
    int32_t gap_opens;
    uint8_t ops[MAX_PROT_LEN * 2]; /* Alignment operations in forward order: 'M', 'I', 'D' */
} SwAlignment;

int32_t blosum62_score(uint8_t a, uint8_t b);
int32_t blosum62_aa_index(uint8_t a);

int sw_align_local(
    const char *query, int32_t qlen,
    const char *target, int32_t tlen,
    int32_t gap_open, int32_t gap_extend,
    SwAlignment *out
);

int32_t sw_verify_score(
    const char *query, const char *target,
    const SwAlignment *aln,
    int32_t gap_open, int32_t gap_extend
);

void generate_protein_pairs(ProteinPair *pairs, char *arena);

#endif /* SW_H */
