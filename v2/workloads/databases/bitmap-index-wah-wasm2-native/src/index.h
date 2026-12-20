#ifndef INDEX_H
#define INDEX_H

#include "wah.h"

#define TABLE_ROWS     65536u
#define DENSE_WORDS    ((TABLE_ROWS + 63u) / 64u)
#define REGION_CARD    8u
#define CATEGORY_CARD  16u
#define STATUS_CARD    4u
#define TIER_CARD      6u

typedef struct {
    WahBitmap region[REGION_CARD];
    WahBitmap category[CATEGORY_CARD];
    WahBitmap status[STATUS_CARD];
    WahBitmap tier[TIER_CARD];

    /* Ground-truth dense bitsets used to cross-verify compressed WAH query plans */
    uint64_t *dense_region[REGION_CARD];
    uint64_t *dense_category[CATEGORY_CARD];
    uint64_t *dense_status[STATUS_CARD];
    uint64_t *dense_tier[TIER_CARD];
} TableBitmapIndex;

bool index_build(TableBitmapIndex *idx);
void index_destroy(TableBitmapIndex *idx);
uint64_t index_run_queries(const TableBitmapIndex *idx);

#endif /* INDEX_H */
