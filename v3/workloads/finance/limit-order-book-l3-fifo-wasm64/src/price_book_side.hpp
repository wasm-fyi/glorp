#pragma once

#include "types.hpp"
#include "order_slab.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace l3 {

struct LevelSlot {
    int64_t price_ticks;
    uint32_t level_idx;
};

/**
 * Sorted active price-level directory for one book side:
 * - Bids sorted descending (index 0 = highest/best bid)
 * - Asks sorted ascending (index 0 = lowest/best ask)
 * Each PriceLevel owns an intrusive doubly-linked FIFO queue of OrderNodes in the order slab.
 */
class PriceBookSide {
public:
    PriceBookSide() : side_(Side::Bid), entries_(nullptr), count_(0), cap_(0) {}

    void init(Side side, uint32_t initial_cap) {
        side_ = side;
        cap_ = initial_cap > 32u ? initial_cap : 32u;
        count_ = 0;
        entries_ = static_cast<LevelSlot *>(glorp_calloc(cap_, sizeof(LevelSlot)));
    }

    uint32_t count() const { return count_; }
    bool empty() const { return count_ == 0; }

    const LevelSlot &at(uint32_t i) const { return entries_[i]; }

    uint32_t best_level_idx() const {
        return count_ > 0 ? entries_[0].level_idx : NULL_IDX;
    }

    int64_t best_price() const {
        return count_ > 0 ? entries_[0].price_ticks : 0;
    }

    uint32_t find_level(int64_t price_ticks) const {
        bool found = false;
        uint32_t pos = lower_bound(price_ticks, found);
        return found ? entries_[pos].level_idx : NULL_IDX;
    }

    uint32_t get_or_create_level(int64_t price_ticks, SlabPool<PriceLevel> &levels) {
        bool found = false;
        uint32_t pos = lower_bound(price_ticks, found);
        if (found) return entries_[pos].level_idx;

        if (count_ == cap_) {
            uint32_t new_cap = cap_ * 2u;
            entries_ = static_cast<LevelSlot *>(
                glorp_realloc(entries_, static_cast<size_t>(new_cap) * sizeof(LevelSlot))
            );
            cap_ = new_cap;
        }
        if (pos < count_) {
            memmove(&entries_[pos + 1u], &entries_[pos], static_cast<size_t>(count_ - pos) * sizeof(LevelSlot));
        }

        uint32_t lvl_idx = levels.alloc();
        PriceLevel &lvl = levels[lvl_idx];
        lvl.price_ticks = price_ticks;
        lvl.total_qty = 0;
        lvl.order_count = 0;
        lvl.head = NULL_IDX;
        lvl.tail = NULL_IDX;
        lvl.side = side_;

        entries_[pos].price_ticks = price_ticks;
        entries_[pos].level_idx = lvl_idx;
        count_++;
        return lvl_idx;
    }

    void remove_level_by_price(int64_t price_ticks, SlabPool<PriceLevel> &levels) {
        bool found = false;
        uint32_t pos = lower_bound(price_ticks, found);
        if (!found) return;
        uint32_t lvl_idx = entries_[pos].level_idx;
        if (pos + 1u < count_) {
            memmove(&entries_[pos], &entries_[pos + 1u], static_cast<size_t>(count_ - pos - 1u) * sizeof(LevelSlot));
        }
        count_--;
        levels.free(lvl_idx);
    }

    void append_order(uint32_t lvl_idx, uint32_t order_idx, SlabPool<PriceLevel> &levels, SlabPool<OrderNode> &orders) {
        PriceLevel &lvl = levels[lvl_idx];
        OrderNode &ord = orders[order_idx];
        ord.level_idx = lvl_idx;
        ord.prev = lvl.tail;
        ord.next = NULL_IDX;
        if (lvl.tail != NULL_IDX) {
            orders[lvl.tail].next = order_idx;
        } else {
            lvl.head = order_idx;
        }
        lvl.tail = order_idx;
        lvl.total_qty += ord.rem_qty;
        lvl.order_count++;
    }

    void unlink_order(uint32_t order_idx, SlabPool<PriceLevel> &levels, SlabPool<OrderNode> &orders) {
        OrderNode &ord = orders[order_idx];
        PriceLevel &lvl = levels[ord.level_idx];

        if (ord.prev != NULL_IDX) {
            orders[ord.prev].next = ord.next;
        } else {
            lvl.head = ord.next;
        }
        if (ord.next != NULL_IDX) {
            orders[ord.next].prev = ord.prev;
        } else {
            lvl.tail = ord.prev;
        }

        lvl.total_qty -= ord.rem_qty;
        lvl.order_count--;
        int64_t px = lvl.price_ticks;
        bool empty_lvl = (lvl.order_count == 0);

        ord.prev = NULL_IDX;
        ord.next = NULL_IDX;
        ord.level_idx = NULL_IDX;

        if (empty_lvl) {
            remove_level_by_price(px, levels);
        }
    }

private:
    uint32_t lower_bound(int64_t price_ticks, bool &found) const {
        uint32_t lo = 0;
        uint32_t hi = count_;
        while (lo < hi) {
            uint32_t mid = lo + ((hi - lo) >> 1u);
            int64_t mp = entries_[mid].price_ticks;
            if (mp == price_ticks) {
                found = true;
                return mid;
            }
            bool go_right = (side_ == Side::Bid) ? (mp > price_ticks) : (mp < price_ticks);
            if (go_right) lo = mid + 1u;
            else hi = mid;
        }
        found = false;
        return lo;
    }

    Side side_;
    LevelSlot *entries_;
    uint32_t count_;
    uint32_t cap_;
};

} // namespace l3
