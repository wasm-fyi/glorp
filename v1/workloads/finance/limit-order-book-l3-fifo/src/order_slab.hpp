#pragma once

#include "types.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace l3 {

template <typename Node>
class SlabPool {
public:
    SlabPool() : data_(nullptr), cap_(0), count_(0), free_head_(NULL_IDX) {}

    void init(uint32_t initial_cap) {
        cap_ = initial_cap > 32u ? initial_cap : 32u;
        count_ = 0;
        free_head_ = NULL_IDX;
        data_ = static_cast<Node *>(glorp_calloc(cap_, sizeof(Node)));
    }

    uint32_t alloc() {
        if (free_head_ != NULL_IDX) {
            uint32_t idx = free_head_;
            free_head_ = data_[idx].slab_next_free;
            memset(&data_[idx], 0, sizeof(Node));
            data_[idx].active = 1;
            return idx;
        }
        if (count_ == cap_) {
            uint32_t new_cap = cap_ * 2u;
            Node *np = static_cast<Node *>(glorp_realloc(data_, static_cast<size_t>(new_cap) * sizeof(Node)));
            memset(np + cap_, 0, static_cast<size_t>(new_cap - cap_) * sizeof(Node));
            data_ = np;
            cap_ = new_cap;
        }
        uint32_t idx = count_++;
        memset(&data_[idx], 0, sizeof(Node));
        data_[idx].active = 1;
        return idx;
    }

    void free(uint32_t idx) {
        if (idx >= count_ || !data_[idx].active) return;
        data_[idx].active = 0;
        data_[idx].slab_next_free = free_head_;
        free_head_ = idx;
    }

    Node &operator[](uint32_t idx) { return data_[idx]; }
    const Node &operator[](uint32_t idx) const { return data_[idx]; }
    uint32_t high_water() const { return count_; }

private:
    Node *data_;
    uint32_t cap_;
    uint32_t count_;
    uint32_t free_head_;
};

} // namespace l3
