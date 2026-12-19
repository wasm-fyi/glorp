#include "btree.hpp"
#include <string.h>

void PageCache::init(BTreePage* backing) {
    disk_pages = backing;
    next_page_id = 0;
    clock_hand = 0;
    cache_hits = 0;
    cache_misses = 0;
    page_flushes = 0;
    for (uint32_t i = 0; i < CACHE_SLOTS; ++i) {
        frames[i].valid = false;
        frames[i].dirty = false;
        frames[i].ref_bit = false;
        frames[i].pin_count = 0;
        frames[i].page_id = INVALID_PAGE;
    }
}

BTreePage* PageCache::pin_page(uint32_t page_id) {
    for (uint32_t i = 0; i < CACHE_SLOTS; ++i) {
        if (frames[i].valid && frames[i].page_id == page_id) {
            frames[i].pin_count += 1;
            frames[i].ref_bit = true;
            cache_hits += 1;
            return &frames[i].data;
        }
    }

    cache_misses += 1;
    // Clock replacement to find an unpinned victim frame
    uint32_t victim = INVALID_PAGE;
    for (uint32_t iter = 0; iter < CACHE_SLOTS * 3; ++iter) {
        CacheFrame& f = frames[clock_hand];
        if (!f.valid) {
            victim = clock_hand;
            clock_hand = (clock_hand + 1) % CACHE_SLOTS;
            break;
        }
        if (f.pin_count == 0) {
            if (!f.ref_bit) {
                victim = clock_hand;
                clock_hand = (clock_hand + 1) % CACHE_SLOTS;
                break;
            }
            f.ref_bit = false;
        }
        clock_hand = (clock_hand + 1) % CACHE_SLOTS;
    }
    if (victim == INVALID_PAGE) return nullptr;

    CacheFrame& vf = frames[victim];
    if (vf.valid && vf.dirty) {
        page_update_checksum(&vf.data);
        memcpy(&disk_pages[vf.page_id], &vf.data, PAGE_SIZE);
        page_flushes += 1;
    }
    vf.page_id = page_id;
    vf.valid = true;
    vf.dirty = false;
    vf.ref_bit = true;
    vf.pin_count = 1;
    memcpy(&vf.data, &disk_pages[page_id], PAGE_SIZE);
    return &vf.data;
}

uint32_t PageCache::alloc_page(PageType type, uint8_t level, BTreePage** out_ptr) {
    if (next_page_id >= MAX_STORAGE_PAGES) return INVALID_PAGE;
    uint32_t pid = next_page_id++;
    page_init(&disk_pages[pid], pid, type, level);
    BTreePage* p = pin_page(pid);
    if (out_ptr) *out_ptr = p;
    return pid;
}

void PageCache::unpin_page(uint32_t page_id, bool dirty) {
    for (uint32_t i = 0; i < CACHE_SLOTS; ++i) {
        if (frames[i].valid && frames[i].page_id == page_id) {
            if (dirty) frames[i].dirty = true;
            if (frames[i].pin_count > 0) frames[i].pin_count -= 1;
            return;
        }
    }
}

void PageCache::flush_all() {
    for (uint32_t i = 0; i < CACHE_SLOTS; ++i) {
        if (frames[i].valid && frames[i].dirty) {
            page_update_checksum(&frames[i].data);
            memcpy(&disk_pages[frames[i].page_id], &frames[i].data, PAGE_SIZE);
            frames[i].dirty = false;
            page_flushes += 1;
        }
    }
}

static void load_cursor_entry(BTreeCursor* cur, const BTreePage* leaf, uint32_t slot) {
    cur->cur_key = leaf->keys[slot];
    uint16_t len = leaf->slots[slot].len;
    if (len > sizeof(cur->cur_val)) len = sizeof(cur->cur_val);
    cur->cur_len = len;
    memcpy(cur->cur_val, reinterpret_cast<const uint8_t*>(leaf) + leaf->slots[slot].offset, len);
    cur->valid = true;
}

void BTreeEngine::init(BTreePage* backing) {
    cache.init(backing);
    BTreePage* root = nullptr;
    root_page = cache.alloc_page(PageType::LEAF, 0, &root);
    cache.unpin_page(root_page, true);
    height = 1;
    splits_performed = 0;
    simd_seeks = 0;
    inserts = 0;
    deletes = 0;
}

