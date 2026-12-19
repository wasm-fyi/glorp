#include "order_book.hpp"
#include "xxhash.h"
#include <string.h>

namespace b3 {

static constexpr uint64_t HASH_EMPTY = 0ULL;
static constexpr uint64_t HASH_TOMB = 0xFFFFFFFFFFFFFFFFULL;

static inline uint32_t hashOrderId(uint64_t oid) {
    uint64_t x = oid;
    x ^= x >> 30;
    x *= 0xbf58476d1ce4e5b9ULL;
    x ^= x >> 27;
    x *= 0x94d049bb133111ebULL;
    x ^= x >> 31;
    return static_cast<uint32_t>(x) & (ORDER_HASH_CAP - 1u);
}

void InstrumentBook::init(uint64_t security_id) {
    security_id_ = security_id;
    clear();
}

void InstrumentBook::clear() {
    last_rpt_seq_ = 0;
    trade_volume_ = 0;
    trade_count_ = 0;
    free_head_ = -1;
    order_bump_ = 0;
    live_orders_ = 0;
    memset(hash_keys_, 0, sizeof(hash_keys_));
    memset(hash_vals_, 0xff, sizeof(hash_vals_));
    memset(levels_, 0, sizeof(levels_));
    num_sorted_[0] = 0;
    num_sorted_[1] = 0;
}

int32_t InstrumentBook::allocOrderSlot() {
    if (free_head_ >= 0) {
        int32_t s = free_head_;
        free_head_ = orders_[s].next_slot;
        return s;
    }
    if (order_bump_ < MAX_ORDERS_PER_BOOK) {
        return static_cast<int32_t>(order_bump_++);
    }
    return -1;
}

void InstrumentBook::freeOrderSlot(int32_t slot) {
    orders_[slot].active = false;
    orders_[slot].next_slot = free_head_;
    free_head_ = slot;
}

int32_t InstrumentBook::findOrderSlot(uint64_t order_id) const {
    uint32_t idx = hashOrderId(order_id);
    for (uint32_t step = 0; step < ORDER_HASH_CAP; ++step) {
        uint64_t k = hash_keys_[idx];
        if (k == HASH_EMPTY) return -1;
        if (k == order_id) return hash_vals_[idx];
        idx = (idx + 1u) & (ORDER_HASH_CAP - 1u);
    }
    return -1;
}

void InstrumentBook::insertOrderHash(uint64_t order_id, int32_t slot) {
    uint32_t idx = hashOrderId(order_id);
    int32_t first_tomb = -1;
    for (uint32_t step = 0; step < ORDER_HASH_CAP; ++step) {
        uint64_t k = hash_keys_[idx];
        if (k == order_id) {
            hash_vals_[idx] = slot;
            return;
        }
        if (k == HASH_TOMB && first_tomb < 0) {
            first_tomb = static_cast<int32_t>(idx);
        }
        if (k == HASH_EMPTY) {
            uint32_t target = (first_tomb >= 0) ? static_cast<uint32_t>(first_tomb) : idx;
            hash_keys_[target] = order_id;
            hash_vals_[target] = slot;
            return;
        }
        idx = (idx + 1u) & (ORDER_HASH_CAP - 1u);
    }
}

void InstrumentBook::removeOrderHash(uint64_t order_id) {
    uint32_t idx = hashOrderId(order_id);
    for (uint32_t step = 0; step < ORDER_HASH_CAP; ++step) {
        uint64_t k = hash_keys_[idx];
        if (k == HASH_EMPTY) return;
        if (k == order_id) {
            hash_keys_[idx] = HASH_TOMB;
            hash_vals_[idx] = -1;
            return;
        }
        idx = (idx + 1u) & (ORDER_HASH_CAP - 1u);
    }
}

int32_t InstrumentBook::findOrCreateLevel(uint8_t side, int64_t price) {
    uint32_t n = num_sorted_[side];
    // Binary search in sorted price ladder: side 0 (Bid) descending, side 1 (Offer) ascending
    uint32_t lo = 0, hi = n;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2u;
        int64_t mp = levels_[side][sorted_levels_[side][mid]].price_ticks;
        if (mp == price) {
            return static_cast<int32_t>(sorted_levels_[side][mid]);
        }
        bool go_right = (side == 0) ? (mp > price) : (mp < price);
        if (go_right) lo = mid + 1u;
        else hi = mid;
    }

