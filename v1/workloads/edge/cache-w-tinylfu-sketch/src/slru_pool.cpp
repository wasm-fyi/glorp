#include "slru_pool.hpp"
#include "hash_util.hpp"
#include "glorp_shim.h"

namespace wtiny {

static uint32_t next_pow2(uint32_t x) {
    if (x <= 16) return 16;
    x--;
    x |= x >> 1;
    x |= x >> 2;
    x |= x >> 4;
    x |= x >> 8;
    x |= x >> 16;
    return x + 1;
}

bool WTinyLfuCache::init(uint32_t total_capacity, bool adaptive_window) {
    if (total_capacity < 16) total_capacity = 16;
    total_cap_ = total_capacity;
    pool_cap_ = total_capacity + 4;
    adaptive_window_ = adaptive_window;

    // Initial Caffeine split: 5% Window, 95% Main (20% Probation, 80% Protected)
    cap_window_ = total_capacity / 20u;
    if (cap_window_ < 2) cap_window_ = 2;
    cap_main_ = total_capacity - cap_window_;
    cap_protected_ = (cap_main_ * 4u) / 5u;
    cap_probation_ = cap_main_ - cap_protected_;

    if (!sketch_.init(total_capacity)) return false;

    nodes_ = static_cast<CacheNode*>(glorp_malloc(pool_cap_ * sizeof(CacheNode)));
    free_stack_ = static_cast<int32_t*>(glorp_malloc(pool_cap_ * sizeof(int32_t)));
    table_cap_ = next_pow2(pool_cap_ * 2u);
    table_mask_ = table_cap_ - 1u;
    table_ = static_cast<Slot*>(glorp_malloc(table_cap_ * sizeof(Slot)));
    if (!nodes_ || !free_stack_ || !table_) return false;

    for (uint32_t i = 0; i < pool_cap_; i++) {
        nodes_[i] = CacheNode{0, 0, -1, -1, Segment::None, false};
        free_stack_[i] = static_cast<int32_t>(pool_cap_ - 1u - i);
    }
    free_top_ = pool_cap_;
    for (uint32_t i = 0; i < table_cap_; i++) {
        table_[i] = Slot{0, kSlotEmpty};
    }

    tombstones_ = 0;
    window_ = LruList{};
    probation_ = LruList{};
    protected_ = LruList{};
    stats_ = CacheStats{};

    adapt_period_ = total_capacity * 2u;
    adapt_ops_ = 0;
    last_total_misses_ = 0;
    prev_period_misses_ = 0;
    adapt_step_ = static_cast<int32_t>(total_capacity / 16u);
    if (adapt_step_ < 1) adapt_step_ = 1;
    adapt_dir_ = 1;

    return true;
}

LruList& WTinyLfuCache::list_for(Segment seg) {
    if (seg == Segment::Window) return window_;
    if (seg == Segment::Probation) return probation_;
    return protected_;
}

const LruList& WTinyLfuCache::list_for(Segment seg) const {
    if (seg == Segment::Window) return window_;
    if (seg == Segment::Probation) return probation_;
    return protected_;
}

void WTinyLfuCache::unlink(int32_t idx) {
    CacheNode& n = nodes_[idx];
    LruList& lst = list_for(n.seg);
    if (n.prev >= 0) nodes_[n.prev].next = n.next;
    else lst.head = n.next;
    if (n.next >= 0) nodes_[n.next].prev = n.prev;
    else lst.tail = n.prev;
    n.prev = -1;
    n.next = -1;
    n.seg = Segment::None;
    lst.len--;
}

void WTinyLfuCache::push_mru(int32_t idx, Segment seg) {
    LruList& lst = list_for(seg);
    CacheNode& n = nodes_[idx];
    n.seg = seg;
    n.prev = -1;
    n.next = lst.head;
    if (lst.head >= 0) nodes_[lst.head].prev = idx;
    lst.head = idx;
    if (lst.tail < 0) lst.tail = idx;
    lst.len++;
}

void WTinyLfuCache::move_to_mru(int32_t idx) {
    Segment seg = nodes_[idx].seg;
    if (list_for(seg).head == idx) return;
    unlink(idx);
    push_mru(idx, seg);
}

int32_t WTinyLfuCache::alloc_node() {
    free_top_--;
    return free_stack_[free_top_];
}

void WTinyLfuCache::free_node(int32_t idx) {
    nodes_[idx].in_use = false;
    nodes_[idx].seg = Segment::None;
    free_stack_[free_top_] = idx;
    free_top_++;
}

int32_t WTinyLfuCache::find_slot(uint64_t key) const {
    uint32_t idx = static_cast<uint32_t>(hash_key64(key)) & table_mask_;
    for (uint32_t p = 0; p < table_cap_; p++) {
        int32_t ni = table_[idx].node_idx;
        if (ni == kSlotEmpty) return -1;
        if (ni >= 0 && table_[idx].key == key) return static_cast<int32_t>(idx);
        idx = (idx + 1u) & table_mask_;
    }
    return -1;
}

void WTinyLfuCache::rehash_table() {
    for (uint32_t i = 0; i < table_cap_; i++) {
        table_[i] = Slot{0, kSlotEmpty};
    }
    tombstones_ = 0;
    for (uint32_t i = 0; i < pool_cap_; i++) {
        if (nodes_[i].in_use) {
            insert_slot(nodes_[i].key, static_cast<int32_t>(i));
        }
    }
}

void WTinyLfuCache::insert_slot(uint64_t key, int32_t node_idx) {
    if (tombstones_ > table_cap_ / 4u) {
        rehash_table();
    }
    uint32_t idx = static_cast<uint32_t>(hash_key64(key)) & table_mask_;
    int32_t first_tomb = -1;
    for (uint32_t p = 0; p < table_cap_; p++) {
        int32_t ni = table_[idx].node_idx;
        if (ni == kSlotEmpty) {
            uint32_t target = (first_tomb >= 0) ? static_cast<uint32_t>(first_tomb) : idx;
            if (first_tomb >= 0) tombstones_--;
            table_[target].key = key;
            table_[target].node_idx = node_idx;
            return;
        }
        if (ni == kSlotTomb && first_tomb < 0) {
            first_tomb = static_cast<int32_t>(idx);
        } else if (ni >= 0 && table_[idx].key == key) {
            table_[idx].node_idx = node_idx;
            return;
        }
        idx = (idx + 1u) & table_mask_;
    }
}

void WTinyLfuCache::remove_slot(uint64_t key) {
    int32_t s = find_slot(key);
    if (s >= 0) {
        table_[s].node_idx = kSlotTomb;
        tombstones_++;
    }
}

void WTinyLfuCache::demote_protected_tail() {
    while (protected_.len > cap_protected_ && protected_.tail >= 0) {
        int32_t tail_idx = protected_.tail;
        unlink(tail_idx);
        push_mru(tail_idx, Segment::Probation);
    }
}

void WTinyLfuCache::evict_from_window() {
    while (window_.len > cap_window_ && window_.tail >= 0) {
        int32_t cand = window_.tail;
        unlink(cand);

        // If Main still has room, promote directly into Probation MRU
        if (probation_.len + protected_.len < cap_main_) {
            push_mru(cand, Segment::Probation);
            continue;
        }

        // Main is full: compete cand against Probation LRU tail (or Protected tail if Probation empty)
        int32_t victim = probation_.tail >= 0 ? probation_.tail : protected_.tail;
        if (victim < 0) {
            remove_slot(nodes_[cand].key);
            free_node(cand);
            stats_.evictions++;
            continue;
        }

        uint32_t cand_freq = sketch_.estimate(nodes_[cand].key);
        uint32_t vic_freq = sketch_.estimate(nodes_[victim].key);
        if (cand_freq > vic_freq) {
            unlink(victim);
            remove_slot(nodes_[victim].key);
            free_node(victim);
            push_mru(cand, Segment::Probation);
            stats_.admissions_won++;
            stats_.evictions++;
        } else {
            remove_slot(nodes_[cand].key);
            free_node(cand);
            stats_.admissions_rejected++;
            stats_.evictions++;
        }
    }
}

void WTinyLfuCache::maybe_adapt_window() {
    if (!adaptive_window_) return;
    adapt_ops_++;
    if (adapt_ops_ < adapt_period_) return;
    adapt_ops_ = 0;

    uint32_t cur_misses = stats_.misses - last_total_misses_;
    last_total_misses_ = stats_.misses;

    uint32_t min_win = 2;
    uint32_t max_win = (total_cap_ * 40u) / 100u;
    if (max_win < min_win) max_win = min_win;

    if (prev_period_misses_ > 0 && cur_misses > prev_period_misses_) {
        adapt_dir_ = -adapt_dir_;
        if (adapt_step_ > 1) adapt_step_ = (adapt_step_ * 3) / 4;
        if (adapt_step_ < 1) adapt_step_ = 1;
    }
    prev_period_misses_ = cur_misses;

    int32_t delta = adapt_dir_ * adapt_step_;
    int32_t next_win = static_cast<int32_t>(cap_window_) + delta;
    if (next_win <= static_cast<int32_t>(min_win)) {
        next_win = static_cast<int32_t>(min_win);
        adapt_dir_ = 1;
    } else if (next_win >= static_cast<int32_t>(max_win)) {
        next_win = static_cast<int32_t>(max_win);
        adapt_dir_ = -1;
    }

    uint32_t new_win = static_cast<uint32_t>(next_win);
    if (new_win != cap_window_) {
        cap_window_ = new_win;
        cap_main_ = total_cap_ - cap_window_;
        cap_protected_ = (cap_main_ * 4u) / 5u;
        cap_probation_ = cap_main_ - cap_protected_;
        stats_.window_resizes++;
        demote_protected_tail();
        while (probation_.len + protected_.len > cap_main_) {
            int32_t victim = probation_.tail >= 0 ? probation_.tail : protected_.tail;
            if (victim < 0) break;
            unlink(victim);
            remove_slot(nodes_[victim].key);
            free_node(victim);
            stats_.evictions++;
        }
        evict_from_window();
    }
}

bool WTinyLfuCache::get(uint64_t key, uint64_t* out_val) {
    sketch_.increment(key);
    int32_t s = find_slot(key);
    if (s < 0) {
        stats_.misses++;
        maybe_adapt_window();
        return false;
    }

    int32_t idx = table_[s].node_idx;
    stats_.hits++;
    Segment seg = nodes_[idx].seg;
    if (seg == Segment::Window) {
        stats_.window_hits++;
        move_to_mru(idx);
    } else if (seg == Segment::Probation) {
        stats_.probation_hits++;
        unlink(idx);
        push_mru(idx, Segment::Protected);
        demote_protected_tail();
    } else {
        stats_.protected_hits++;
        move_to_mru(idx);
    }

    if (out_val) *out_val = nodes_[idx].val;
    maybe_adapt_window();
    return true;
}

void WTinyLfuCache::put(uint64_t key, uint64_t val) {
    sketch_.increment(key);
    int32_t s = find_slot(key);
    if (s >= 0) {
        int32_t idx = table_[s].node_idx;
        nodes_[idx].val = val;
        if (nodes_[idx].seg == Segment::Probation) {
            unlink(idx);
            push_mru(idx, Segment::Protected);
            demote_protected_tail();
        } else {
            move_to_mru(idx);
        }
        return;
    }

    int32_t idx = alloc_node();
    nodes_[idx].key = key;
    nodes_[idx].val = val;
    nodes_[idx].in_use = true;
    push_mru(idx, Segment::Window);
    insert_slot(key, idx);
    evict_from_window();
}

bool WTinyLfuCache::verify_integrity() const {
    auto check_list = [&](const LruList& lst, Segment expected) -> uint32_t {
        uint32_t n = 0;
        int32_t cur = lst.head;
        int32_t prev = -1;
        while (cur >= 0) {
            if (!nodes_[cur].in_use || nodes_[cur].seg != expected || nodes_[cur].prev != prev) {
                return 0xFFFFFFFFu;
            }
            if (find_slot(nodes_[cur].key) < 0) return 0xFFFFFFFFu;
            n++;
            if (n > pool_cap_) return 0xFFFFFFFFu;
            prev = cur;
            cur = nodes_[cur].next;
        }
        if (prev != lst.tail || n != lst.len) return 0xFFFFFFFFu;
        return n;
    };

    uint32_t cw = check_list(window_, Segment::Window);
    uint32_t cb = check_list(probation_, Segment::Probation);
    uint32_t cp = check_list(protected_, Segment::Protected);
    if (cw == 0xFFFFFFFFu || cb == 0xFFFFFFFFu || cp == 0xFFFFFFFFu) return false;
    if (cw > cap_window_ || cp > cap_protected_) return false;
    if (cw + cb + cp > total_cap_) return false;
    return true;
}

uint64_t WTinyLfuCache::digest_state() const {
    uint64_t h = 14695981039346656037ULL;
    const LruList* lists[3] = { &window_, &probation_, &protected_ };
    for (int li = 0; li < 3; li++) {
        int32_t cur = lists[li]->head;
        while (cur >= 0) {
            h = mix_checksum(h, nodes_[cur].key ^ nodes_[cur].val ^ static_cast<uint64_t>(li));
            cur = nodes_[cur].next;
        }
    }
    return h;
}

// --- Baseline LRU Cache ---

bool BaselineLruCache::init(uint32_t capacity) {
    cap_ = capacity;
    table_cap_ = next_pow2(capacity * 2u);
    table_mask_ = table_cap_ - 1u;
    nodes_ = static_cast<CacheNode*>(glorp_malloc(capacity * sizeof(CacheNode)));
    table_ = static_cast<Slot*>(glorp_malloc(table_cap_ * sizeof(Slot)));
    if (!nodes_ || !table_) return false;

    for (uint32_t i = 0; i < capacity; i++) {
        nodes_[i] = CacheNode{0, 0, -1, -1, Segment::Window, false};
    }
    for (uint32_t i = 0; i < table_cap_; i++) {
        table_[i] = Slot{0, kSlotEmpty};
    }
    tombstones_ = 0;
    lru_ = LruList{};
    hits_ = 0;
    misses_ = 0;
    return true;
}

void BaselineLruCache::unlink(int32_t idx) {
    CacheNode& n = nodes_[idx];
    if (n.prev >= 0) nodes_[n.prev].next = n.next;
    else lru_.head = n.next;
    if (n.next >= 0) nodes_[n.next].prev = n.prev;
    else lru_.tail = n.prev;
    n.prev = -1;
    n.next = -1;
    lru_.len--;
}

void BaselineLruCache::push_mru(int32_t idx) {
    CacheNode& n = nodes_[idx];
    n.prev = -1;
    n.next = lru_.head;
    if (lru_.head >= 0) nodes_[lru_.head].prev = idx;
    lru_.head = idx;
    if (lru_.tail < 0) lru_.tail = idx;
    lru_.len++;
}

int32_t BaselineLruCache::find_slot(uint64_t key) const {
    uint32_t idx = static_cast<uint32_t>(hash_key64(key)) & table_mask_;
    for (uint32_t p = 0; p < table_cap_; p++) {
        int32_t ni = table_[idx].node_idx;
        if (ni == kSlotEmpty) return -1;
        if (ni >= 0 && table_[idx].key == key) return static_cast<int32_t>(idx);
        idx = (idx + 1u) & table_mask_;
    }
    return -1;
}

void BaselineLruCache::rehash() {
    for (uint32_t i = 0; i < table_cap_; i++) table_[i] = Slot{0, kSlotEmpty};
    tombstones_ = 0;
    for (uint32_t i = 0; i < cap_; i++) {
        if (nodes_[i].in_use) insert_slot(nodes_[i].key, static_cast<int32_t>(i));
    }
}

void BaselineLruCache::insert_slot(uint64_t key, int32_t node_idx) {
    if (tombstones_ > table_cap_ / 4u) rehash();
    uint32_t idx = static_cast<uint32_t>(hash_key64(key)) & table_mask_;
    int32_t first_tomb = -1;
    for (uint32_t p = 0; p < table_cap_; p++) {
        int32_t ni = table_[idx].node_idx;
        if (ni == kSlotEmpty) {
            uint32_t target = (first_tomb >= 0) ? static_cast<uint32_t>(first_tomb) : idx;
            if (first_tomb >= 0) tombstones_--;
            table_[target].key = key;
            table_[target].node_idx = node_idx;
            return;
        }
        if (ni == kSlotTomb && first_tomb < 0) first_tomb = static_cast<int32_t>(idx);
        idx = (idx + 1u) & table_mask_;
    }
}

bool BaselineLruCache::access_or_insert(uint64_t key, uint64_t val) {
    int32_t s = find_slot(key);
    if (s >= 0) {
        int32_t idx = table_[s].node_idx;
        hits_++;
        if (lru_.head != idx) {
            unlink(idx);
            push_mru(idx);
        }
        return true;
    }
    misses_++;
    int32_t idx = -1;
    if (lru_.len < cap_) {
        idx = static_cast<int32_t>(lru_.len);
    } else {
        idx = lru_.tail;
        int32_t old_s = find_slot(nodes_[idx].key);
        if (old_s >= 0) {
            table_[old_s].node_idx = kSlotTomb;
            tombstones_++;
        }
        unlink(idx);
    }
    nodes_[idx].key = key;
    nodes_[idx].val = val;
    nodes_[idx].in_use = true;
    push_mru(idx);
    insert_slot(key, idx);
    return false;
}

} // namespace wtiny
