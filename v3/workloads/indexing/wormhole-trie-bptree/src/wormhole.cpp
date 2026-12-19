#include "wormhole.hpp"
#include "glorp_shim.h"

static inline int key_cmp(const uint8_t *a, uint16_t alen, const uint8_t *b, uint16_t blen) {
    uint16_t m = alen < blen ? alen : blen;
    for (uint16_t i = 0; i < m; i++) {
        if (a[i] != b[i]) return (a[i] < b[i]) ? -1 : 1;
    }
    if (alen < blen) return -1;
    if (alen > blen) return 1;
    return 0;
}

static inline uint8_t *dup_bytes(const uint8_t *src, uint16_t len) {
    uint8_t *p = (uint8_t *)glorp_malloc(len ? len : 1);
    for (uint16_t i = 0; i < len; i++) p[i] = src[i];
    return p;
}

static inline void set_bitmap_bit(uint64_t bm[4], uint8_t ch) {
    bm[ch >> 6] |= (1ULL << (ch & 63u));
}

static inline bool has_bitmap_bit(const uint64_t bm[4], uint8_t ch) {
    return ((bm[ch >> 6] >> (ch & 63u)) & 1ULL) != 0;
}

// Finds largest set bit < `ch` in 256-bit bitmap, or -1 if none
static inline int prev_bitmap_bit(const uint64_t bm[4], uint8_t ch) {
    int word = ch >> 6;
    uint32_t bit = ch & 63u;
    uint64_t mask = (bit == 0) ? 0ULL : ((1ULL << bit) - 1ULL);
    uint64_t w = bm[word] & mask;
    if (w != 0) {
        return (word << 6) + (63 - __builtin_clzll(w));
    }
    for (int i = word - 1; i >= 0; i--) {
        if (bm[i] != 0) {
            return (i << 6) + (63 - __builtin_clzll(bm[i]));
        }
    }
    return -1;
}

static inline int next_bitmap_bit(const uint64_t bm[4], uint8_t ch) {
    int word = ch >> 6;
    uint32_t bit = ch & 63u;
    uint64_t mask = (bit == 63u) ? 0ULL : (~0ULL << (bit + 1u));
    uint64_t w = bm[word] & mask;
    if (w != 0) {
        return (word << 6) + __builtin_ctzll(w);
    }
    for (int i = word + 1; i < 4; i++) {
        if (bm[i] != 0) {
            return (i << 6) + __builtin_ctzll(bm[i]);
        }
    }
    return -1;
}

static WormLeaf *alloc_leaf(const uint8_t *anchor, uint16_t anchor_len) {
    WormLeaf *leaf = (WormLeaf *)glorp_calloc(1, sizeof(WormLeaf));
    leaf->anchor = dup_bytes(anchor, anchor_len);
    leaf->anchor_len = anchor_len;
    return leaf;
}

static MetaNode *alloc_meta(const uint8_t *prefix, uint16_t len, WormLeaf *leaf) {
    MetaNode *m = (MetaNode *)glorp_calloc(1, sizeof(MetaNode));
    m->prefix = dup_bytes(prefix, len);
    m->prefix_len = len;
    m->left_leaf = leaf;
    m->right_leaf = leaf;
    return m;
}

void WormholeIndex::init() {
    prefix_map.init(256u);
    head_leaf = alloc_leaf(nullptr, 0);
    max_anchor_len = 0;
    total_keys = 0;
    leaf_count = 1;

    MetaNode *root_meta = alloc_meta(nullptr, 0, head_leaf);
    root_meta->exact_leaf = head_leaf;
    prefix_map.insert_or_assign(root_meta, worm_hash_prefix(nullptr, 0));
}

void WormholeIndex::register_anchor_prefixes(WormLeaf *leaf) {
    if (leaf->anchor_len > max_anchor_len) {
        max_anchor_len = leaf->anchor_len;
    }

    uint64_t h = worm_hash_prefix(leaf->anchor, 0);
    MetaNode *root_m = prefix_map.find(leaf->anchor, 0, h);
    if (root_m && key_cmp(leaf->anchor, leaf->anchor_len, root_m->right_leaf->anchor, root_m->right_leaf->anchor_len) > 0) {
        root_m->right_leaf = leaf;
    }
    if (root_m && leaf->anchor_len > 0) {
        set_bitmap_bit(root_m->bitmap, leaf->anchor[0]);
    }

    for (uint16_t plen = 1; plen <= leaf->anchor_len; plen++) {
        uint64_t ph = worm_hash_prefix(leaf->anchor, plen);
        MetaNode *m = prefix_map.find(leaf->anchor, plen, ph);
        if (m == nullptr) {
            m = alloc_meta(leaf->anchor, plen, leaf);
            prefix_map.insert_or_assign(m, ph);
        } else {
            if (key_cmp(leaf->anchor, leaf->anchor_len, m->left_leaf->anchor, m->left_leaf->anchor_len) < 0) {
                m->left_leaf = leaf;
            }
            if (key_cmp(leaf->anchor, leaf->anchor_len, m->right_leaf->anchor, m->right_leaf->anchor_len) > 0) {
                m->right_leaf = leaf;
            }
        }
        if (plen < leaf->anchor_len) {
            set_bitmap_bit(m->bitmap, leaf->anchor[plen]);
        } else {
            m->exact_leaf = leaf;
        }
    }
}