    if (n >= MAX_LEVELS_PER_SIDE) return -1;
    int32_t free_lvl = -1;
    for (uint32_t i = 0; i < MAX_LEVELS_PER_SIDE; ++i) {
        if (!levels_[side][i].active) {
            free_lvl = static_cast<int32_t>(i);
            break;
        }
    }
    if (free_lvl < 0) return -1;

    levels_[side][free_lvl].price_ticks = price;
    levels_[side][free_lvl].total_qty = 0;
    levels_[side][free_lvl].order_count = 0;
    levels_[side][free_lvl].head_slot = -1;
    levels_[side][free_lvl].tail_slot = -1;
    levels_[side][free_lvl].active = true;

    for (uint32_t j = n; j > lo; --j) {
        sorted_levels_[side][j] = sorted_levels_[side][j - 1u];
    }
    sorted_levels_[side][lo] = static_cast<uint32_t>(free_lvl);
    num_sorted_[side] = n + 1u;
    return free_lvl;
}

void InstrumentBook::removeLevelIfEmpty(uint8_t side, int32_t lvl_idx) {
    PriceLevel &lvl = levels_[side][lvl_idx];
    if (!lvl.active || lvl.order_count > 0) return;
    lvl.active = false;
    uint32_t n = num_sorted_[side];
    for (uint32_t i = 0; i < n; ++i) {
        if (sorted_levels_[side][i] == static_cast<uint32_t>(lvl_idx)) {
            for (uint32_t j = i; j + 1u < n; ++j) {
                sorted_levels_[side][j] = sorted_levels_[side][j + 1u];
            }
            num_sorted_[side] = n - 1u;
            break;
        }
    }
}

void InstrumentBook::unlinkOrderFromLevel(int32_t slot) {
    MboOrder &o = orders_[slot];
    PriceLevel &lvl = levels_[o.side][o.level_idx];
    if (o.prev_slot >= 0) orders_[o.prev_slot].next_slot = o.next_slot;
    else lvl.head_slot = o.next_slot;
    if (o.next_slot >= 0) orders_[o.next_slot].prev_slot = o.prev_slot;
    else lvl.tail_slot = o.prev_slot;

    lvl.total_qty -= o.size;
    if (lvl.order_count > 0) lvl.order_count--;
    removeLevelIfEmpty(o.side, o.level_idx);
}

void InstrumentBook::onNew(const SbeIncEntry &e) {
    if (e.entry_type > 1 || e.size <= 0) return;
    if (findOrderSlot(e.order_id) >= 0) return;

    int32_t lvl_idx = findOrCreateLevel(e.entry_type, e.price_ticks);
    if (lvl_idx < 0) return;
    int32_t slot = allocOrderSlot();
    if (slot < 0) {
        removeLevelIfEmpty(e.entry_type, lvl_idx);
        return;
    }

    PriceLevel &lvl = levels_[e.entry_type][lvl_idx];
    MboOrder &o = orders_[slot];
    o.order_id = e.order_id;
    o.price_ticks = e.price_ticks;
    o.size = e.size;
    o.side = e.entry_type;
    o.active = true;
    o.level_idx = lvl_idx;
    o.prev_slot = lvl.tail_slot;
    o.next_slot = -1;

    if (lvl.tail_slot >= 0) orders_[lvl.tail_slot].next_slot = slot;
    else lvl.head_slot = slot;
    lvl.tail_slot = slot;

    lvl.total_qty += e.size;
    lvl.order_count++;
    live_orders_++;
    insertOrderHash(e.order_id, slot);
}