bool BTreeEngine::seek_ge(BTreeCursor* cur, int32_t key) {
    cur->depth = 0;
    cur->valid = false;
    uint32_t pid = root_page;

    while (true) {
        BTreePage* p = cache.pin_page(pid);
        if (!p) return false;
        simd_seeks += 1;
        uint32_t idx = page_simd_lower_bound(p, key);
        cur->path_pages[cur->depth] = pid;
        cur->path_slots[cur->depth] = static_cast<uint16_t>(idx);
        cur->depth += 1;

        if (p->hdr.type == static_cast<uint8_t>(PageType::LEAF)) {
            if (idx < p->hdr.count) {
                load_cursor_entry(cur, p, idx);
                cache.unpin_page(pid, false);
                return true;
            }
            uint32_t next_pid = p->hdr.right_or_next;
            cache.unpin_page(pid, false);
            if (next_pid == INVALID_PAGE) return false;
            BTreePage* np = cache.pin_page(next_pid);
            if (!np || np->hdr.count == 0) {
                if (np) cache.unpin_page(next_pid, false);
                return false;
            }
            cur->path_pages[cur->depth - 1] = next_pid;
            cur->path_slots[cur->depth - 1] = 0;
            load_cursor_entry(cur, np, 0);
            cache.unpin_page(next_pid, false);
            return true;
        } else {
            // Interior node: keys[i] is max key of children[i]; if key <= keys[i], go children[i]
            uint32_t child = (idx < p->hdr.count) ? p->children[idx] : p->hdr.right_or_next;
            cache.unpin_page(pid, false);
            pid = child;
        }
    }
}

bool BTreeEngine::seek_eq(BTreeCursor* cur, int32_t key) {
    if (!seek_ge(cur, key)) return false;
    if (cur->cur_key != key) {
        cur->valid = false;
        return false;
    }
    return true;
}

bool BTreeEngine::next(BTreeCursor* cur) {
    if (!cur->valid || cur->depth == 0) return false;
    uint32_t pid = cur->path_pages[cur->depth - 1];
    uint16_t slot = cur->path_slots[cur->depth - 1];
    BTreePage* p = cache.pin_page(pid);
    if (!p) return false;

    if (slot + 1 < p->hdr.count) {
        slot += 1;
        cur->path_slots[cur->depth - 1] = slot;
        load_cursor_entry(cur, p, slot);
        cache.unpin_page(pid, false);
        return true;
    }
    uint32_t next_pid = p->hdr.right_or_next;
    cache.unpin_page(pid, false);
    while (next_pid != INVALID_PAGE) {
        BTreePage* np = cache.pin_page(next_pid);
        if (!np) return false;
        if (np->hdr.count > 0) {
            cur->path_pages[cur->depth - 1] = next_pid;
            cur->path_slots[cur->depth - 1] = 0;
            load_cursor_entry(cur, np, 0);
            cache.unpin_page(next_pid, false);
            return true;
        }
        next_pid = np->hdr.right_or_next;
        cache.unpin_page(next_pid, false);
    }
    cur->valid = false;
    return false;
}

bool BTreeEngine::prev(BTreeCursor* cur) {
    if (!cur->valid || cur->depth == 0) return false;
    uint32_t pid = cur->path_pages[cur->depth - 1];
    uint16_t slot = cur->path_slots[cur->depth - 1];
    BTreePage* p = cache.pin_page(pid);
    if (!p) return false;

    if (slot > 0) {
        slot -= 1;
        cur->path_slots[cur->depth - 1] = slot;
        load_cursor_entry(cur, p, slot);
        cache.unpin_page(pid, false);
        return true;
    }
    uint32_t prev_pid = p->hdr.prev_leaf;
    cache.unpin_page(pid, false);
    while (prev_pid != INVALID_PAGE) {
        BTreePage* pp = cache.pin_page(prev_pid);
        if (!pp) return false;
        if (pp->hdr.count > 0) {
            uint16_t last = static_cast<uint16_t>(pp->hdr.count - 1);
            cur->path_pages[cur->depth - 1] = prev_pid;
            cur->path_slots[cur->depth - 1] = last;
            load_cursor_entry(cur, pp, last);
            cache.unpin_page(prev_pid, false);
            return true;
        }
        prev_pid = pp->hdr.prev_leaf;
        cache.unpin_page(prev_pid, false);
    }
    cur->valid = false;
    return false;
}

