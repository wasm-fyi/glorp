#include "paq8.h"

void paq_arith_init_encode(ArithCoder *ac, uint8_t *buf, size_t cap) {
    ac->x1 = 0U;
    ac->x2 = 0xFFFFFFFFU;
    ac->x = 0U;
    ac->buf = buf;
    ac->pos = 0;
    ac->cap = cap;
    ac->overflow = false;
}

void paq_arith_init_decode(ArithCoder *ac, uint8_t *buf, size_t len) {
    ac->x1 = 0U;
    ac->x2 = 0xFFFFFFFFU;
    ac->x = 0U;
    ac->buf = buf;
    ac->pos = 0;
    ac->cap = len;
    ac->overflow = false;
    for (int i = 0; i < 4; i++) {
        uint8_t b = (ac->pos < ac->cap) ? ac->buf[ac->pos++] : 0U;
        ac->x = (ac->x << 8) | (uint32_t)b;
    }
}

/* Tail-recursive byte normalization for arithmetic encoder (Wasm 3.0 tail-call) */
static void arith_enc_norm_tail(ArithCoder *ac, uint64_t *norm_cnt) {
    if (((ac->x1 ^ ac->x2) & 0xFF000000U) != 0U) {
        return;
    }
    if (ac->pos < ac->cap) {
        ac->buf[ac->pos++] = (uint8_t)(ac->x2 >> 24);
    } else {
        ac->overflow = true;
    }
    ac->x1 <<= 8;
    ac->x2 = (ac->x2 << 8) | 0xFFU;
    (*norm_cnt)++;
    __attribute__((musttail)) return arith_enc_norm_tail(ac, norm_cnt);
}

/* Tail-recursive byte normalization for arithmetic decoder (Wasm 3.0 tail-call) */
static void arith_dec_norm_tail(ArithCoder *ac, uint64_t *norm_cnt) {
    if (((ac->x1 ^ ac->x2) & 0xFF000000U) != 0U) {
        return;
    }
    ac->x1 <<= 8;
    ac->x2 = (ac->x2 << 8) | 0xFFU;
    uint8_t b = (ac->pos < ac->cap) ? ac->buf[ac->pos++] : 0U;
    ac->x = (ac->x << 8) | (uint32_t)b;
    (*norm_cnt)++;
    __attribute__((musttail)) return arith_dec_norm_tail(ac, norm_cnt);
}

static inline uint32_t arith_split(uint32_t x1, uint32_t x2, uint32_t p) {
    uint32_t range = x2 - x1;
    uint32_t xmid = x1 + (range >> 12) * p + (((range & 0xFFFU) * p) >> 12);
    if (xmid < x1) xmid = x1;
    if (xmid >= x2) xmid = x2 - 1U;
    return xmid;
}

void paq_arith_flush(ArithCoder *ac) {
    for (int i = 0; i < 4; i++) {
        if (ac->pos < ac->cap) {
            ac->buf[ac->pos++] = (uint8_t)(ac->x1 >> 24);
        } else {
            ac->overflow = true;
        }
        ac->x1 <<= 8;
    }
}

/* Mutually tail-recursive bit encoder + normalizer (guarantees Wasm 3.0 return_call) */
static __attribute__((noinline)) void encode_byte_bits_tail(Paq8Engine *e, uint8_t byte_val, int bit_idx);
static __attribute__((noinline)) void encode_byte_norm_tail(Paq8Engine *e, uint8_t byte_val, int bit_idx) {
    ArithCoder *ac = &e->coder;
    while (((ac->x1 ^ ac->x2) & 0xFF000000U) == 0U) {
        if (ac->pos < ac->cap) {
            ac->buf[ac->pos++] = (uint8_t)(ac->x2 >> 24);
        } else {
            ac->overflow = true;
        }
        ac->x1 <<= 8;
        ac->x2 = (ac->x2 << 8) | 0xFFU;
        e->total_norm_bytes++;
    }
    __attribute__((musttail)) return encode_byte_bits_tail(e, byte_val, bit_idx);
}

static __attribute__((noinline)) void encode_byte_bits_tail(Paq8Engine *e, uint8_t byte_val, int bit_idx) {
    if (bit_idx < 0) {
        paq_models_finish_byte(e, byte_val);
        return;
    }
    uint32_t y = (uint32_t)((byte_val >> bit_idx) & 1U);
    paq_models_predict(e);
    uint32_t p = paq_mixer_predict(e);

    uint32_t xmid = arith_split(e->coder.x1, e->coder.x2, p);
    if (y != 0U) {
        e->coder.x2 = xmid;
    } else {
        e->coder.x1 = xmid + 1U;
    }

    paq_mixer_update(e, y, p);
    paq_models_update_bit(e, y);

    __attribute__((musttail)) return encode_byte_norm_tail(e, byte_val, bit_idx - 1);
}

/* Mutually tail-recursive bit decoder + normalizer (guarantees Wasm 3.0 return_call) */
static __attribute__((noinline)) uint8_t decode_byte_bits_tail(Paq8Engine *e, uint8_t acc, int bit_idx);
static __attribute__((noinline)) uint8_t decode_byte_norm_tail(Paq8Engine *e, uint8_t acc, int bit_idx) {
    ArithCoder *ac = &e->coder;
    while (((ac->x1 ^ ac->x2) & 0xFF000000U) == 0U) {
        ac->x1 <<= 8;
        ac->x2 = (ac->x2 << 8) | 0xFFU;
        uint8_t b = (ac->pos < ac->cap) ? ac->buf[ac->pos++] : 0U;
        ac->x = (ac->x << 8) | (uint32_t)b;
        e->total_norm_bytes++;
    }
    __attribute__((musttail)) return decode_byte_bits_tail(e, acc, bit_idx);
}

static __attribute__((noinline)) uint8_t decode_byte_bits_tail(Paq8Engine *e, uint8_t acc, int bit_idx) {
    if (bit_idx < 0) {
        paq_models_finish_byte(e, acc);
        return acc;
    }
    paq_models_predict(e);
    uint32_t p = paq_mixer_predict(e);

    uint32_t xmid = arith_split(e->coder.x1, e->coder.x2, p);
    uint32_t y;
    if (e->coder.x <= xmid) {
        y = 1U;
        e->coder.x2 = xmid;
    } else {
        y = 0U;
        e->coder.x1 = xmid + 1U;
    }

    paq_mixer_update(e, y, p);
    paq_models_update_bit(e, y);

    __attribute__((musttail)) return decode_byte_norm_tail(e, (uint8_t)((acc << 1) | (uint8_t)y), bit_idx - 1);
}

size_t paq_compress_block(Paq8Engine *e, const uint8_t *in, size_t in_len, uint8_t *out, size_t out_cap) {
    paq_engine_reset(e);
    paq_arith_init_encode(&e->coder, out, out_cap);

    for (size_t i = 0; i < in_len; i++) {
        encode_byte_bits_tail(e, in[i], 7);
        if (e->coder.overflow) return 0;
    }
    paq_arith_flush(&e->coder);
    return e->coder.overflow ? 0 : e->coder.pos;
}

bool paq_decompress_block(Paq8Engine *e, uint8_t *comp, size_t comp_len, uint8_t *out, size_t out_len) {
    paq_engine_reset(e);
    paq_arith_init_decode(&e->coder, comp, comp_len);

    for (size_t i = 0; i < out_len; i++) {
        out[i] = decode_byte_bits_tail(e, 0U, 7);
    }
    return true;
}