void InstrumentBook::onChange(const SbeIncEntry &e) {
    int32_t slot = findOrderSlot(e.order_id);
    if (slot < 0) {
        onNew(e);
        return;
    }
    MboOrder &o = orders_[slot];
    if (o.price_ticks == e.price_ticks && e.size > 0) {
        int64_t delta = e.size - o.size;
        o.size = e.size;
        levels_[o.side][o.level_idx].total_qty += delta;
    } else {
        // Price or side changed: cancel & re-insert at new price priority
        onDelete(e);
        if (e.size > 0) onNew(e);
    }
}

void InstrumentBook::onDelete(const SbeIncEntry &e) {
    int32_t slot = findOrderSlot(e.order_id);
    if (slot < 0) return;
    unlinkOrderFromLevel(slot);
    removeOrderHash(e.order_id);
    freeOrderSlot(slot);
    if (live_orders_ > 0) live_orders_--;
}

void InstrumentBook::onDeleteThru(uint8_t side, uint32_t pos_no) {
    if (side > 1) return;
    uint32_t removed = 0;
    while (num_sorted_[side] > 0 && removed < pos_no) {
        uint32_t lvl_idx = sorted_levels_[side][0];
        PriceLevel &lvl = levels_[side][lvl_idx];
        int32_t cur = lvl.head_slot;
        while (cur >= 0 && removed < pos_no) {
            int32_t nxt = orders_[cur].next_slot;
            uint64_t oid = orders_[cur].order_id;
            unlinkOrderFromLevel(cur);
            removeOrderHash(oid);
            freeOrderSlot(cur);
            if (live_orders_ > 0) live_orders_--;
            removed++;
            cur = nxt;
        }
    }
}

void InstrumentBook::onDeleteFrom(uint8_t side, uint32_t pos_no) {
    if (side > 1) return;
    while (num_sorted_[side] > pos_no && num_sorted_[side] > 0) {
        uint32_t last_idx = sorted_levels_[side][num_sorted_[side] - 1u];
        PriceLevel &lvl = levels_[side][last_idx];
        int32_t cur = lvl.head_slot;
        while (cur >= 0) {
            int32_t nxt = orders_[cur].next_slot;
            uint64_t oid = orders_[cur].order_id;
            unlinkOrderFromLevel(cur);
            removeOrderHash(oid);
            freeOrderSlot(cur);
            if (live_orders_ > 0) live_orders_--;
            cur = nxt;
        }
    }
}

void InstrumentBook::onTrade(const SbeIncEntry &e) {
    trade_volume_ += static_cast<uint64_t>(e.size > 0 ? e.size : 0);
    trade_count_++;
    int32_t slot = findOrderSlot(e.order_id);
    if (slot < 0) return;
    MboOrder &o = orders_[slot];
    if (e.size >= o.size) {
        unlinkOrderFromLevel(slot);
        removeOrderHash(e.order_id);
        freeOrderSlot(slot);
        if (live_orders_ > 0) live_orders_--;
    } else if (e.size > 0) {
        o.size -= e.size;
        levels_[o.side][o.level_idx].total_qty -= e.size;
    }
}

void InstrumentBook::applyIncremental(const SbeIncEntry &e) {
    if (e.rpt_seq > last_rpt_seq_) {
        last_rpt_seq_ = e.rpt_seq;
    }
    if (e.entry_type == static_cast<uint8_t>(MDEntryType::Trade)) {
        onTrade(e);
        return;
    }
    switch (static_cast<MDUpdateAction>(e.update_action)) {
        case MDUpdateAction::New:        onNew(e); break;
        case MDUpdateAction::Change:     onChange(e); break;
        case MDUpdateAction::Delete:     onDelete(e); break;
        case MDUpdateAction::DeleteThru: onDeleteThru(e.entry_type, e.position_no); break;
        case MDUpdateAction::DeleteFrom: onDeleteFrom(e.entry_type, e.position_no); break;
        case MDUpdateAction::Overlay:    onChange(e); break;
    }
}

