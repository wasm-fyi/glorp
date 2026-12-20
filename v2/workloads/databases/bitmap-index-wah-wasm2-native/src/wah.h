#ifndef WAH_H
#define WAH_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#define WAH_WORD_BITS 31u
#define WAH_LIT_MASK  0x7FFFFFFFu
#define WAH_FILL_FLAG 0x80000000u
#define WAH_FILL_ONE  0x40000000u
#define WAH_FILL_MAX  0x3FFFFFFFu

typedef enum {
    WAH_OP_AND = 0,
    WAH_OP_OR  = 1,
    WAH_OP_XOR = 2,
    WAH_OP_ANDNOT = 3
} WahOp;

typedef struct {
    uint32_t *words;
    size_t len;
    size_t cap;
    uint32_t num_bits;
} WahBitmap;

void wah_init(WahBitmap *bm, size_t initial_cap);
void wah_free(WahBitmap *bm);
void wah_clear(WahBitmap *bm);

/* Build a compressed WAH bitmap from an uncompressed 64-bit word bitset. */
bool wah_from_dense(WahBitmap *dst, const uint64_t *dense_words, uint32_t num_bits);

/* Direct compressed bitwise operations without full decompression. */
bool wah_bitwise(WahBitmap *dst, const WahBitmap *a, const WahBitmap *b, WahOp op);

/* Compute population count directly from WAH fill/literal words. */
uint32_t wah_popcount(const WahBitmap *bm);

/* Materialize set row IDs into out_rows (up to max_rows); returns total set count. */
uint32_t wah_extract_rows(const WahBitmap *bm, uint32_t *out_rows, uint32_t max_rows);

/* Verify WAH bitmap bit-for-bit against an uncompressed 64-bit word bitset. */
bool wah_equals_dense(const WahBitmap *bm, const uint64_t *dense_words, uint32_t num_bits);

#endif /* WAH_H */
