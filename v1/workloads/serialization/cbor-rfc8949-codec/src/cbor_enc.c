#include "cbor.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>

void cbor_buf_init(cbor_buf_t *b, size_t init_cap) {
    b->cap = init_cap > 0 ? init_cap : 64;
    b->buf = (uint8_t *)malloc(b->cap);
    b->len = 0;
}

static bool cbor_buf_ensure(cbor_buf_t *b, size_t extra) {
    if (b->len + extra <= b->cap) return true;
    size_t ncap = b->cap * 2;
    while (ncap < b->len + extra) ncap *= 2;
    uint8_t *nb = (uint8_t *)realloc(b->buf, ncap);
    if (!nb) return false;
    b->buf = nb;
    b->cap = ncap;
    return true;
}

bool cbor_buf_push(cbor_buf_t *b, uint8_t byte) {
    if (!cbor_buf_ensure(b, 1)) return false;
    b->buf[b->len++] = byte;
    return true;
}

bool cbor_buf_write(cbor_buf_t *b, const void *src, size_t n) {
    if (n == 0) return true;
    if (!cbor_buf_ensure(b, n)) return false;
    memcpy(b->buf + b->len, src, n);
    b->len += n;
    return true;
}

static cbor_value_t *alloc_val(cbor_val_kind_t kind) {
    cbor_value_t *v = (cbor_value_t *)calloc(1, sizeof(cbor_value_t));
    if (v) v->kind = kind;
    return v;
}

cbor_value_t *cbor_new_uint(uint64_t val) {
    cbor_value_t *v = alloc_val(CBOR_VAL_UINT);
    if (v) v->u.uval = val;
    return v;
}

cbor_value_t *cbor_new_nint(uint64_t raw_arg) {
    cbor_value_t *v = alloc_val(CBOR_VAL_NINT);
    if (v) v->u.uval = raw_arg;
    return v;
}

cbor_value_t *cbor_new_bytes(const uint8_t *data, size_t len) {
    cbor_value_t *v = alloc_val(CBOR_VAL_BYTES);
    if (!v) return NULL;
    v->u.bytes.len = len;
    if (len > 0) {
        v->u.bytes.data = (uint8_t *)malloc(len);
        if (!v->u.bytes.data) return NULL;
        memcpy(v->u.bytes.data, data, len);
    }
    return v;
}

cbor_value_t *cbor_new_text(const char *s, size_t len) {
    cbor_value_t *v = alloc_val(CBOR_VAL_TEXT);
    if (!v) return NULL;
    v->u.bytes.len = len;
    v->u.bytes.data = (uint8_t *)malloc(len + 1);
    if (!v->u.bytes.data) return NULL;
    if (len > 0) memcpy(v->u.bytes.data, s, len);
    v->u.bytes.data[len] = '\0';
    return v;
}

cbor_value_t *cbor_new_array(size_t cap) {
    cbor_value_t *v = alloc_val(CBOR_VAL_ARRAY);
    if (!v) return NULL;
    if (cap > 0) {
        v->u.array.items = (cbor_value_t **)calloc(cap, sizeof(cbor_value_t *));
    }
    return v;
}

cbor_value_t *cbor_new_map(size_t cap) {
    cbor_value_t *v = alloc_val(CBOR_VAL_MAP);
    if (!v) return NULL;
    if (cap > 0) {
        v->u.map.entries = (cbor_kv_t *)calloc(cap, sizeof(cbor_kv_t));
    }
    return v;
}

cbor_value_t *cbor_new_tag(uint64_t tag, cbor_value_t *inner) {
    cbor_value_t *v = alloc_val(CBOR_VAL_TAG);
    if (v) {
        v->u.tagged.tag = tag;
        v->u.tagged.inner = inner;
    }
    return v;
}

cbor_value_t *cbor_new_bool(bool b) {
    cbor_value_t *v = alloc_val(CBOR_VAL_BOOL);
    if (v) v->u.bval = b;
    return v;
}

cbor_value_t *cbor_new_null(void) { return alloc_val(CBOR_VAL_NULL); }
cbor_value_t *cbor_new_undefined(void) { return alloc_val(CBOR_VAL_UNDEFINED); }

cbor_value_t *cbor_new_float(double f) {
    cbor_value_t *v = alloc_val(CBOR_VAL_FLOAT);
    if (v) v->u.fval = f;
    return v;
}

void cbor_array_push(cbor_value_t *arr, cbor_value_t *item) {
    size_t n = arr->u.array.len;
    arr->u.array.items = (cbor_value_t **)realloc(arr->u.array.items, (n + 1) * sizeof(cbor_value_t *));
    arr->u.array.items[n] = item;
    arr->u.array.len = n + 1;
}

void cbor_map_put(cbor_value_t *map, cbor_value_t *key, cbor_value_t *val) {
    size_t n = map->u.map.len;
    map->u.map.entries = (cbor_kv_t *)realloc(map->u.map.entries, (n + 1) * sizeof(cbor_kv_t));
    map->u.map.entries[n].key = key;
    map->u.map.entries[n].val = val;
    map->u.map.len = n + 1;
}