void BTreeEngine::split_interior(BTreePage* node, uint32_t node_id,
                                 const uint32_t* parent_ids, uint8_t parent_depth) {
    splits_performed += 1;
    uint32_t mid = node->hdr.count / 2;
    int32_t promote_key = node->keys[mid];
    uint32_t left_right_child = node->children[mid];

    BTreePage* right = nullptr;
    uint32_t right_id = cache.alloc_page(PageType::INTERIOR, node->hdr.level, &right);
    if (right_id == INVALID_PAGE) return;

    uint32_t right_count = node->hdr.count - mid - 1;
    memcpy(right->keys, &node->keys[mid + 1], right_count * sizeof(int32_t));
    memcpy(right->children, &node->children[mid + 1], right_count * sizeof(uint32_t));
    right->hdr.count = static_cast<uint16_t>(right_count);
    right->hdr.right_or_next = node->hdr.right_or_next;

    node->hdr.count = static_cast<uint16_t>(mid);
    node->hdr.right_or_next = left_right_child;

    if (parent_depth == 0) {
        BTreePage* new_root = nullptr;
        uint32_t new_root_id = cache.alloc_page(PageType::INTERIOR, node->hdr.level + 1, &new_root);
        if (new_root_id != INVALID_PAGE) {
            new_root->keys[0] = promote_key;
            new_root->children[0] = node_id;
            new_root->hdr.right_or_next = right_id;
            new_root->hdr.count = 1;
            root_page = new_root_id;
            height += 1;
            cache.unpin_page(new_root_id, true);
        }
        cache.unpin_page(right_id, true);
        return;
    }

    uint32_t parent_id = parent_ids[parent_depth - 1];
    BTreePage* parent = cache.pin_page(parent_id);
    if (parent->hdr.count >= MAX_PAGE_KEYS) {
        split_interior(parent, parent_id, parent_ids, parent_depth - 1);
        cache.unpin_page(parent_id, true);
        // Re-locate parent in root-to-node path? Keep capacity generous via MAX_PAGE_KEYS=160
        // and split proactively on full interior pages so parent always has room.
        parent = cache.pin_page(parent_id);
    }
    page_interior_insert(parent, promote_key, node_id, right_id);
    cache.unpin_page(parent_id, true);
    cache.unpin_page(right_id, true);
}

void BTreeEngine::split_leaf(BTreePage* leaf, uint32_t leaf_id,
                             const uint32_t* parent_ids, uint8_t parent_depth) {
    splits_performed += 1;
    page_compact(leaf);

    uint32_t total = leaf->hdr.count;
    uint32_t mid = total / 2;

    BTreePage* right = nullptr;
    uint32_t right_id = cache.alloc_page(PageType::LEAF, 0, &right);
    if (right_id == INVALID_PAGE) return;

    // Link doubly-linked leaf chain
    uint32_t old_next = leaf->hdr.right_or_next;
    right->hdr.right_or_next = old_next;
    right->hdr.prev_leaf = leaf_id;
    leaf->hdr.right_or_next = right_id;
    if (old_next != INVALID_PAGE) {
        BTreePage* old_np = cache.pin_page(old_next);
        if (old_np) {
            old_np->hdr.prev_leaf = right_id;
            cache.unpin_page(old_next, true);
        }
    }

    // Move upper half [mid..total) to right leaf
    for (uint32_t i = mid; i < total; ++i) {
        const uint8_t* val = reinterpret_cast<const uint8_t*>(leaf) + leaf->slots[i].offset;
        page_leaf_insert(right, leaf->keys[i], val, leaf->slots[i].len);
    }
    // Truncate left leaf and compact dead bytes
    for (uint32_t i = mid; i < total; ++i) {
        leaf->hdr.fragmented = static_cast<uint16_t>(leaf->hdr.fragmented + leaf->slots[i].len);
    }
    leaf->hdr.count = static_cast<uint16_t>(mid);
    page_compact(leaf);

    // Separator key is max key in left leaf (since interior uses key <= keys[i])
    int32_t sep_key = leaf->keys[mid - 1];

    if (parent_depth == 0) {
        BTreePage* new_root = nullptr;
        uint32_t new_root_id = cache.alloc_page(PageType::INTERIOR, 1, &new_root);
        if (new_root_id != INVALID_PAGE) {
            new_root->keys[0] = sep_key;
            new_root->children[0] = leaf_id;
            new_root->hdr.right_or_next = right_id;
            new_root->hdr.count = 1;
            root_page = new_root_id;
            height += 1;
            cache.unpin_page(new_root_id, true);
        }
        cache.unpin_page(right_id, true);
        return;
    }

    uint32_t parent_id = parent_ids[parent_depth - 1];
    BTreePage* parent = cache.pin_page(parent_id);
    page_interior_insert(parent, sep_key, leaf_id, right_id);
    if (parent->hdr.count >= MAX_PAGE_KEYS - 2) {
        split_interior(parent, parent_id, parent_ids, parent_depth - 1);
    }
    cache.unpin_page(parent_id, true);
    cache.unpin_page(right_id, true);
}

