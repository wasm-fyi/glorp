#ifndef HAT_TRIE_H
#define HAT_TRIE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define AH_SLOTS 32
#define HAT_BURST_THRESHOLD 96

typedef enum {
    HAT_PTR_EMPTY = 0,
    HAT_PTR_TRIE  = 1,
    HAT_PTR_AHT   = 2
} HatPtrKind;

typedef struct AHSlot {
    uint8_t *data;
    uint32_t used;
    uint32_t cap;
    uint32_t count;
} AHSlot;

typedef struct ArrayHash {
    AHSlot slots[AH_SLOTS];
    uint32_t num_keys;
    uint32_t total_bytes;
    uint8_t range_lo;
    uint8_t range_hi;
    uint8_t is_hybrid;
} ArrayHash;

typedef struct HatNode {
    uint8_t kind[256];
    void *child[256];
    uint64_t terminal_val;
    bool has_terminal;
} HatNode;

typedef struct HatTrie {
    HatNode *root;
    size_t size;
    uint32_t num_nodes;
    uint32_t num_buckets;
    uint32_t pure_bursts;
    uint32_t hybrid_bursts;
} HatTrie;

HatTrie *hat_create(void);
bool hat_insert(HatTrie *t, const uint8_t *key, size_t len, uint64_t val);
bool hat_lookup(const HatTrie *t, const uint8_t *key, size_t len, uint64_t *out_val);
uint64_t hat_sorted_digest(const HatTrie *t, size_t *out_count);

#endif /* HAT_TRIE_H */