// Binary search on prefix length in Swiss-hashed MetaTrie to find target leaf
WormLeaf *WormholeIndex::locate_leaf(const uint8_t *key, uint16_t len) const {
    uint16_t hi = len < max_anchor_len ? len : max_anchor_len;
    uint16_t lo = 0;
    MetaNode *lpm = prefix_map.find(key, 0, worm_hash_prefix(key, 0));

    while (lo < hi) {
        uint16_t mid = lo + ((hi - lo + 1u) >> 1);
        MetaNode *m = prefix_map.find(key, mid, worm_hash_prefix(key, mid));
        if (m != nullptr) {
            lpm = m;
            lo = mid;
        } else {
            hi = mid - 1u;
        }
    }

    WormLeaf *cand = head_leaf;
    if (lpm != nullptr) {
        uint16_t lcp = lpm->prefix_len;
        if (len == lcp) {
            // Key equals prefix: cannot exceed lpm->left_leaf's predecessor
            cand = lpm->left_leaf;
        } else {
            uint8_t next_ch = key[lcp];
            if (has_bitmap_bit(lpm->bitmap, next_ch)) {
                // Follow longest child? Actually jump to left_leaf/right_leaf midpoint
                cand = lpm->left_leaf;
            } else {
                int p = prev_bitmap_bit(lpm->bitmap, next_ch);
                if (p >= 0) {
                    // Use rightmost leaf of preceding child branch!
                    uint8_t buf[WORM_MAX_KEY];
                    for (uint16_t i = 0; i < lcp; i++) buf[i] = key[i];
                    buf[lcp] = (uint8_t)p;
                    MetaNode *pm = prefix_map.find(buf, lcp + 1u, worm_hash_prefix(buf, lcp + 1u));
                    cand = pm ? pm->right_leaf : lpm->left_leaf;
                } else {
                    int nx = next_bitmap_bit(lpm->bitmap, next_ch);
                    if (nx >= 0) {
                        uint8_t buf[WORM_MAX_KEY];
                        for (uint16_t i = 0; i < lcp; i++) buf[i] = key[i];
                        buf[lcp] = (uint8_t)nx;
                        MetaNode *nm = prefix_map.find(buf, lcp + 1u, worm_hash_prefix(buf, lcp + 1u));
                        cand = nm ? nm->left_leaf : lpm->left_leaf;
                    } else {
                        cand = lpm->left_leaf;
                    }
                }
            }
        }
    }

    // Refine locally along doubly-linked B+Tree leaf chain so cand->anchor <= key < cand->next->anchor
    while (cand->next != nullptr &&
           key_cmp(key, len, cand->next->anchor, cand->next->anchor_len) >= 0) {
        cand = cand->next;
    }
    while (cand->prev != nullptr &&
           key_cmp(key, len, cand->anchor, cand->anchor_len) < 0) {
        cand = cand->prev;
    }
    return cand;
}

static int leaf_find_pos(const WormLeaf *leaf, const uint8_t *key, uint16_t len, bool *exact) {
    int lo = 0;
    int hi = (int)leaf->count;
    while (lo < hi) {
        int mid = lo + ((hi - lo) >> 1);
        int c = key_cmp(leaf->entries[mid].key, leaf->entries[mid].key_len, key, len);
        if (c == 0) {
            *exact = true;
            return mid;
        }
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }
    *exact = false;
    return lo;
}

bool WormholeIndex::get(const uint8_t *key, uint16_t len, uint64_t *out_val) const {
    WormLeaf *leaf = locate_leaf(key, len);
    bool exact = false;
    int pos = leaf_find_pos(leaf, key, len, &exact);
    if (!exact) return false;
    *out_val = leaf->entries[pos].val;
    return true;
}