bool cbor_value_equal(const cbor_value_t *a, const cbor_value_t *b) {
    if (a == b) return true;
    if (!a || !b || a->kind != b->kind) return false;
    switch (a->kind) {
        case CBOR_VAL_UINT:
        case CBOR_VAL_NINT:
        case CBOR_VAL_SIMPLE:
            return a->u.uval == b->u.uval;
        case CBOR_VAL_BOOL:
            return a->u.bval == b->u.bval;
        case CBOR_VAL_NULL:
        case CBOR_VAL_UNDEFINED:
            return true;
        case CBOR_VAL_FLOAT: {
            uint64_t ba, bb;
            memcpy(&ba, &a->u.fval, 8);
            memcpy(&bb, &b->u.fval, 8);
            /* Treat canonical quiet NaN bits or bit-equal floats as equal */
            if ((ba & 0x7FF0000000000000ULL) == 0x7FF0000000000000ULL && (ba & 0x000FFFFFFFFFFFFFULL) != 0 &&
                (bb & 0x7FF0000000000000ULL) == 0x7FF0000000000000ULL && (bb & 0x000FFFFFFFFFFFFFULL) != 0) {
                return true;
            }
            return ba == bb;
        }
        case CBOR_VAL_BYTES:
        case CBOR_VAL_TEXT:
            return a->u.bytes.len == b->u.bytes.len &&
                   (a->u.bytes.len == 0 || memcmp(a->u.bytes.data, b->u.bytes.data, a->u.bytes.len) == 0);
        case CBOR_VAL_TAG:
            return a->u.tagged.tag == b->u.tagged.tag && cbor_value_equal(a->u.tagged.inner, b->u.tagged.inner);
        case CBOR_VAL_ARRAY:
            if (a->u.array.len != b->u.array.len) return false;
            for (size_t i = 0; i < a->u.array.len; i++) {
                if (!cbor_value_equal(a->u.array.items[i], b->u.array.items[i])) return false;
            }
            return true;
        case CBOR_VAL_MAP:
            if (a->u.map.len != b->u.map.len) return false;
            for (size_t i = 0; i < a->u.map.len; i++) {
                if (!cbor_value_equal(a->u.map.entries[i].key, b->u.map.entries[i].key) ||
                    !cbor_value_equal(a->u.map.entries[i].val, b->u.map.entries[i].val)) {
                    return false;
                }
            }
            return true;
    }
    return false;
}

cbor_err_t cbor_encode_head(cbor_buf_t *out, cbor_major_t maj, uint64_t arg) {
    uint8_t top = (uint8_t)(((uint8_t)maj) << 5);
    if (arg < 24) {
        return cbor_buf_push(out, top | (uint8_t)arg) ? CBOR_OK : CBOR_ERR_OOM;
    } else if (arg <= 0xFF) {
        uint8_t b[2] = { (uint8_t)(top | 24), (uint8_t)arg };
        return cbor_buf_write(out, b, 2) ? CBOR_OK : CBOR_ERR_OOM;
    } else if (arg <= 0xFFFF) {
        uint8_t b[3] = { (uint8_t)(top | 25), (uint8_t)(arg >> 8), (uint8_t)arg };
        return cbor_buf_write(out, b, 3) ? CBOR_OK : CBOR_ERR_OOM;
    } else if (arg <= 0xFFFFFFFFULL) {
        uint8_t b[5] = {
            (uint8_t)(top | 26),
            (uint8_t)(arg >> 24), (uint8_t)(arg >> 16), (uint8_t)(arg >> 8), (uint8_t)arg
        };
        return cbor_buf_write(out, b, 5) ? CBOR_OK : CBOR_ERR_OOM;
    } else {
        uint8_t b[9] = {
            (uint8_t)(top | 27),
            (uint8_t)(arg >> 56), (uint8_t)(arg >> 48), (uint8_t)(arg >> 40), (uint8_t)(arg >> 32),
            (uint8_t)(arg >> 24), (uint8_t)(arg >> 16), (uint8_t)(arg >> 8), (uint8_t)arg
        };
        return cbor_buf_write(out, b, 9) ? CBOR_OK : CBOR_ERR_OOM;
    }
}

