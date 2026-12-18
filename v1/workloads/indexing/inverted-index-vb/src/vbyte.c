#include "index.h"

uint32_t vbyte_encode_u32(uint8_t *dst, uint32_t val) {
    uint32_t n = 0;
    while (val >= 0x80u) {
        dst[n++] = (uint8_t)((val & 0x7Fu) | 0x80u);
        val >>= 7;
    }
    dst[n++] = (uint8_t)val;
    return n;
}

uint32_t vbyte_decode_u32(const uint8_t **ptr) {
    const uint8_t *p = *ptr;
    uint32_t val = 0;
    uint32_t shift = 0;
    while (1) {
        uint8_t b = *p++;
        val |= (uint32_t)(b & 0x7Fu) << shift;
        if ((b & 0x80u) == 0) break;
        shift += 7;
    }
    *ptr = p;
    return val;
}

void cursor_init(PostingCursor *c, const InvertedIndex *idx, const TermEntry *te) {
    c->ptr = idx->blob_arena + te->blob_off;
    c->end = c->ptr + te->blob_len;
    c->idf = te->idf;
    c->upper_bound = te->upper_bound;
    c->cur_doc = 0;
    c->cur_tf = 0;
    c->exhausted = false;
    if (c->ptr >= c->end) {
        c->exhausted = true;
        return;
    }
    uint32_t delta = vbyte_decode_u32(&c->ptr);
    c->cur_tf = vbyte_decode_u32(&c->ptr);
    c->cur_doc = delta;
}

bool cursor_next(PostingCursor *c) {
    if (c->exhausted || c->ptr >= c->end) {
        c->exhausted = true;
        return false;
    }
    uint32_t delta = vbyte_decode_u32(&c->ptr);
    c->cur_tf = vbyte_decode_u32(&c->ptr);
    c->cur_doc += delta + 1u;
    return true;
}

bool cursor_advance_to(PostingCursor *c, uint32_t target_doc) {
    if (c->exhausted) return false;
    while (c->cur_doc < target_doc) {
        if (!cursor_next(c)) return false;
    }
    return true;
}
