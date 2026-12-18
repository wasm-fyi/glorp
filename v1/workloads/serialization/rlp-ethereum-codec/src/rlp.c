#include "rlp.h"
#include "glorp_shim.h"
#include <string.h>

static size_t be_min_bytes_u64(uint64_t v, uint8_t out[8]) {
    if (v == 0) return 0;
    size_t n = 0;
    uint8_t tmp[8];
    while (v > 0) {
        tmp[n++] = (uint8_t)(v & 0xffu);
        v >>= 8;
    }
    for (size_t i = 0; i < n; i++) {
        out[i] = tmp[n - 1 - i];
    }
    return n;
}

static bool enc_reserve(rlp_enc_t *enc, size_t extra) {
    if (enc->err || enc->len + extra > enc->cap) {
        enc->err = true;
        return false;
    }
    return true;
}

void rlp_enc_init(rlp_enc_t *enc, uint8_t *buf, size_t cap) {
    enc->buf = buf;
    enc->cap = cap;
    enc->len = 0;
    enc->depth = 0;
    enc->err = false;
}

void rlp_enc_bytes(rlp_enc_t *enc, const uint8_t *data, size_t len) {
    if (enc->err) return;
    if (len == 1 && data[0] < 0x80u) {
        if (!enc_reserve(enc, 1)) return;
        enc->buf[enc->len++] = data[0];
        return;
    }
    if (len < 56) {
        if (!enc_reserve(enc, 1 + len)) return;
        enc->buf[enc->len++] = (uint8_t)(0x80u + len);
        if (len > 0) {
            memcpy(enc->buf + enc->len, data, len);
            enc->len += len;
        }
        return;
    }
    uint8_t lbuf[8];
    size_t lbytes = be_min_bytes_u64((uint64_t)len, lbuf);
    if (!enc_reserve(enc, 1 + lbytes + len)) return;
    enc->buf[enc->len++] = (uint8_t)(0xb7u + lbytes);
    memcpy(enc->buf + enc->len, lbuf, lbytes);
    enc->len += lbytes;
    memcpy(enc->buf + enc->len, data, len);
    enc->len += len;
}

void rlp_enc_u64(rlp_enc_t *enc, uint64_t val) {
    uint8_t buf[8];
    size_t n = be_min_bytes_u64(val, buf);
    rlp_enc_bytes(enc, buf, n);
}

void rlp_enc_u256_be(rlp_enc_t *enc, const uint8_t be32[32]) {
    size_t first = 0;
    while (first < 32 && be32[first] == 0) {
        first++;
    }
    rlp_enc_bytes(enc, be32 + first, 32 - first);
}

void rlp_enc_begin_list(rlp_enc_t *enc) {
    if (enc->err || enc->depth >= RLP_MAX_DEPTH) {
        enc->err = true;
        return;
    }
    if (!enc_reserve(enc, 1)) return;
    /* Reserve 1 byte placeholder for list header; expanded if payload >= 56 */
    enc->stack[enc->depth++] = enc->len;
    enc->buf[enc->len++] = 0xc0u;
}

void rlp_enc_end_list(rlp_enc_t *enc) {
    if (enc->err || enc->depth == 0) {
        enc->err = true;
        return;
    }
    size_t hdr_pos = enc->stack[--enc->depth];
    size_t payload_start = hdr_pos + 1;
    size_t payload_len = enc->len - payload_start;

    if (payload_len < 56) {
        enc->buf[hdr_pos] = (uint8_t)(0xc0u + payload_len);
        return;
    }

    uint8_t lbuf[8];
    size_t lbytes = be_min_bytes_u64((uint64_t)payload_len, lbuf);
    if (!enc_reserve(enc, lbytes)) return;
    memmove(enc->buf + payload_start + lbytes, enc->buf + payload_start, payload_len);
    enc->buf[hdr_pos] = (uint8_t)(0xf7u + lbytes);
    memcpy(enc->buf + hdr_pos + 1, lbuf, lbytes);
    enc->len += lbytes;
}

void rlp_enc_node(rlp_enc_t *enc, const rlp_node_t *node) {
    if (enc->err || !node) return;
    if (node->kind == RLP_BYTES) {
        rlp_enc_bytes(enc, node->data, node->len);
    } else {
        rlp_enc_begin_list(enc);
        for (size_t i = 0; i < node->child_count; i++) {
            rlp_enc_node(enc, node->children[i]);
        }
        rlp_enc_end_list(enc);
    }
}

