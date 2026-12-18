#include "cbor.h"
#include <stdlib.h>
#include <string.h>

#define CBOR_MAX_DEPTH 64

typedef struct {
    const uint8_t *data;
    size_t len;
    size_t pos;
    cbor_dec_opts_t opts;
} dec_ctx_t;

static bool is_valid_utf8(const uint8_t *s, size_t n) {
    size_t i = 0;
    while (i < n) {
        uint8_t c = s[i];
        if (c <= 0x7F) {
            i++;
        } else if ((c & 0xE0) == 0xC0) {
            if (i + 1 >= n || (s[i + 1] & 0xC0) != 0x80 || c < 0xC2) return false;
            i += 2;
        } else if ((c & 0xF0) == 0xE0) {
            if (i + 2 >= n || (s[i + 1] & 0xC0) != 0x80 || (s[i + 2] & 0xC0) != 0x80) return false;
            uint32_t cp = ((uint32_t)(c & 0x0F) << 12) | ((uint32_t)(s[i + 1] & 0x3F) << 6) | (s[i + 2] & 0x3F);
            if (cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF)) return false;
            i += 3;
        } else if ((c & 0xF8) == 0xF0) {
            if (i + 3 >= n || (s[i + 1] & 0xC0) != 0x80 || (s[i + 2] & 0xC0) != 0x80 || (s[i + 3] & 0xC0) != 0x80) return false;
            uint32_t cp = ((uint32_t)(c & 0x07) << 18) | ((uint32_t)(s[i + 1] & 0x3F) << 12) |
                          ((uint32_t)(s[i + 2] & 0x3F) << 6) | (s[i + 3] & 0x3F);
            if (cp < 0x10000 || cp > 0x10FFFF) return false;
            i += 4;
        } else {
            return false;
        }
    }
    return true;
}

static cbor_err_t read_arg(dec_ctx_t *ctx, uint8_t ai, uint64_t *arg_out) {
    if (ai < 24) {
        *arg_out = ai;
        return CBOR_OK;
    }
    if (ai == 24) {
        if (ctx->pos + 1 > ctx->len) return CBOR_ERR_EOF;
        uint64_t v = ctx->data[ctx->pos++];
        if (ctx->opts.strict_canonical && v < 24) return CBOR_ERR_NON_CANONICAL_INT;
        *arg_out = v;
        return CBOR_OK;
    }
    if (ai == 25) {
        if (ctx->pos + 2 > ctx->len) return CBOR_ERR_EOF;
        uint64_t v = ((uint64_t)ctx->data[ctx->pos] << 8) | ctx->data[ctx->pos + 1];
        ctx->pos += 2;
        if (ctx->opts.strict_canonical && v <= 0xFF) return CBOR_ERR_NON_CANONICAL_INT;
        *arg_out = v;
        return CBOR_OK;
    }
    if (ai == 26) {
        if (ctx->pos + 4 > ctx->len) return CBOR_ERR_EOF;
        uint64_t v = ((uint64_t)ctx->data[ctx->pos] << 24) | ((uint64_t)ctx->data[ctx->pos + 1] << 16) |
                     ((uint64_t)ctx->data[ctx->pos + 2] << 8) | ctx->data[ctx->pos + 3];
        ctx->pos += 4;
        if (ctx->opts.strict_canonical && v <= 0xFFFF) return CBOR_ERR_NON_CANONICAL_INT;
        *arg_out = v;
        return CBOR_OK;
    }
    if (ai == 27) {
        if (ctx->pos + 8 > ctx->len) return CBOR_ERR_EOF;
        uint64_t v = ((uint64_t)ctx->data[ctx->pos] << 56) | ((uint64_t)ctx->data[ctx->pos + 1] << 48) |
                     ((uint64_t)ctx->data[ctx->pos + 2] << 40) | ((uint64_t)ctx->data[ctx->pos + 3] << 32) |
                     ((uint64_t)ctx->data[ctx->pos + 4] << 24) | ((uint64_t)ctx->data[ctx->pos + 5] << 16) |
                     ((uint64_t)ctx->data[ctx->pos + 6] << 8) | ctx->data[ctx->pos + 7];
        ctx->pos += 8;
        if (ctx->opts.strict_canonical && v <= 0xFFFFFFFFULL) return CBOR_ERR_NON_CANONICAL_INT;
        *arg_out = v;
        return CBOR_OK;
    }
    return CBOR_ERR_BAD_AI;
}

