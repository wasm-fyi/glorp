#pragma once

#include <stdint.h>
#include "glorp_shim.h"

// 4-ary min-heap with O(1) node-index lookup for in-place decrease_key.
class Heap4 {
public:
    struct Node {
        uint64_t key; // (f_cost << 32) | tie_break
        int32_t  cell;
    };

    void init(int32_t num_cells) {
        capacity_ = num_cells;
        size_ = 0;
        heap_ = (Node *)glorp_malloc((size_t)num_cells * sizeof(Node));
        pos_ = (int32_t *)glorp_malloc((size_t)num_cells * sizeof(int32_t));
        for (int32_t i = 0; i < num_cells; i++) {
            pos_[i] = -1;
        }
    }

    void reset_touched(const int32_t *touched, int32_t count) {
        for (int32_t i = 0; i < count; i++) {
            pos_[touched[i]] = -1;
        }
        size_ = 0;
    }

    inline bool empty() const { return size_ == 0; }

    inline bool contains(int32_t cell) const { return pos_[cell] >= 0; }

    inline void push_or_decrease(int32_t cell, uint64_t key) {
        int32_t p = pos_[cell];
        if (p >= 0) {
            if (key < heap_[p].key) {
                heap_[p].key = key;
                sift_up(p);
            }
            return;
        }
        if (size_ >= capacity_) return;
        int32_t idx = size_++;
        heap_[idx].key = key;
        heap_[idx].cell = cell;
        pos_[cell] = idx;
        sift_up(idx);
    }

    inline int32_t pop_min() {
        int32_t top_cell = heap_[0].cell;
        pos_[top_cell] = -1;
        size_--;
        if (size_ > 0) {
            heap_[0] = heap_[size_];
            pos_[heap_[0].cell] = 0;
            sift_down(0);
        }
        return top_cell;
    }

private:
    Node    *heap_ = nullptr;
    int32_t *pos_ = nullptr;
    int32_t  size_ = 0;
    int32_t  capacity_ = 0;

    inline void sift_up(int32_t idx) {
        Node item = heap_[idx];
        while (idx > 0) {
            int32_t parent = (idx - 1) >> 2;
            if (item.key >= heap_[parent].key) break;
            heap_[idx] = heap_[parent];
            pos_[heap_[idx].cell] = idx;
            idx = parent;
        }
        heap_[idx] = item;
        pos_[item.cell] = idx;
    }

    inline void sift_down(int32_t idx) {
        Node item = heap_[idx];
        while (true) {
            int32_t first_child = (idx << 2) + 1;
            if (first_child >= size_) break;
            int32_t best_child = first_child;
            uint64_t best_key = heap_[first_child].key;
            int32_t limit = first_child + 4;
            if (limit > size_) limit = size_;
            for (int32_t c = first_child + 1; c < limit; c++) {
                if (heap_[c].key < best_key) {
                    best_key = heap_[c].key;
                    best_child = c;
                }
            }
            if (item.key <= best_key) break;
            heap_[idx] = heap_[best_child];
            pos_[heap_[idx].cell] = idx;
            idx = best_child;
        }
        heap_[idx] = item;
        pos_[item.cell] = idx;
    }
};
