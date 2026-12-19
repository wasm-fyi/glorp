#include "swiss_map.hpp"
#include "wormhole.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

uint64_t worm_hash_prefix(const uint8_t *data, uint16_t len) {
    return XXH64(data, len, 0x9E3779B97F4A7C15ULL);
}

static inline bool prefix_eq(const MetaNode *node, const uint8_t *prefix, uint16_t len) {
    if (node->prefix_len != len) return false;
    for (uint16_t i = 0; i < len; i++) {
        if (node->prefix[i] != prefix[i]) return false;
    }
    return true;
}

static inline uint32_t match_h2_group_simd(const uint8_t *ctrl_group, uint8_t h2) {
    v128_t g = wasm_v128_load(ctrl_group);
    v128_t needle = wasm_i8x16_splat((int8_t)h2);
    v128_t eq = wasm_i8x16_eq(g, needle);
    // Use relaxed laneselect to extract valid match lanes
    v128_t ones = wasm_i8x16_splat(-1);
    v128_t zeros = wasm_i8x16_splat(0);
    v128_t masked = wasm_i8x16_relaxed_laneselect(ones, zeros, eq);
    return (uint32_t)wasm_i8x16_bitmask(masked);
}

static inline uint32_t match_empty_group_simd(const uint8_t *ctrl_group) {
    v128_t g = wasm_v128_load(ctrl_group);
    v128_t empty = wasm_i8x16_splat((int8_t)SwissMap::CTRL_EMPTY);
    v128_t eq = wasm_i8x16_eq(g, empty);
    return (uint32_t)wasm_i8x16_bitmask(eq);
}

void SwissMap::init(size_t initial_cap) {
    size_t c = 64u;
    while (c < initial_cap) c <<= 1;
    cap = c;
    count = 0;
    growth_left = (cap * 3u) >> 2;
    ctrl = (uint8_t *)glorp_malloc(cap + GROUP_WIDTH);
    slots = (SwissSlot *)glorp_calloc(cap, sizeof(SwissSlot));
    for (size_t i = 0; i < cap + GROUP_WIDTH; i++) ctrl[i] = CTRL_EMPTY;
}

void SwissMap::rehash(size_t new_cap) {
    uint8_t *old_ctrl = ctrl;
    SwissSlot *old_slots = slots;
    size_t old_cap = cap;

    init(new_cap);
    for (size_t i = 0; i < old_cap; i++) {
        if ((old_ctrl[i] & 0x80u) == 0u && old_slots[i].val != nullptr) {
            insert_or_assign(old_slots[i].val, old_slots[i].hash);
        }
    }
    glorp_free(old_ctrl);
    glorp_free(old_slots);
}

MetaNode *SwissMap::find(const uint8_t *prefix, uint16_t len, uint64_t h) const {
    uint8_t h2 = (uint8_t)(h & 0x7Fu);
    size_t mask = cap - 1u;
    size_t group_idx = ((size_t)(h >> 7) & mask) & ~(GROUP_WIDTH - 1u);

    for (size_t step = 0; step < cap; step += GROUP_WIDTH) {
        size_t pos = (group_idx + step) & mask;
        uint32_t m = match_h2_group_simd(&ctrl[pos], h2);
        while (m != 0u) {
            uint32_t bit = (uint32_t)__builtin_ctz(m);
            size_t slot_idx = (pos + bit) & mask;
            if (slots[slot_idx].hash == h && slots[slot_idx].val != nullptr &&
                prefix_eq(slots[slot_idx].val, prefix, len)) {
                return slots[slot_idx].val;
            }
            m &= (m - 1u);
        }
        if (match_empty_group_simd(&ctrl[pos]) != 0u) {
            return nullptr;
        }
    }
    return nullptr;
}

void SwissMap::insert_or_assign(MetaNode *node, uint64_t h) {
    if (growth_left == 0) {
        rehash(cap << 1);
    }
    uint8_t h2 = (uint8_t)(h & 0x7Fu);
    size_t mask = cap - 1u;
    size_t group_idx = ((size_t)(h >> 7) & mask) & ~(GROUP_WIDTH - 1u);
    size_t first_avail = (size_t)-1;

    for (size_t step = 0; step < cap; step += GROUP_WIDTH) {
        size_t pos = (group_idx + step) & mask;
        uint32_t m = match_h2_group_simd(&ctrl[pos], h2);
        while (m != 0u) {
            uint32_t bit = (uint32_t)__builtin_ctz(m);
            size_t idx = (pos + bit) & mask;
            if (slots[idx].hash == h && slots[idx].val != nullptr &&
                prefix_eq(slots[idx].val, node->prefix, node->prefix_len)) {
                slots[idx].val = node;
                return;
            }
            m &= (m - 1u);
        }

        if (first_avail == (size_t)-1) {
            for (size_t j = 0; j < GROUP_WIDTH; j++) {
                size_t idx = (pos + j) & mask;
                if (ctrl[idx] == CTRL_EMPTY || ctrl[idx] == CTRL_DELETED) {
                    first_avail = idx;
                    break;
                }
            }
        }

        if (match_empty_group_simd(&ctrl[pos]) != 0u) {
            break;
        }
    }

    if (first_avail == (size_t)-1) {
        rehash(cap << 1);
        insert_or_assign(node, h);
        return;
    }

    if (ctrl[first_avail] == CTRL_EMPTY) {
        growth_left--;
    }
    ctrl[first_avail] = h2;
    if (first_avail < GROUP_WIDTH) {
        ctrl[cap + first_avail] = h2;
    }
    slots[first_avail].hash = h;
    slots[first_avail].val = node;
    count++;
}

void SwissMap::erase(const uint8_t *prefix, uint16_t len, uint64_t h) {
    uint8_t h2 = (uint8_t)(h & 0x7Fu);
    size_t mask = cap - 1u;
    size_t group_idx = ((size_t)(h >> 7) & mask) & ~(GROUP_WIDTH - 1u);

    for (size_t step = 0; step < cap; step += GROUP_WIDTH) {
        size_t pos = (group_idx + step) & mask;
        uint32_t m = match_h2_group_simd(&ctrl[pos], h2);
        while (m != 0u) {
            uint32_t bit = (uint32_t)__builtin_ctz(m);
            size_t idx = (pos + bit) & mask;
            if (slots[idx].hash == h && slots[idx].val != nullptr &&
                prefix_eq(slots[idx].val, prefix, len)) {
                ctrl[idx] = CTRL_DELETED;
                if (idx < GROUP_WIDTH) ctrl[cap + idx] = CTRL_DELETED;
                slots[idx].val = nullptr;
                count--;
                return;
            }
            m &= (m - 1u);
        }
        if (match_empty_group_simd(&ctrl[pos]) != 0u) return;
    }
}
