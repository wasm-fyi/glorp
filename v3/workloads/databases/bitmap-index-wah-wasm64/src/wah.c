#include "wah.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>

static uint32_t popcount32(uint32_t x) {
    x = x - ((x >> 1) & 0x55555555u);
    x = (x & 0x33333333u) + ((x >> 2) & 0x33333333u);
    x = (x + (x >> 4)) & 0x0F0F0F0Fu;
    return (x * 0x01010101u) >> 24;
}

static bool wah_reserve(WahBitmap *bm, size_t min_cap) {
    if (min_cap <= bm->cap) return true;
    size_t new_cap = bm->cap ? bm->cap * 2 : 32;
    while (new_cap < min_cap) new_cap *= 2;
    uint32_t *nw = (uint32_t *)realloc(bm->words, new_cap * sizeof(uint32_t));
    if (!nw) return false;
    bm->words = nw;
    bm->cap = new_cap;
    return true;
}

void wah_init(WahBitmap *bm, size_t initial_cap) {
    bm->words = NULL;
    bm->len = 0;
    bm->cap = 0;
    bm->num_bits = 0;
    if (initial_cap > 0) {
        wah_reserve(bm, initial_cap);
    }
}

void wah_free(WahBitmap *bm) {
    if (bm->words) {
        free(bm->words);
        bm->words = NULL;
    }
    bm->len = 0;
    bm->cap = 0;
    bm->num_bits = 0;
}

void wah_clear(WahBitmap *bm) {
    bm->len = 0;
    bm->num_bits = 0;
}

static bool wah_push_raw(WahBitmap *bm, uint32_t w) {
    if (bm->len == bm->cap && !wah_reserve(bm, bm->len + 1)) {
        return false;
    }
    bm->words[bm->len++] = w;
    return true;
}

static bool wah_append_fill(WahBitmap *bm, uint32_t fill_bit, uint32_t count) {
    while (count > 0) {
        uint32_t flag = fill_bit ? (WAH_FILL_FLAG | WAH_FILL_ONE) : WAH_FILL_FLAG;
        if (bm->len > 0) {
            uint32_t last = bm->words[bm->len - 1];
            if ((last & (WAH_FILL_FLAG | WAH_FILL_ONE)) == flag) {
                uint32_t cur = last & WAH_FILL_MAX;
                uint32_t room = WAH_FILL_MAX - cur;
                if (room > 0) {
                    uint32_t add = count < room ? count : room;
                    bm->words[bm->len - 1] = flag | (cur + add);
                    count -= add;
                    continue;
                }
            }
        }
        uint32_t chunk = count < WAH_FILL_MAX ? count : WAH_FILL_MAX;
        if (!wah_push_raw(bm, flag | chunk)) return false;
        count -= chunk;
    }
    return true;
}

static bool wah_append_chunk31(WahBitmap *bm, uint32_t chunk31) {
    chunk31 &= WAH_LIT_MASK;
    if (chunk31 == 0u) {
        return wah_append_fill(bm, 0u, 1u);
    }
    if (chunk31 == WAH_LIT_MASK) {
        return wah_append_fill(bm, 1u, 1u);
    }
    return wah_push_raw(bm, chunk31);
}

static inline uint32_t read_dense_bit(const uint64_t *dense_words, uint32_t idx) {
    return (uint32_t)((dense_words[idx >> 6] >> (idx & 63u)) & 1ULL);
}

bool wah_from_dense(WahBitmap *dst, const uint64_t *dense_words, uint32_t num_bits) {
    wah_clear(dst);
    dst->num_bits = num_bits;

    uint32_t pos = 0;
    while (pos < num_bits) {
        uint32_t end = pos + WAH_WORD_BITS;
        if (end > num_bits) end = num_bits;

        uint32_t chunk = 0;
        for (uint32_t b = 0; pos + b < end; b++) {
            if (read_dense_bit(dense_words, pos + b)) {
                chunk |= (1u << b);
            }
        }
        if (!wah_append_chunk31(dst, chunk)) return false;
        pos = end;
    }
    return true;
}

typedef struct {
    const WahBitmap *bm;
    size_t idx;
    uint32_t rem;
    bool is_fill;
    uint32_t fill_bit;
    uint32_t lit_word;
} WahCursor;

static void cursor_load(WahCursor *c) {
    if (c->idx >= c->bm->len) {
        c->rem = 0;
        c->is_fill = true;
        c->fill_bit = 0;
        c->lit_word = 0;
        return;
    }
    uint32_t w = c->bm->words[c->idx];
    if (w & WAH_FILL_FLAG) {
        c->is_fill = true;
        c->fill_bit = (w & WAH_FILL_ONE) ? 1u : 0u;
        c->rem = w & WAH_FILL_MAX;
        c->lit_word = c->fill_bit ? WAH_LIT_MASK : 0u;
    } else {
        c->is_fill = false;
        c->fill_bit = 0;
        c->rem = 1u;
        c->lit_word = w & WAH_LIT_MASK;
    }
}

