#ifndef CBOR_H
#define CBOR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    CBOR_MAJ_UINT = 0,
    CBOR_MAJ_NINT = 1,
    CBOR_MAJ_BYTES = 2,
    CBOR_MAJ_TEXT = 3,
    CBOR_MAJ_ARRAY = 4,
    CBOR_MAJ_MAP = 5,
    CBOR_MAJ_TAG = 6,
    CBOR_MAJ_SIMPLE = 7
} cbor_major_t;

typedef enum {
    CBOR_VAL_UINT = 0,
    CBOR_VAL_NINT = 1, /* value stored as (-1 - nint_arg) i.e. raw arg */
    CBOR_VAL_BYTES,
    CBOR_VAL_TEXT,
    CBOR_VAL_ARRAY,
    CBOR_VAL_MAP,
    CBOR_VAL_TAG,
    CBOR_VAL_BOOL,
    CBOR_VAL_NULL,
    CBOR_VAL_UNDEFINED,
    CBOR_VAL_SIMPLE,
    CBOR_VAL_FLOAT
} cbor_val_kind_t;

typedef struct cbor_value cbor_value_t;

typedef struct {
    cbor_value_t *key;
    cbor_value_t *val;
} cbor_kv_t;

struct cbor_value {
    cbor_val_kind_t kind;
    union {
        uint64_t uval; /* used for UINT, NINT arg, TAG number, SIMPLE code */
        bool bval;
        double fval;
        struct {
            uint8_t *data;
            size_t len;
        } bytes;
        struct {
            cbor_value_t **items;
            size_t len;
        } array;
        struct {
            cbor_kv_t *entries;
            size_t len;
        } map;
        struct {
            uint64_t tag;
            cbor_value_t *inner;
        } tagged;
    } u;
};

typedef enum {
    CBOR_OK = 0,
    CBOR_ERR_EOF,
    CBOR_ERR_TRAILING,
    CBOR_ERR_BAD_AI,
    CBOR_ERR_INDEF_MISMATCH,
    CBOR_ERR_UNEXPECTED_BREAK,
    CBOR_ERR_INVALID_UTF8,
    CBOR_ERR_DEPTH,
    CBOR_ERR_DUP_KEY,
    CBOR_ERR_NON_CANONICAL_ORDER,
    CBOR_ERR_NON_CANONICAL_INT,
    CBOR_ERR_NON_CANONICAL_FLOAT,
    CBOR_ERR_OOM
} cbor_err_t;

typedef struct {
    uint8_t *buf;
    size_t len;
    size_t cap;
} cbor_buf_t;

/* Buffer helpers */
void cbor_buf_init(cbor_buf_t *b, size_t init_cap);
bool cbor_buf_push(cbor_buf_t *b, uint8_t byte);
bool cbor_buf_write(cbor_buf_t *b, const void *src, size_t n);

/* IEEE 754 float16 <-> float64 helpers */
uint16_t cbor_f64_to_f16_exact(double v, bool *exact);
double cbor_f16_to_f64(uint16_t h);

/* DOM constructors */
cbor_value_t *cbor_new_uint(uint64_t v);
cbor_value_t *cbor_new_nint(uint64_t raw_arg);
cbor_value_t *cbor_new_bytes(const uint8_t *data, size_t len);
cbor_value_t *cbor_new_text(const char *s, size_t len);
cbor_value_t *cbor_new_array(size_t cap);
cbor_value_t *cbor_new_map(size_t cap);
cbor_value_t *cbor_new_tag(uint64_t tag, cbor_value_t *inner);
cbor_value_t *cbor_new_bool(bool b);
cbor_value_t *cbor_new_null(void);
cbor_value_t *cbor_new_undefined(void);
cbor_value_t *cbor_new_float(double v);

void cbor_array_push(cbor_value_t *arr, cbor_value_t *item);
void cbor_map_put(cbor_value_t *map, cbor_value_t *key, cbor_value_t *val);
bool cbor_value_equal(const cbor_value_t *a, const cbor_value_t *b);

/* Encoders */
cbor_err_t cbor_encode_head(cbor_buf_t *out, cbor_major_t maj, uint64_t arg);
cbor_err_t cbor_encode_canonical(const cbor_value_t *val, cbor_buf_t *out);
cbor_err_t cbor_encode_indefinite_demo(const cbor_value_t *val, cbor_buf_t *out);

/* Decoder */
typedef struct {
    bool strict_canonical;
} cbor_dec_opts_t;

cbor_err_t cbor_decode(const uint8_t *data, size_t len, cbor_dec_opts_t opts, cbor_value_t **out);

/* Corpus generator */
cbor_value_t *cbor_build_corpus_doc(uint32_t round, uint64_t *rng);

#endif /* CBOR_H */