static cbor_err_t decode_item(dec_ctx_t *ctx, int depth, cbor_value_t **out);

static cbor_err_t decode_indef_string(dec_ctx_t *ctx, cbor_major_t expected_maj, cbor_value_t **out) {
    if (ctx->opts.strict_canonical) return CBOR_ERR_BAD_AI;
    cbor_buf_t acc;
    cbor_buf_init(&acc, 64);

    while (true) {
        if (ctx->pos >= ctx->len) return CBOR_ERR_EOF;
        uint8_t ib = ctx->data[ctx->pos++];
        if (ib == 0xFFU) break;
        cbor_major_t maj = (cbor_major_t)(ib >> 5);
        uint8_t ai = ib & 0x1FU;
        if (maj != expected_maj || ai == 31) return CBOR_ERR_INDEF_MISMATCH;
        uint64_t clen = 0;
        cbor_err_t err = read_arg(ctx, ai, &clen);
        if (err != CBOR_OK) return err;
        if (clen > ctx->len - ctx->pos) return CBOR_ERR_EOF;
        if (!cbor_buf_write(&acc, ctx->data + ctx->pos, (size_t)clen)) return CBOR_ERR_OOM;
        ctx->pos += (size_t)clen;
    }

    if (expected_maj == CBOR_MAJ_TEXT) {
        if (!is_valid_utf8(acc.buf, acc.len)) return CBOR_ERR_INVALID_UTF8;
        *out = cbor_new_text((const char *)acc.buf, acc.len);
    } else {
        *out = cbor_new_bytes(acc.buf, acc.len);
    }
    return *out ? CBOR_OK : CBOR_ERR_OOM;
}

