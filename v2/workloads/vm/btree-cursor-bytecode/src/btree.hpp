#pragma once
#include "page.hpp"

static constexpr uint32_t MAX_STORAGE_PAGES = 256;
static constexpr uint32_t CACHE_SLOTS = 64;
static constexpr uint32_t MAX_TREE_DEPTH = 8;

struct CacheFrame {
    uint32_t page_id;
    uint32_t pin_count;
    bool     valid;
    bool     dirty;
    bool     ref_bit;
    BTreePage data;
};

struct PageCache {
    BTreePage* disk_pages; // backing store of MAX_STORAGE_PAGES
    uint32_t   next_page_id;
    uint32_t   clock_hand;
    uint64_t   cache_hits;
    uint64_t   cache_misses;
    uint64_t   page_flushes;
    CacheFrame frames[CACHE_SLOTS];

    void init(BTreePage* backing);
    BTreePage* pin_page(uint32_t page_id);
    uint32_t alloc_page(PageType type, uint8_t level, BTreePage** out_ptr);
    void unpin_page(uint32_t page_id, bool dirty);
    void flush_all();
};

struct BTreeCursor {
    uint32_t path_pages[MAX_TREE_DEPTH];
    uint16_t path_slots[MAX_TREE_DEPTH];
    uint8_t  depth;
    bool     valid;
    int32_t  cur_key;
    uint16_t cur_len;
    uint8_t  cur_val[128];
};

struct BTreeEngine {
    PageCache cache;
    uint32_t  root_page;
    uint8_t   height;
    uint64_t  splits_performed;
    uint64_t  simd_seeks;
    uint64_t  inserts;
    uint64_t  deletes;

    void init(BTreePage* backing);
    bool seek_ge(BTreeCursor* cur, int32_t key);
    bool seek_eq(BTreeCursor* cur, int32_t key);
    bool next(BTreeCursor* cur);
    bool prev(BTreeCursor* cur);
    bool insert(int32_t key, const uint8_t* val, uint16_t len);
    bool remove(int32_t key);
    bool verify_invariants(uint32_t* out_leaf_keys);

private:
    void split_leaf(BTreePage* leaf, uint32_t leaf_id,
                    const uint32_t* parent_ids, uint8_t parent_depth);
    void split_interior(BTreePage* node, uint32_t node_id,
                        const uint32_t* parent_ids, uint8_t parent_depth);
};
