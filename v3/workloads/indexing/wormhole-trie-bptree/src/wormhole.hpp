#pragma once
#include "swiss_map.hpp"
#include <stddef.h>
#include <stdint.h>

static constexpr size_t WORM_LEAF_CAP = 32;
static constexpr uint16_t WORM_MAX_KEY = 96;

struct KVEntry {
    uint8_t *key;
    uint16_t key_len;
    uint8_t tag; // quick byte fingerprint
    uint64_t val;
};

struct WormLeaf {
    uint8_t *anchor;
    uint16_t anchor_len;
    uint16_t count;
    WormLeaf *prev;
    WormLeaf *next;
    KVEntry entries[WORM_LEAF_CAP];
};

struct MetaNode {
    uint8_t *prefix;
    uint16_t prefix_len;
    uint64_t bitmap[4]; // 256-bit presence of child transitions
    WormLeaf *left_leaf;
    WormLeaf *right_leaf;
    WormLeaf *exact_leaf; // non-null if prefix itself is a leaf anchor
};

struct WormholeIndex {
    SwissMap prefix_map;
    WormLeaf *head_leaf = nullptr;
    uint16_t max_anchor_len = 0;
    size_t total_keys = 0;
    size_t leaf_count = 0;

    void init();
    bool get(const uint8_t *key, uint16_t len, uint64_t *out_val) const;
    void put(const uint8_t *key, uint16_t len, uint64_t val);
    bool del(const uint8_t *key, uint16_t len);

    // Scans up to `limit` keys >= `start_key`, returning count and hashing entries
    uint32_t range_scan(const uint8_t *start_key, uint16_t start_len, uint32_t limit, uint64_t *out_hash) const;

    // Verifies sorted leaf chain & anchor invariants
    bool verify_invariants() const;

private:
    WormLeaf *locate_leaf(const uint8_t *key, uint16_t len) const;
    void register_anchor_prefixes(WormLeaf *leaf);
    void split_leaf(WormLeaf *leaf);
};
