#ifndef RLP_H
#define RLP_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#define RLP_MAX_DEPTH 32

typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t len;
    size_t stack[RLP_MAX_DEPTH];
    size_t depth;
    bool err;
} rlp_enc_t;

typedef enum {
    RLP_BYTES = 0,
    RLP_LIST  = 1
} rlp_kind_t;

typedef struct rlp_node {
    rlp_kind_t kind;
    const uint8_t *data;
    size_t len;
    struct rlp_node **children;
    size_t child_count;
} rlp_node_t;

void rlp_enc_init(rlp_enc_t *enc, uint8_t *buf, size_t cap);
void rlp_enc_bytes(rlp_enc_t *enc, const uint8_t *data, size_t len);
void rlp_enc_u64(rlp_enc_t *enc, uint64_t val);
void rlp_enc_u256_be(rlp_enc_t *enc, const uint8_t be32[32]);
void rlp_enc_begin_list(rlp_enc_t *enc);
void rlp_enc_end_list(rlp_enc_t *enc);
void rlp_enc_node(rlp_enc_t *enc, const rlp_node_t *node);

bool rlp_decode_canonical(const uint8_t *src, size_t src_len, rlp_node_t **out_root);
bool rlp_decode_u64(const rlp_node_t *node, uint64_t *out_val);

#endif