void WormholeIndex::split_leaf(WormLeaf *leaf) {
    uint16_t mid = leaf->count >> 1;
    WormLeaf *right = alloc_leaf(leaf->entries[mid].key, leaf->entries[mid].key_len);
    uint16_t rcnt = leaf->count - mid;
    for (uint16_t i = 0; i < rcnt; i++) {
        right->entries[i] = leaf->entries[mid + i];
    }
    right->count = rcnt;
    leaf->count = mid;

    right->prev = leaf;
    right->next = leaf->next;
    if (leaf->next != nullptr) leaf->next->prev = right;
    leaf->next = right;
    leaf_count++;

    register_anchor_prefixes(right);
}

void WormholeIndex::put(const uint8_t *key, uint16_t len, uint64_t val) {
    WormLeaf *leaf = locate_leaf(key, len);
    bool exact = false;
    int pos = leaf_find_pos(leaf, key, len, &exact);
    if (exact) {
        leaf->entries[pos].val = val;
        return;
    }

    if (leaf->count >= WORM_LEAF_CAP) {
        split_leaf(leaf);
        if (leaf->next != nullptr &&
            key_cmp(key, len, leaf->next->anchor, leaf->next->anchor_len) >= 0) {
            leaf = leaf->next;
        }
        pos = leaf_find_pos(leaf, key, len, &exact);
        if (exact) {
            leaf->entries[pos].val = val;
            return;
        }
    }

    for (int i = (int)leaf->count; i > pos; i--) {
        leaf->entries[i] = leaf->entries[i - 1];
    }
    leaf->entries[pos].key = dup_bytes(key, len);
    leaf->entries[pos].key_len = len;
    leaf->entries[pos].tag = len ? key[0] : 0;
    leaf->entries[pos].val = val;
    leaf->count++;
    total_keys++;
}

bool WormholeIndex::del(const uint8_t *key, uint16_t len) {
    WormLeaf *leaf = locate_leaf(key, len);
    bool exact = false;
    int pos = leaf_find_pos(leaf, key, len, &exact);
    if (!exact) return false;

    glorp_free(leaf->entries[pos].key);
    for (int i = pos; i + 1 < (int)leaf->count; i++) {
        leaf->entries[i] = leaf->entries[i + 1];
    }
    leaf->count--;
    total_keys--;
    return true;
}

uint32_t WormholeIndex::range_scan(const uint8_t *start_key, uint16_t start_len,
                                   uint32_t limit, uint64_t *out_hash) const {
    WormLeaf *leaf = locate_leaf(start_key, start_len);
    bool exact = false;
    int pos = leaf_find_pos(leaf, start_key, start_len, &exact);

    uint64_t h = glorp_fnv1a64_init();
    uint32_t scanned = 0;
    while (leaf != nullptr && scanned < limit) {
        for (int i = pos; i < (int)leaf->count && scanned < limit; i++) {
            h = glorp_fnv1a64_bytes(h, leaf->entries[i].key, leaf->entries[i].key_len);
            h = glorp_fnv1a64_u64(h, leaf->entries[i].val);
            scanned++;
        }
        leaf = leaf->next;
        pos = 0;
    }
    *out_hash = h;
    return scanned;
}

bool WormholeIndex::verify_invariants() const {
    const WormLeaf *cur = head_leaf;
    size_t seen_keys = 0;
    size_t seen_leaves = 0;
    while (cur != nullptr) {
        seen_leaves++;
        for (uint16_t i = 0; i < cur->count; i++) {
            if (key_cmp(cur->entries[i].key, cur->entries[i].key_len,
                        cur->anchor, cur->anchor_len) < 0) {
                return false;
            }
            if (i > 0 && key_cmp(cur->entries[i - 1].key, cur->entries[i - 1].key_len,
                                 cur->entries[i].key, cur->entries[i].key_len) >= 0) {
                return false;
            }
            seen_keys++;
        }
        if (cur->next != nullptr) {
            if (cur->next->prev != cur) return false;
            if (key_cmp(cur->anchor, cur->anchor_len,
                        cur->next->anchor, cur->next->anchor_len) >= 0) {
                return false;
            }
            if (cur->count > 0 && key_cmp(cur->entries[cur->count - 1].key,
                                          cur->entries[cur->count - 1].key_len,
                                          cur->next->anchor, cur->next->anchor_len) >= 0) {
                return false;
            }
        }
        cur = cur->next;
    }
    return (seen_keys == total_keys) && (seen_leaves == leaf_count);
}
