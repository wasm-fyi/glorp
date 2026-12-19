#pragma once
#include <stddef.h>
#include <stdint.h>

struct MetaNode;

struct SwissSlot {
    uint64_t hash;
    MetaNode *val;
};

// Open-addressed Swiss Table with 16-byte SIMD128/relaxed-SIMD control groups
struct SwissMap {
    static constexpr uint8_t CTRL_EMPTY = 0xFFu;
    static constexpr uint8_t CTRL_DELETED = 0xFEu;
    static constexpr size_t GROUP_WIDTH = 16u;

    uint8_t *ctrl = nullptr;
    SwissSlot *slots = nullptr;
    size_t cap = 0; // power of 2, >= 32
    size_t count = 0;
    size_t growth_left = 0;

    void init(size_t initial_cap);
    void rehash(size_t new_cap);

    MetaNode *find(const uint8_t *prefix, uint16_t len, uint64_t h) const;
    void insert_or_assign(MetaNode *node, uint64_t h);
    void erase(const uint8_t *prefix, uint16_t len, uint64_t h);
};

uint64_t worm_hash_prefix(const uint8_t *data, uint16_t len);