uint16_t cbor_f64_to_f16_exact(double v, bool *exact) {
    uint64_t bits;
    memcpy(&bits, &v, 8);
    uint16_t sign = (uint16_t)((bits >> 48) & 0x8000U);
    uint32_t exp64 = (uint32_t)((bits >> 52) & 0x7FFU);
    uint64_t mant64 = bits & 0x000FFFFFFFFFFFFFULL;

    if (exp64 == 0x7FFU) {
        if (mant64 != 0) {
            *exact = true; /* Canonical quiet NaN */
            return 0x7E00U;
        }
        *exact = true;
        return (uint16_t)(sign | 0x7C00U);
    }
    if (exp64 == 0) {
        if (mant64 == 0) {
            *exact = true;
            return sign;
        }
        *exact = false;
        return 0;
    }

    int32_t exp = (int32_t)exp64 - 1023;
    if (exp >= -14 && exp <= 15) {
        /* Normal float16: lower 42 mantissa bits must be zero for exactness */
        if ((mant64 & ((1ULL << 42) - 1)) != 0) {
            *exact = false;
            return 0;
        }
        *exact = true;
        uint16_t exp16 = (uint16_t)(exp + 15);
        uint16_t mant16 = (uint16_t)(mant64 >> 42);
        return (uint16_t)(sign | (exp16 << 10) | mant16);
    }
    if (exp >= -24 && exp <= -15) {
        /* Subnormal float16 */
        int shift = -14 - exp;
        uint64_t full = (1ULL << 52) | mant64;
        int drop = 42 + shift;
        if ((full & ((1ULL << drop) - 1)) != 0) {
            *exact = false;
            return 0;
        }
        *exact = true;
        return (uint16_t)(sign | (uint16_t)(full >> drop));
    }
    *exact = false;
    return 0;
}

double cbor_f16_to_f64(uint16_t h) {
    uint64_t sign = ((uint64_t)(h & 0x8000U)) << 48;
    uint32_t exp16 = (h >> 10) & 0x1FU;
    uint64_t mant16 = h & 0x03FFU;
    uint64_t bits = 0;

    if (exp16 == 0) {
        if (mant16 == 0) {
            bits = sign;
        } else {
            int shift = 0;
            while ((mant16 & 0x0400U) == 0) {
                mant16 <<= 1;
                shift++;
            }
            mant16 &= 0x03FFU;
            uint64_t exp64 = (uint64_t)(1023 - 14 - shift);
            bits = sign | (exp64 << 52) | (mant16 << 42);
        }
    } else if (exp16 == 0x1FU) {
        if (mant16 == 0) {
            bits = sign | (0x7FFULL << 52);
        } else {
            bits = 0x7FF8000000000000ULL;
        }
    } else {
        uint64_t exp64 = (uint64_t)(exp16 - 15 + 1023);
        bits = sign | (exp64 << 52) | (mant16 << 42);
    }

    double out;
    memcpy(&out, &bits, 8);
    return out;
}

cbor_err_t cbor_encode_indefinite_demo(const cbor_value_t *val, cbor_buf_t *out) {
    if (val->kind == CBOR_VAL_ARRAY) {
        if (!cbor_buf_push(out, 0x9FU)) return CBOR_ERR_OOM;
        for (size_t i = 0; i < val->u.array.len; i++) {
            cbor_err_t err = cbor_encode_canonical(val->u.array.items[i], out);
            if (err != CBOR_OK) return err;
        }
        return cbor_buf_push(out, 0xFFU) ? CBOR_OK : CBOR_ERR_OOM;
    }
    if (val->kind == CBOR_VAL_MAP) {
        if (!cbor_buf_push(out, 0xBFU)) return CBOR_ERR_OOM;
        for (size_t i = 0; i < val->u.map.len; i++) {
            cbor_err_t err = cbor_encode_canonical(val->u.map.entries[i].key, out);
            if (err != CBOR_OK) return err;
            err = cbor_encode_canonical(val->u.map.entries[i].val, out);
            if (err != CBOR_OK) return err;
        }
        return cbor_buf_push(out, 0xFFU) ? CBOR_OK : CBOR_ERR_OOM;
    }
    if (val->kind == CBOR_VAL_BYTES || val->kind == CBOR_VAL_TEXT) {
        uint8_t start = val->kind == CBOR_VAL_BYTES ? 0x5FU : 0x7FU;
        cbor_major_t maj = val->kind == CBOR_VAL_BYTES ? CBOR_MAJ_BYTES : CBOR_MAJ_TEXT;
        if (!cbor_buf_push(out, start)) return CBOR_ERR_OOM;
        size_t pos = 0;
        size_t len = val->u.bytes.len;
        while (pos < len) {
            size_t chunk = (len - pos) > 5 ? 5 : (len - pos);
            /* Avoid splitting UTF-8 multi-byte sequences on text chunks */
            if (val->kind == CBOR_VAL_TEXT) {
                while (chunk < (len - pos) && (val->u.bytes.data[pos + chunk] & 0xC0U) == 0x80U) {
                    chunk++;
                }
            }
            cbor_err_t err = cbor_encode_head(out, maj, chunk);
            if (err != CBOR_OK) return err;
            if (!cbor_buf_write(out, val->u.bytes.data + pos, chunk)) return CBOR_ERR_OOM;
            pos += chunk;
        }
        return cbor_buf_push(out, 0xFFU) ? CBOR_OK : CBOR_ERR_OOM;
    }
    return cbor_encode_canonical(val, out);
}