static cbor_err_t decode_item(dec_ctx_t *ctx, int depth, cbor_value_t **out) {
    if (depth > CBOR_MAX_DEPTH) return CBOR_ERR_DEPTH;
    if (ctx->pos >= ctx->len) return CBOR_ERR_EOF;

    uint8_t ib = ctx->data[ctx->pos++];
    if (ib == 0xFFU) return CBOR_ERR_UNEXPECTED_BREAK;

    cbor_major_t maj = (cbor_major_t)(ib >> 5);
    uint8_t ai = ib & 0x1FU;

    if (ai == 31) {
        if (maj == CBOR_MAJ_BYTES || maj == CBOR_MAJ_TEXT) {
            return decode_indef_string(ctx, maj, out);
        }
        if (maj == CBOR_MAJ_ARRAY) {
            if (ctx->opts.strict_canonical) return CBOR_ERR_BAD_AI;
            cbor_value_t *arr = cbor_new_array(8);
            if (!arr) return CBOR_ERR_OOM;
            while (true) {
                if (ctx->pos >= ctx->len) return CBOR_ERR_EOF;
                if (ctx->data[ctx->pos] == 0xFFU) {
                    ctx->pos++;
                    break;
                }
                cbor_value_t *elem = NULL;
                cbor_err_t err = decode_item(ctx, depth + 1, &elem);
                if (err != CBOR_OK) return err;
                cbor_array_push(arr, elem);
            }
            *out = arr;
            return CBOR_OK;
        }
        if (maj == CBOR_MAJ_MAP) {
            if (ctx->opts.strict_canonical) return CBOR_ERR_BAD_AI;
            cbor_value_t *map = cbor_new_map(8);
            if (!map) return CBOR_ERR_OOM;
            while (true) {
                if (ctx->pos >= ctx->len) return CBOR_ERR_EOF;
                if (ctx->data[ctx->pos] == 0xFFU) {
                    ctx->pos++;
                    break;
                }
                cbor_value_t *k = NULL, *v = NULL;
                cbor_err_t err = decode_item(ctx, depth + 1, &k);
                if (err != CBOR_OK) return err;
                err = decode_item(ctx, depth + 1, &v);
                if (err != CBOR_OK) return err;
                cbor_map_put(map, k, v);
            }
            *out = map;
            return CBOR_OK;
        }
        return CBOR_ERR_BAD_AI;
    }

    if (maj == CBOR_MAJ_SIMPLE) {
        if (ai < 20) {
            cbor_value_t *v = (cbor_value_t *)calloc(1, sizeof(cbor_value_t));
            if (!v) return CBOR_ERR_OOM;
            v->kind = CBOR_VAL_SIMPLE;
            v->u.uval = ai;
            *out = v;
            return CBOR_OK;
        }
        if (ai == 20) { *out = cbor_new_bool(false); return *out ? CBOR_OK : CBOR_ERR_OOM; }
        if (ai == 21) { *out = cbor_new_bool(true); return *out ? CBOR_OK : CBOR_ERR_OOM; }
        if (ai == 22) { *out = cbor_new_null(); return *out ? CBOR_OK : CBOR_ERR_OOM; }
        if (ai == 23) { *out = cbor_new_undefined(); return *out ? CBOR_OK : CBOR_ERR_OOM; }
        if (ai == 24) {
            if (ctx->pos >= ctx->len) return CBOR_ERR_EOF;
            uint8_t s = ctx->data[ctx->pos++];
            if (s < 32) return CBOR_ERR_BAD_AI;
            cbor_value_t *v = (cbor_value_t *)calloc(1, sizeof(cbor_value_t));
            if (!v) return CBOR_ERR_OOM;
            v->kind = CBOR_VAL_SIMPLE;
            v->u.uval = s;
            *out = v;
            return CBOR_OK;
        }
        if (ai == 25) {
            if (ctx->pos + 2 > ctx->len) return CBOR_ERR_EOF;
            uint16_t h = (uint16_t)(((uint16_t)ctx->data[ctx->pos] << 8) | ctx->data[ctx->pos + 1]);
            ctx->pos += 2;
            *out = cbor_new_float(cbor_f16_to_f64(h));
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        }
        if (ai == 26) {
            if (ctx->pos + 4 > ctx->len) return CBOR_ERR_EOF;
            uint32_t u = ((uint32_t)ctx->data[ctx->pos] << 24) | ((uint32_t)ctx->data[ctx->pos + 1] << 16) |
                         ((uint32_t)ctx->data[ctx->pos + 2] << 8) | ctx->data[ctx->pos + 3];
            ctx->pos += 4;
            float f32;
            memcpy(&f32, &u, 4);
            double f64 = (double)f32;
            if (ctx->opts.strict_canonical) {
                bool exact16 = false;
                (void)cbor_f64_to_f16_exact(f64, &exact16);
                if (exact16) return CBOR_ERR_NON_CANONICAL_FLOAT;
            }
            *out = cbor_new_float(f64);
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        }
        if (ai == 27) {
            if (ctx->pos + 8 > ctx->len) return CBOR_ERR_EOF;
            uint64_t u = ((uint64_t)ctx->data[ctx->pos] << 56) | ((uint64_t)ctx->data[ctx->pos + 1] << 48) |
                         ((uint64_t)ctx->data[ctx->pos + 2] << 40) | ((uint64_t)ctx->data[ctx->pos + 3] << 32) |
                         ((uint64_t)ctx->data[ctx->pos + 4] << 24) | ((uint64_t)ctx->data[ctx->pos + 5] << 16) |
                         ((uint64_t)ctx->data[ctx->pos + 6] << 8) | ctx->data[ctx->pos + 7];
            ctx->pos += 8;
            double f64;
            memcpy(&f64, &u, 8);
            if (ctx->opts.strict_canonical) {
                bool exact16 = false;
                (void)cbor_f64_to_f16_exact(f64, &exact16);
                if (exact16) return CBOR_ERR_NON_CANONICAL_FLOAT;
                float f32 = (float)f64;
                double back = (double)f32;
                uint64_t b2;
                memcpy(&b2, &back, 8);
                if (b2 == u) return CBOR_ERR_NON_CANONICAL_FLOAT;
            }
            *out = cbor_new_float(f64);
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        }
        return CBOR_ERR_BAD_AI;
    }

    uint64_t arg = 0;
    cbor_err_t err = read_arg(ctx, ai, &arg);
    if (err != CBOR_OK) return err;

    switch (maj) {
        case CBOR_MAJ_UINT:
            *out = cbor_new_uint(arg);
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_MAJ_NINT:
            *out = cbor_new_nint(arg);
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_MAJ_BYTES:
            if (arg > ctx->len - ctx->pos) return CBOR_ERR_EOF;
            *out = cbor_new_bytes(ctx->data + ctx->pos, (size_t)arg);
            ctx->pos += (size_t)arg;
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_MAJ_TEXT:
            if (arg > ctx->len - ctx->pos) return CBOR_ERR_EOF;
            if (!is_valid_utf8(ctx->data + ctx->pos, (size_t)arg)) return CBOR_ERR_INVALID_UTF8;
            *out = cbor_new_text((const char *)(ctx->data + ctx->pos), (size_t)arg);
            ctx->pos += (size_t)arg;
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_MAJ_ARRAY: {
            if (arg > 4096) return CBOR_ERR_OOM;
            cbor_value_t *arr = cbor_new_array((size_t)arg);
            if (!arr) return CBOR_ERR_OOM;
            for (uint64_t i = 0; i < arg; i++) {
                cbor_value_t *elem = NULL;
                err = decode_item(ctx, depth + 1, &elem);
                if (err != CBOR_OK) return err;
                cbor_array_push(arr, elem);
            }
            *out = arr;
            return CBOR_OK;
        }
        case CBOR_MAJ_MAP: {
            if (arg > 4096) return CBOR_ERR_OOM;
            cbor_value_t *map = cbor_new_map((size_t)arg);
            if (!map) return CBOR_ERR_OOM;
            const uint8_t *prev_key = NULL;
            size_t prev_key_len = 0;
            for (uint64_t i = 0; i < arg; i++) {
                size_t k_start = ctx->pos;
                cbor_value_t *k = NULL, *v = NULL;
                err = decode_item(ctx, depth + 1, &k);
                if (err != CBOR_OK) return err;
                size_t k_end = ctx->pos;
                size_t k_len = k_end - k_start;

                if (ctx->opts.strict_canonical && prev_key != NULL) {
                    if (k_len < prev_key_len) return CBOR_ERR_NON_CANONICAL_ORDER;
                    if (k_len == prev_key_len) {
                        int c = memcmp(prev_key, ctx->data + k_start, k_len);
                        if (c == 0) return CBOR_ERR_DUP_KEY;
                        if (c > 0) return CBOR_ERR_NON_CANONICAL_ORDER;
                    }
                }
                prev_key = ctx->data + k_start;
                prev_key_len = k_len;

                err = decode_item(ctx, depth + 1, &v);
                if (err != CBOR_OK) return err;
                cbor_map_put(map, k, v);
            }
            *out = map;
            return CBOR_OK;
        }
        case CBOR_MAJ_TAG: {
            cbor_value_t *inner = NULL;
            err = decode_item(ctx, depth + 1, &inner);
            if (err != CBOR_OK) return err;
            *out = cbor_new_tag(arg, inner);
            return *out ? CBOR_OK : CBOR_ERR_OOM;
        }
        case CBOR_MAJ_SIMPLE:
            break;
    }
    return CBOR_ERR_BAD_AI;
}

cbor_err_t cbor_decode(const uint8_t *data, size_t len, cbor_dec_opts_t opts, cbor_value_t **out) {
    dec_ctx_t ctx = { .data = data, .len = len, .pos = 0, .opts = opts };
    cbor_err_t err = decode_item(&ctx, 0, out);
    if (err != CBOR_OK) return err;
    if (ctx.pos != ctx.len) return CBOR_ERR_TRAILING;
    return CBOR_OK;
}