static void cursor_init(WahCursor *c, const WahBitmap *bm) {
    c->bm = bm;
    c->idx = 0;
    c->rem = 0;
    cursor_load(c);
}

static void cursor_advance(WahCursor *c, uint32_t chunks) {
    while (chunks > 0 && c->idx < c->bm->len) {
        if (chunks < c->rem) {
            c->rem -= chunks;
            return;
        }
        chunks -= c->rem;
        c->idx++;
        cursor_load(c);
    }
}

static inline uint32_t apply_op_bit(uint32_t a, uint32_t b, WahOp op) {
    switch (op) {
        case WAH_OP_AND:    return a & b;
        case WAH_OP_OR:     return a | b;
        case WAH_OP_XOR:    return a ^ b;
        case WAH_OP_ANDNOT: return a & (b ^ 1u);
    }
    return 0;
}

static inline uint32_t apply_op_lit(uint32_t a, uint32_t b, WahOp op) {
    switch (op) {
        case WAH_OP_AND:    return (a & b) & WAH_LIT_MASK;
        case WAH_OP_OR:     return (a | b) & WAH_LIT_MASK;
        case WAH_OP_XOR:    return (a ^ b) & WAH_LIT_MASK;
        case WAH_OP_ANDNOT: return (a & (~b)) & WAH_LIT_MASK;
    }
    return 0;
}

bool wah_bitwise(WahBitmap *dst, const WahBitmap *a, const WahBitmap *b, WahOp op) {
    wah_clear(dst);
    dst->num_bits = a->num_bits > b->num_bits ? a->num_bits : b->num_bits;

    WahCursor ca, cb;
    cursor_init(&ca, a);
    cursor_init(&cb, b);

    while (ca.idx < a->len && cb.idx < b->len) {
        /* Absorbing fill fast paths: skip partner runs without decoding literals */
        if (ca.is_fill) {
            if ((op == WAH_OP_AND || op == WAH_OP_ANDNOT) && ca.fill_bit == 0u) {
                uint32_t step = ca.rem;
                if (!wah_append_fill(dst, 0u, step)) return false;
                cursor_advance(&ca, step);
                cursor_advance(&cb, step);
                continue;
            }
            if (op == WAH_OP_OR && ca.fill_bit == 1u) {
                uint32_t step = ca.rem;
                if (!wah_append_fill(dst, 1u, step)) return false;
                cursor_advance(&ca, step);
                cursor_advance(&cb, step);
                continue;
            }
        }
        if (cb.is_fill) {
            if (op == WAH_OP_AND && cb.fill_bit == 0u) {
                uint32_t step = cb.rem;
                if (!wah_append_fill(dst, 0u, step)) return false;
                cursor_advance(&ca, step);
                cursor_advance(&cb, step);
                continue;
            }
            if (op == WAH_OP_ANDNOT && cb.fill_bit == 1u) {
                uint32_t step = cb.rem;
                if (!wah_append_fill(dst, 0u, step)) return false;
                cursor_advance(&ca, step);
                cursor_advance(&cb, step);
                continue;
            }
            if (op == WAH_OP_OR && cb.fill_bit == 1u) {
                uint32_t step = cb.rem;
                if (!wah_append_fill(dst, 1u, step)) return false;
                cursor_advance(&ca, step);
                cursor_advance(&cb, step);
                continue;
            }
        }

        if (ca.is_fill && cb.is_fill) {
            uint32_t step = ca.rem < cb.rem ? ca.rem : cb.rem;
            uint32_t out_bit = apply_op_bit(ca.fill_bit, cb.fill_bit, op);
            if (!wah_append_fill(dst, out_bit, step)) return false;
            cursor_advance(&ca, step);
            cursor_advance(&cb, step);
        } else {
            uint32_t out_lit = apply_op_lit(ca.lit_word, cb.lit_word, op);
            if (!wah_append_chunk31(dst, out_lit)) return false;
            cursor_advance(&ca, 1u);
            cursor_advance(&cb, 1u);
        }
    }

    /* Handle any trailing runs if bit lengths differed */
    while (ca.idx < a->len) {
        if (op == WAH_OP_AND) {
            if (!wah_append_fill(dst, 0u, ca.rem)) return false;
        } else {
            if (ca.is_fill) {
                if (!wah_append_fill(dst, ca.fill_bit, ca.rem)) return false;
            } else {
                if (!wah_append_chunk31(dst, ca.lit_word)) return false;
            }
        }
        cursor_advance(&ca, ca.rem);
    }

    while (cb.idx < b->len) {
        if (op == WAH_OP_AND || op == WAH_OP_ANDNOT) {
            if (!wah_append_fill(dst, 0u, cb.rem)) return false;
        } else {
            if (cb.is_fill) {
                if (!wah_append_fill(dst, cb.fill_bit, cb.rem)) return false;
            } else {
                if (!wah_append_chunk31(dst, cb.lit_word)) return false;
            }
        }
        cursor_advance(&cb, cb.rem);
    }

    /* Mask trailing padding bits in the final chunk if num_bits is not a multiple of 31 */
    uint32_t rem_bits = dst->num_bits % WAH_WORD_BITS;
    if (rem_bits != 0u && dst->len > 0) {
        uint32_t mask = (1u << rem_bits) - 1u;
        uint32_t last = dst->words[dst->len - 1];
        if ((last & WAH_FILL_FLAG) && (last & WAH_FILL_ONE)) {
            uint32_t cnt = last & WAH_FILL_MAX;
            if (cnt > 1u) {
                dst->words[dst->len - 1] = WAH_FILL_FLAG | WAH_FILL_ONE | (cnt - 1u);
            } else {
                dst->len--;
            }
            if (!wah_append_chunk31(dst, mask)) return false;
        } else if (!(last & WAH_FILL_FLAG)) {
            uint32_t masked = last & mask;
            if (masked == 0u) {
                dst->len--;
                if (!wah_append_fill(dst, 0u, 1u)) return false;
            } else {
                dst->words[dst->len - 1] = masked;
            }
        }
    }

    return true;
}

