#pragma once

#include "types.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace l3 {

/**
 * Open-addressing hash map (order_id -> order slab index) supporting O(1) cancel/amend.
 */
class OrderIndex {
public:
    OrderIndex() : keys_(nullptr), vals_(nullptr), states_(nullptr), cap_(0), size_(0), tombstones_(0) {}

    void init(uint32_t initial_pow2_cap) {
        uint32_t cap = 64u;
        while (cap < initial_pow2_cap) cap <<= 1u;
        alloc_tables(cap);
    }

    uint32_t find(uint64_t order_id) const {
        if (cap_ == 0) return NULL_IDX;
        uint32_t mask = cap_ - 1u;
        uint32_t idx = hash64(order_id) & mask;
        for (uint32_t probe = 0; probe < cap_; probe++) {
            uint8_t st = states_[idx];
            if (st == EMPTY) return NULL_IDX;
            if (st == OCCUPIED && keys_[idx] == order_id) return vals_[idx];
            idx = (idx + 1u) & mask;
        }
        return NULL_IDX;
    }

    void insert(uint64_t order_id, uint32_t slab_idx) {
        if ((size_ + tombstones_ + 1u) * 10u >= cap_ * 7u) {
            rehash(size_ * 2u >= cap_ ? cap_ * 2u : cap_);
        }
        uint32_t mask = cap_ - 1u;
        uint32_t idx = hash64(order_id) & mask;
        uint32_t first_tomb = NULL_IDX;
        for (;;) {
            uint8_t st = states_[idx];
            if (st == EMPTY) {
                uint32_t dst = (first_tomb != NULL_IDX) ? first_tomb : idx;
                if (states_[dst] == TOMBSTONE) tombstones_--;
                keys_[dst] = order_id;
                vals_[dst] = slab_idx;
                states_[dst] = OCCUPIED;
                size_++;
                return;
            }
            if (st == TOMBSTONE && first_tomb == NULL_IDX) {
                first_tomb = idx;
            } else if (st == OCCUPIED && keys_[idx] == order_id) {
                vals_[idx] = slab_idx;
                return;
            }
            idx = (idx + 1u) & mask;
        }
    }

    bool erase(uint64_t order_id) {
        if (cap_ == 0) return false;
        uint32_t mask = cap_ - 1u;
        uint32_t idx = hash64(order_id) & mask;
        for (uint32_t probe = 0; probe < cap_; probe++) {
            uint8_t st = states_[idx];
            if (st == EMPTY) return false;
            if (st == OCCUPIED && keys_[idx] == order_id) {
                states_[idx] = TOMBSTONE;
                size_--;
                tombstones_++;
                return true;
            }
            idx = (idx + 1u) & mask;
        }
        return false;
    }

    uint32_t size() const { return size_; }

private:
    static constexpr uint8_t EMPTY = 0;
    static constexpr uint8_t OCCUPIED = 1;
    static constexpr uint8_t TOMBSTONE = 2;

    static inline uint32_t hash64(uint64_t x) {
        x ^= x >> 30;
        x *= 0xbf58476d1ce4e5b9ULL;
        x ^= x >> 27;
        x *= 0x94d049bb133111ebULL;
        x ^= x >> 31;
        return static_cast<uint32_t>(x ^ (x >> 32));
    }

    void alloc_tables(uint32_t cap) {
        cap_ = cap;
        size_ = 0;
        tombstones_ = 0;
        keys_ = static_cast<uint64_t *>(glorp_calloc(cap_, sizeof(uint64_t)));
        vals_ = static_cast<uint32_t *>(glorp_calloc(cap_, sizeof(uint32_t)));
        states_ = static_cast<uint8_t *>(glorp_calloc(cap_, sizeof(uint8_t)));
    }

    void rehash(uint32_t new_cap) {
        uint64_t *old_keys = keys_;
        uint32_t *old_vals = vals_;
        uint8_t *old_states = states_;
        uint32_t old_cap = cap_;

        alloc_tables(new_cap);
        for (uint32_t i = 0; i < old_cap; i++) {
            if (old_states[i] == OCCUPIED) {
                insert(old_keys[i], old_vals[i]);
            }
        }
        glorp_free(old_keys);
        glorp_free(old_vals);
        glorp_free(old_states);
    }

    uint64_t *keys_;
    uint32_t *vals_;
    uint8_t *states_;
    uint32_t cap_;
    uint32_t size_;
    uint32_t tombstones_;
};

} // namespace l3