static bool decode_item(const uint8_t *src, size_t src_len, size_t *pos, size_t depth, rlp_node_t **out_node) {
    if (depth >= RLP_MAX_DEPTH || *pos >= src_len) return false;
    uint8_t b0 = src[*pos];

    rlp_node_t *node = (rlp_node_t *)glorp_calloc(1, sizeof(rlp_node_t));
    if (!node) return false;

    if (b0 < 0x80u) {
        node->kind = RLP_BYTES;
        node->data = src + *pos;
        node->len = 1;
        (*pos)++;
        *out_node = node;
        return true;
    }

    if (b0 <= 0xb7u) {
        size_t len = (size_t)(b0 - 0x80u);
        (*pos)++;
        if (*pos + len > src_len) return false;
        /* Canonical check: 1-byte string < 0x80 must be encoded as single byte */
        if (len == 1 && src[*pos] < 0x80u) return false;
        node->kind = RLP_BYTES;
        node->data = src + *pos;
        node->len = len;
        *pos += len;
        *out_node = node;
        return true;
    }

    if (b0 <= 0xbfu) {
        size_t lbytes = (size_t)(b0 - 0xb7u);
        (*pos)++;
        if (*pos + lbytes > src_len) return false;
        /* Canonical check: no leading zero in length-of-length */
        if (src[*pos] == 0) return false;
        size_t len = 0;
        for (size_t i = 0; i < lbytes; i++) {
            if (len > (SIZE_MAX >> 8)) return false;
            len = (len << 8) | src[*pos + i];
        }
        *pos += lbytes;
        /* Canonical check: long form only allowed for len >= 56 */
        if (len < 56 || len > src_len - *pos) return false;
        node->kind = RLP_BYTES;
        node->data = src + *pos;
        node->len = len;
        *pos += len;
        *out_node = node;
        return true;
    }

    size_t list_len = 0;
    if (b0 <= 0xf7u) {
        list_len = (size_t)(b0 - 0xc0u);
        (*pos)++;
        if (list_len > src_len - *pos) return false;
    } else {
        size_t lbytes = (size_t)(b0 - 0xf7u);
        (*pos)++;
        if (*pos + lbytes > src_len) return false;
        if (src[*pos] == 0) return false;
        for (size_t i = 0; i < lbytes; i++) {
            if (list_len > (SIZE_MAX >> 8)) return false;
            list_len = (list_len << 8) | src[*pos + i];
        }
        *pos += lbytes;
        if (list_len < 56 || list_len > src_len - *pos) return false;
    }

    size_t end = *pos + list_len;
    size_t cap = 4;
    size_t count = 0;
    rlp_node_t **items = (rlp_node_t **)glorp_malloc(cap * sizeof(rlp_node_t *));
    if (!items) return false;

    while (*pos < end) {
        rlp_node_t *child = NULL;
        if (!decode_item(src, end, pos, depth + 1, &child)) return false;
        if (count == cap) {
            cap *= 2;
            rlp_node_t **next = (rlp_node_t **)glorp_realloc(items, cap * sizeof(rlp_node_t *));
            if (!next) return false;
            items = next;
        }
        items[count++] = child;
    }
    if (*pos != end) return false;

    node->kind = RLP_LIST;
    node->children = items;
    node->child_count = count;
    *out_node = node;
    return true;
}

bool rlp_decode_canonical(const uint8_t *src, size_t src_len, rlp_node_t **out_root) {
    if (!src || src_len == 0 || !out_root) return false;
    size_t pos = 0;
    rlp_node_t *root = NULL;
    if (!decode_item(src, src_len, &pos, 0, &root)) return false;
    if (pos != src_len) return false;
    *out_root = root;
    return true;
}

bool rlp_decode_u64(const rlp_node_t *node, uint64_t *out_val) {
    if (!node || node->kind != RLP_BYTES || node->len > 8) return false;
    if (node->len > 0 && node->data[0] == 0) return false;
    uint64_t v = 0;
    for (size_t i = 0; i < node->len; i++) {
        v = (v << 8) | node->data[i];
    }
    *out_val = v;
    return true;
}