uint32_t wah_popcount(const WahBitmap *bm) {
    uint32_t total = 0;
    uint32_t row_pos = 0;

    for (size_t i = 0; i < bm->len; i++) {
        uint32_t w = bm->words[i];
        if (w & WAH_FILL_FLAG) {
            uint32_t cnt = w & WAH_FILL_MAX;
            uint32_t bits = cnt * WAH_WORD_BITS;
            uint32_t valid = bits;
            if (row_pos + valid > bm->num_bits) {
                valid = bm->num_bits > row_pos ? (bm->num_bits - row_pos) : 0u;
            }
            if (w & WAH_FILL_ONE) {
                total += valid;
            }
            row_pos += bits;
        } else {
            uint32_t lit = w & WAH_LIT_MASK;
            uint32_t rem = bm->num_bits > row_pos ? (bm->num_bits - row_pos) : 0u;
            if (rem < WAH_WORD_BITS) {
                lit &= (1u << rem) - 1u;
            }
            total += popcount32(lit);
            row_pos += WAH_WORD_BITS;
        }
    }
    return total;
}

uint32_t wah_extract_rows(const WahBitmap *bm, uint32_t *out_rows, uint32_t max_rows) {
    uint32_t emitted = 0;
    uint32_t total = 0;
    uint32_t row_pos = 0;

    for (size_t i = 0; i < bm->len && row_pos < bm->num_bits; i++) {
        uint32_t w = bm->words[i];
        if (w & WAH_FILL_FLAG) {
            uint32_t cnt = w & WAH_FILL_MAX;
            uint32_t span = cnt * WAH_WORD_BITS;
            if (w & WAH_FILL_ONE) {
                uint32_t end = row_pos + span;
                if (end > bm->num_bits) end = bm->num_bits;
                for (uint32_t r = row_pos; r < end; r++) {
                    if (out_rows && emitted < max_rows) {
                        out_rows[emitted++] = r;
                    }
                    total++;
                }
            }
            row_pos += span;
        } else {
            uint32_t lit = w & WAH_LIT_MASK;
            uint32_t rem = bm->num_bits - row_pos;
            uint32_t limit = rem < WAH_WORD_BITS ? rem : WAH_WORD_BITS;
            for (uint32_t b = 0; b < limit; b++) {
                if ((lit >> b) & 1u) {
                    if (out_rows && emitted < max_rows) {
                        out_rows[emitted++] = row_pos + b;
                    }
                    total++;
                }
            }
            row_pos += WAH_WORD_BITS;
        }
    }
    return total;
}

bool wah_equals_dense(const WahBitmap *bm, const uint64_t *dense_words, uint32_t num_bits) {
    if (bm->num_bits != num_bits) return false;
    uint32_t row_pos = 0;

    for (size_t i = 0; i < bm->len; i++) {
        uint32_t w = bm->words[i];
        if (w & WAH_FILL_FLAG) {
            uint32_t cnt = w & WAH_FILL_MAX;
            uint32_t fill_bit = (w & WAH_FILL_ONE) ? 1u : 0u;
            uint32_t span = cnt * WAH_WORD_BITS;
            uint32_t end = row_pos + span;
            if (end > num_bits) end = num_bits;
            for (uint32_t r = row_pos; r < end; r++) {
                if (read_dense_bit(dense_words, r) != fill_bit) return false;
            }
            row_pos += span;
        } else {
            uint32_t lit = w & WAH_LIT_MASK;
            uint32_t end = row_pos + WAH_WORD_BITS;
            if (end > num_bits) end = num_bits;
            for (uint32_t r = row_pos; r < end; r++) {
                uint32_t b = r - row_pos;
                if (read_dense_bit(dense_words, r) != ((lit >> b) & 1u)) return false;
            }
            row_pos += WAH_WORD_BITS;
        }
    }
    return row_pos >= num_bits;
}
