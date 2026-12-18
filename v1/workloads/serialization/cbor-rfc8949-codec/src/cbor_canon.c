#include "cbor.h"
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint8_t *key_bytes;
    size_t key_len;
    const cbor_value_t *val;
} canon_kv_t;

static int canon_kv_cmp(const void *pa, const void *pb) {
    const canon_kv_t *a = (const canon_kv_t *)pa;
    const canon_kv_t *b = (const canon_kv_t *)pb;
    /* RFC 8949 §4.2.1 Deterministic Encoding: shorter encoded key first, then lexicographical */
    if (a->key_len != b->key_len) {
        return a->key_len < b->key_len ? -1 : 1;
    }
    if (a->key_len == 0) return 0;
    return memcmp(a->key_bytes, b->key_bytes, a->key_len);
}

static cbor_err_t encode_float_shortest(double v, cbor_buf_t *out) {
    bool exact16 = false;
    uint16_t f16 = cbor_f64_to_f16_exact(v, &exact16);
    if (exact16) {
        uint8_t b[3] = { 0xF9U, (uint8_t)(f16 >> 8), (uint8_t)f16 };
        return cbor_buf_write(out, b, 3) ? CBOR_OK : CBOR_ERR_OOM;
    }

    float f32 = (float)v;
    double back = (double)f32;
    uint64_t b_orig, b_back;
    memcpy(&b_orig, &v, 8);
    memcpy(&b_back, &back, 8);
    if (b_orig == b_back) {
        uint32_t u32;
        memcpy(&u32, &f32, 4);
        uint8_t b[5] = {
            0xFAU,
            (uint8_t)(u32 >> 24), (uint8_t)(u32 >> 16), (uint8_t)(u32 >> 8), (uint8_t)u32
        };
        return cbor_buf_write(out, b, 5) ? CBOR_OK : CBOR_ERR_OOM;
    }

    uint8_t b[9] = {
        0xFBU,
        (uint8_t)(b_orig >> 56), (uint8_t)(b_orig >> 48), (uint8_t)(b_orig >> 40), (uint8_t)(b_orig >> 32),
        (uint8_t)(b_orig >> 24), (uint8_t)(b_orig >> 16), (uint8_t)(b_orig >> 8), (uint8_t)b_orig
    };
    return cbor_buf_write(out, b, 9) ? CBOR_OK : CBOR_ERR_OOM;
}

cbor_err_t cbor_encode_canonical(const cbor_value_t *val, cbor_buf_t *out) {
    if (!val) return CBOR_ERR_BAD_AI;
    switch (val->kind) {
        case CBOR_VAL_UINT:
            return cbor_encode_head(out, CBOR_MAJ_UINT, val->u.uval);
        case CBOR_VAL_NINT:
            return cbor_encode_head(out, CBOR_MAJ_NINT, val->u.uval);
        case CBOR_VAL_BYTES: {
            cbor_err_t err = cbor_encode_head(out, CBOR_MAJ_BYTES, val->u.bytes.len);
            if (err != CBOR_OK) return err;
            return cbor_buf_write(out, val->u.bytes.data, val->u.bytes.len) ? CBOR_OK : CBOR_ERR_OOM;
        }
        case CBOR_VAL_TEXT: {
            cbor_err_t err = cbor_encode_head(out, CBOR_MAJ_TEXT, val->u.bytes.len);
            if (err != CBOR_OK) return err;
            return cbor_buf_write(out, val->u.bytes.data, val->u.bytes.len) ? CBOR_OK : CBOR_ERR_OOM;
        }
        case CBOR_VAL_ARRAY: {
            cbor_err_t err = cbor_encode_head(out, CBOR_MAJ_ARRAY, val->u.array.len);
            if (err != CBOR_OK) return err;
            for (size_t i = 0; i < val->u.array.len; i++) {
                err = cbor_encode_canonical(val->u.array.items[i], out);
                if (err != CBOR_OK) return err;
            }
            return CBOR_OK;
        }
        case CBOR_VAL_MAP: {
            size_t n = val->u.map.len;
            cbor_err_t err = cbor_encode_head(out, CBOR_MAJ_MAP, n);
            if (err != CBOR_OK || n == 0) return err;

            canon_kv_t *items = (canon_kv_t *)calloc(n, sizeof(canon_kv_t));
            if (!items) return CBOR_ERR_OOM;

            for (size_t i = 0; i < n; i++) {
                cbor_buf_t kb;
                cbor_buf_init(&kb, 32);
                err = cbor_encode_canonical(val->u.map.entries[i].key, &kb);
                if (err != CBOR_OK) return err;
                items[i].key_bytes = kb.buf;
                items[i].key_len = kb.len;
                items[i].val = val->u.map.entries[i].val;
            }

            qsort(items, n, sizeof(canon_kv_t), canon_kv_cmp);

            for (size_t i = 1; i < n; i++) {
                if (items[i - 1].key_len == items[i].key_len &&
                    memcmp(items[i - 1].key_bytes, items[i].key_bytes, items[i].key_len) == 0) {
                    return CBOR_ERR_DUP_KEY;
                }
            }

            for (size_t i = 0; i < n; i++) {
                if (!cbor_buf_write(out, items[i].key_bytes, items[i].key_len)) return CBOR_ERR_OOM;
                err = cbor_encode_canonical(items[i].val, out);
                if (err != CBOR_OK) return err;
            }
            return CBOR_OK;
        }
        case CBOR_VAL_TAG: {
            cbor_err_t err = cbor_encode_head(out, CBOR_MAJ_TAG, val->u.tagged.tag);
            if (err != CBOR_OK) return err;
            return cbor_encode_canonical(val->u.tagged.inner, out);
        }
        case CBOR_VAL_BOOL:
            return cbor_buf_push(out, val->u.bval ? 0xF5U : 0xF4U) ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_VAL_NULL:
            return cbor_buf_push(out, 0xF6U) ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_VAL_UNDEFINED:
            return cbor_buf_push(out, 0xF7U) ? CBOR_OK : CBOR_ERR_OOM;
        case CBOR_VAL_SIMPLE:
            return cbor_encode_head(out, CBOR_MAJ_SIMPLE, val->u.uval);
        case CBOR_VAL_FLOAT:
            return encode_float_shortest(val->u.fval, out);
    }
    return CBOR_ERR_BAD_AI;
}