bool BTreeEngine::insert(int32_t key, const uint8_t* val, uint16_t len) {
    uint32_t path[MAX_TREE_DEPTH];
    uint8_t depth = 0;
    uint32_t pid = root_page;

    while (true) {
        BTreePage* p = cache.pin_page(pid);
        if (!p) return false;
        simd_seeks += 1;
        if (p->hdr.type == static_cast<uint8_t>(PageType::LEAF)) {
            if (!page_leaf_insert(p, key, val, len)) {
                split_leaf(p, pid, path, depth);
                cache.unpin_page(pid, true);
                // Retry insert after split
                return insert(key, val, len);
            }
            inserts += 1;
            cache.unpin_page(pid, true);
            return true;
        }
        // Proactive split on nearly full interior node during descent
        if (p->hdr.count >= MAX_PAGE_KEYS - 2) {
            split_interior(p, pid, path, depth);
            cache.unpin_page(pid, true);
            return insert(key, val, len);
        }
        uint32_t idx = page_simd_lower_bound(p, key);
        uint32_t child = (idx < p->hdr.count) ? p->children[idx] : p->hdr.right_or_next;
        path[depth++] = pid;
        cache.unpin_page(pid, false);
        pid = child;
    }
}

bool BTreeEngine::remove(int32_t key) {
    uint32_t pid = root_page;
    while (true) {
        BTreePage* p = cache.pin_page(pid);
        if (!p) return false;
        simd_seeks += 1;
        if (p->hdr.type == static_cast<uint8_t>(PageType::LEAF)) {
            bool ok = page_leaf_delete(p, key);
            if (ok) deletes += 1;
            cache.unpin_page(pid, ok);
            return ok;
        }
        uint32_t idx = page_simd_lower_bound(p, key);
        uint32_t child = (idx < p->hdr.count) ? p->children[idx] : p->hdr.right_or_next;
        cache.unpin_page(pid, false);
        pid = child;
    }
}

bool BTreeEngine::verify_invariants(uint32_t* out_leaf_keys) {
    cache.flush_all();
    // Descend to leftmost leaf
    uint32_t pid = root_page;
    while (true) {
        const BTreePage* p = &cache.disk_pages[pid];
        if (!page_verify_checksum(p)) return false;
        if (p->hdr.type == static_cast<uint8_t>(PageType::LEAF)) break;
        pid = (p->hdr.count > 0) ? p->children[0] : p->hdr.right_or_next;
    }

    uint32_t total = 0;
    bool has_prev = false;
    int32_t prev_key = 0;
    while (pid != INVALID_PAGE) {
        const BTreePage* p = &cache.disk_pages[pid];
        if (!page_verify_checksum(p)) return false;
        for (uint16_t i = 0; i < p->hdr.count; ++i) {
            if (has_prev && p->keys[i] <= prev_key) return false;
            prev_key = p->keys[i];
            has_prev = true;
            total += 1;
        }
        pid = p->hdr.right_or_next;
    }
    if (out_leaf_keys) *out_leaf_keys = total;
    return true;
}
