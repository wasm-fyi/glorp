#ifndef BTREE_ORDER64_H
#define BTREE_ORDER64_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

#define BTREE_ORDER 64u
#define BTREE_MAX_KEYS (BTREE_ORDER - 1u)
#define BTREE_MIN_KEYS 31u
#define BTREE_NODE_BYTES 1024u
#define BTREE_NULL 0xFFFFFFFFu

typedef struct BTreeNode {
    _Alignas(1024) uint32_t is_leaf;
    uint32_t count;
    uint32_t prev;
    uint32_t next;
    uint64_t keys[BTREE_MAX_KEYS];
    union {
        uint64_t vals[BTREE_MAX_KEYS];
        struct {
            uint32_t children[BTREE_ORDER];
            uint8_t pad[248];
        } internal;
    } u;
} BTreeNode;

_Static_assert(sizeof(BTreeNode) == 1024u, "BTreeNode must be exactly 1KB");
_Static_assert(_Alignof(BTreeNode) == 1024u, "BTreeNode must be 1KB-aligned");

typedef struct BTree {
    BTreeNode *nodes;
    uint32_t *free_stack;
    uint32_t capacity;
    uint32_t allocated;
    uint32_t free_top;
    uint32_t root;
    uint32_t head_leaf;
    uint32_t tail_leaf;
    uint32_t height;
    uint32_t size;
    uint32_t split_count;
    uint32_t borrow_count;
    uint32_t merge_count;
} BTree;

typedef struct BTreeCursor {
    uint32_t node;
    uint32_t idx;
    bool valid;
} BTreeCursor;

typedef struct BTreeStats {
    uint32_t leaf_count;
    uint32_t internal_count;
    uint32_t min_leaf_keys;
    uint32_t max_leaf_keys;
    uint32_t ok;
} BTreeStats;

bool btree_init(BTree *t, uint32_t max_nodes);
bool btree_bulk_load(BTree *t, const uint64_t *keys, const uint64_t *vals, uint32_t n, uint32_t leaf_fill);
bool btree_get(const BTree *t, uint64_t key, uint64_t *out_val);
bool btree_insert(BTree *t, uint64_t key, uint64_t val);
bool btree_delete(BTree *t, uint64_t key);

BTreeCursor btree_seek_ge(const BTree *t, uint64_t key);
BTreeCursor btree_seek_le(const BTree *t, uint64_t key);
bool btree_cursor_read(const BTree *t, const BTreeCursor *cur, uint64_t *out_key, uint64_t *out_val);
bool btree_cursor_next(const BTree *t, BTreeCursor *cur);
bool btree_cursor_prev(const BTree *t, BTreeCursor *cur);

BTreeStats btree_verify_invariants(const BTree *t);

#endif /* BTREE_ORDER64_H */
