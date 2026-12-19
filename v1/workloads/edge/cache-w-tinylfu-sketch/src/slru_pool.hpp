#pragma once

#include <stdint.h>
#include "tinylfu_sketch.hpp"

namespace wtiny {

enum class Segment : uint8_t {
    None = 0,
    Window = 1,
    Probation = 2,
    Protected = 3,
};

struct CacheNode {
    uint64_t key;
    uint64_t val;
    int32_t prev;
    int32_t next;
    Segment seg;
    bool in_use;
};

struct LruList {
    int32_t head = -1; // MRU
    int32_t tail = -1; // LRU
    uint32_t len = 0;
};

struct CacheStats {
    uint32_t hits = 0;
    uint32_t misses = 0;
    uint32_t window_hits = 0;
    uint32_t probation_hits = 0;
    uint32_t protected_hits = 0;
    uint32_t admissions_won = 0;
    uint32_t admissions_rejected = 0;
    uint32_t evictions = 0;
    uint32_t window_resizes = 0;
};

class WTinyLfuCache {
public:
    bool init(uint32_t total_capacity, bool adaptive_window = true);
    bool get(uint64_t key, uint64_t* out_val);
    void put(uint64_t key, uint64_t val);
    bool verify_integrity() const;

    const CacheStats& stats() const { return stats_; }
    const TinyLfuSketch& sketch() const { return sketch_; }
    uint32_t live_count() const {
        return window_.len + probation_.len + protected_.len;
    }
    uint32_t window_cap() const { return cap_window_; }
    uint32_t probation_cap() const { return cap_probation_; }
    uint32_t protected_cap() const { return cap_protected_; }

    uint64_t digest_state() const;

private:
    static constexpr int32_t kSlotEmpty = -1;
    static constexpr int32_t kSlotTomb  = -2;

    struct Slot {
        uint64_t key;
        int32_t node_idx;
    };

    LruList& list_for(Segment seg);
    const LruList& list_for(Segment seg) const;

    void unlink(int32_t idx);
    void push_mru(int32_t idx, Segment seg);
    void move_to_mru(int32_t idx);

    int32_t alloc_node();
    void free_node(int32_t idx);

    int32_t find_slot(uint64_t key) const;
    void insert_slot(uint64_t key, int32_t node_idx);
    void remove_slot(uint64_t key);
    void rehash_table();

    void evict_from_window();
    void demote_protected_tail();
    void maybe_adapt_window();

    TinyLfuSketch sketch_;
    CacheNode* nodes_ = nullptr;
    int32_t* free_stack_ = nullptr;
    Slot* table_ = nullptr;

    uint32_t total_cap_ = 0;
    uint32_t pool_cap_ = 0;
    uint32_t free_top_ = 0;
    uint32_t table_cap_ = 0;
    uint32_t table_mask_ = 0;
    uint32_t tombstones_ = 0;

    uint32_t cap_window_ = 0;
    uint32_t cap_probation_ = 0;
    uint32_t cap_protected_ = 0;
    uint32_t cap_main_ = 0;

    LruList window_;
    LruList probation_;
    LruList protected_;

    bool adaptive_window_ = true;
    uint32_t adapt_ops_ = 0;
    uint32_t adapt_period_ = 0;
    uint32_t last_total_misses_ = 0;
    uint32_t prev_period_misses_ = 0;
    int32_t adapt_step_ = 0;
    int32_t adapt_dir_ = 1;

    CacheStats stats_{};
};

// Simple baseline LRU cache using glorp_malloc for hit-rate comparison
class BaselineLruCache {
public:
    bool init(uint32_t capacity);
    bool access_or_insert(uint64_t key, uint64_t val);
    uint32_t hits() const { return hits_; }
    uint32_t misses() const { return misses_; }

private:
    static constexpr int32_t kSlotEmpty = -1;
    static constexpr int32_t kSlotTomb  = -2;
    struct Slot { uint64_t key; int32_t node_idx; };
    void unlink(int32_t idx);
    void push_mru(int32_t idx);
    int32_t find_slot(uint64_t key) const;
    void insert_slot(uint64_t key, int32_t node_idx);
    void rehash();

    CacheNode* nodes_ = nullptr;
    Slot* table_ = nullptr;
    uint32_t cap_ = 0;
    uint32_t table_cap_ = 0;
    uint32_t table_mask_ = 0;
    uint32_t tombstones_ = 0;
    LruList lru_;
    uint32_t hits_ = 0;
    uint32_t misses_ = 0;
};

} // namespace wtiny