void InstrumentBook::applySnapshot(const SbeSnapHeader &hdr, const SbeSnapEntry *entries) {
    clear();
    last_rpt_seq_ = hdr.rpt_seq;
    for (uint32_t i = 0; i < hdr.num_entries; ++i) {
        SbeIncEntry inc{};
        inc.security_id = hdr.security_id;
        inc.order_id = entries[i].order_id;
        inc.price_ticks = entries[i].price_ticks;
        inc.size = entries[i].size;
        inc.rpt_seq = hdr.rpt_seq;
        inc.position_no = entries[i].position_no;
        inc.update_action = static_cast<uint8_t>(MDUpdateAction::New);
        inc.entry_type = entries[i].entry_type;
        inc.flags = 0;
        onNew(inc);
    }
}

uint32_t InstrumentBook::exportSnapshotEntries(SbeSnapEntry *out, uint32_t max_out) const {
    uint32_t cnt = 0;
    for (uint8_t side = 0; side < 2; ++side) {
        uint32_t n = num_sorted_[side];
        for (uint32_t li = 0; li < n && cnt < max_out; ++li) {
            const PriceLevel &lvl = levels_[side][sorted_levels_[side][li]];
            int32_t cur = lvl.head_slot;
            uint32_t pos = 1;
            while (cur >= 0 && cnt < max_out) {
                const MboOrder &o = orders_[cur];
                out[cnt].order_id = o.order_id;
                out[cnt].price_ticks = o.price_ticks;
                out[cnt].size = o.size;
                out[cnt].position_no = pos++;
                out[cnt].entry_type = side;
                out[cnt].pad[0] = 0;
                out[cnt].pad[1] = 0;
                out[cnt].pad[2] = 0;
                cnt++;
                cur = o.next_slot;
            }
        }
    }
    return cnt;
}

BookMetrics InstrumentBook::computeMetrics() const {
    BookMetrics m{};
    m.live_orders = live_orders_;
    m.trade_volume = trade_volume_;
    m.last_rpt_seq = last_rpt_seq_;
    if (num_sorted_[0] > 0) {
        m.best_bid = levels_[0][sorted_levels_[0][0]].price_ticks;
        uint32_t lim = num_sorted_[0] < 5u ? num_sorted_[0] : 5u;
        for (uint32_t i = 0; i < lim; ++i) {
            m.bid_top5_qty += levels_[0][sorted_levels_[0][i]].total_qty;
        }
    }
    if (num_sorted_[1] > 0) {
        m.best_ask = levels_[1][sorted_levels_[1][0]].price_ticks;
        uint32_t lim = num_sorted_[1] < 5u ? num_sorted_[1] : 5u;
        for (uint32_t i = 0; i < lim; ++i) {
            m.ask_top5_qty += levels_[1][sorted_levels_[1][i]].total_qty;
        }
    }
    return m;
}

uint64_t InstrumentBook::digest() const {
    uint64_t h = security_id_ ^ (static_cast<uint64_t>(last_rpt_seq_) << 32);
    for (uint8_t side = 0; side < 2; ++side) {
        uint32_t n = num_sorted_[side];
        for (uint32_t li = 0; li < n; ++li) {
            const PriceLevel &lvl = levels_[side][sorted_levels_[side][li]];
            uint64_t lvl_data[3] = {
                static_cast<uint64_t>(lvl.price_ticks),
                static_cast<uint64_t>(lvl.total_qty),
                static_cast<uint64_t>(lvl.order_count),
            };
            h = XXH64(lvl_data, sizeof(lvl_data), h);
            int32_t cur = lvl.head_slot;
            while (cur >= 0) {
                uint64_t od[2] = { orders_[cur].order_id, static_cast<uint64_t>(orders_[cur].size) };
                h = XXH64(od, sizeof(od), h);
                cur = orders_[cur].next_slot;
            }
        }
    }
    return h;
}

} // namespace b3
