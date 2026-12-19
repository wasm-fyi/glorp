#ifndef NUSSINOV_H
#define NUSSINOV_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int32_t max_pairs;
    int32_t hairpin_count;
    bool valid;
} NussinovResult;

bool rna_can_pair(char a, char b);

NussinovResult nussinov_fold(
    const char *seq,
    int32_t n,
    int32_t min_loop_len,
    char *out_dot_bracket
);

#endif
