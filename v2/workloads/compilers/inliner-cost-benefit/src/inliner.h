#ifndef INLINER_PASS_H
#define INLINER_PASS_H

#include "ir.h"

typedef struct {
    int32_t total_inlined;
    int32_t total_rejected_bloat;
    int32_t total_rejected_rec;
    int32_t total_dead_branches_pruned;
    int32_t initial_code_size;
    int32_t final_code_size;
} InlinerStats;

void run_inliner(Module *m, int max_growth_budget, double size_weight, InlinerStats *stats);

#endif
