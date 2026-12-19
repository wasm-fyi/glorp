#include "hat_trie.h"
#include "glorp_shim.h"
#include "include/string.h"
#include "xxhash.h"
#include <wasm_simd128.h>

extern int32_t hat_check_burst_exn(uint32_t count, uint32_t threshold);

static inline bool simd_bytes_eq(const uint8_t *a, const uint8_t *b, size_t len) {
    size_t i = 0;
    while (i + 16 <= len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        if (wasm_i8x16_bitmask(wasm_i8x16_eq(va, vb)) != 0xFFFF) {
            return false;
        }
        i += 16;
    }
    while (i < len) {
        if (a[i] != b[i]) return false;
        i++;
    }
    return true;
}

static inline uint32_t simd_relaxed_hash_fold(const uint8_t *key, size_t len) {
    uint32_t h = (uint32_t)XXH64(key, len, 0x9E3779B97F4A7C15ULL);
    if (len >= 16) {
        v128_t v = wasm_v128_load(key);
        v128_t idx = wasm_i8x16_make(3, 2, 1, 0, 7, 6, 5, 4, 11, 10, 9, 8, 15, 14, 13, 12);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, idx);
        v128_t mix = wasm_i32x4_relaxed_laneselect(sw, v, wasm_i32x4_gt(v, wasm_i32x4_splat((int32_t)h)));
        h ^= (uint32_t)wasm_i32x4_extract_lane(mix, 0);
    }
    return h;
}

static ArrayHash *ah_create(uint8_t lo, uint8_t hi, bool is_hybrid) {
    ArrayHash *ah = (ArrayHash *)glorp_calloc(1, sizeof(ArrayHash));
    ah->range_lo = lo;
    ah->range_hi = hi;
    ah->is_hybrid = is_hybrid ? 1 : 0;
    return ah;
}

static HatNode *node_create(void) {
    return (HatNode *)glorp_calloc(1, sizeof(HatNode));
}

/* Packed slot entry format: [u16 key_len][u64 val][key_len bytes] */
static bool ah_find_in_slot(const AHSlot *slot, const uint8_t *key, uint16_t len, uint32_t *out_val_off) {
    uint32_t pos = 0;
    const uint8_t *p = slot->data;
    while (pos < slot->used) {
        uint16_t klen;
        memcpy(&klen, p + pos, 2);
        if (klen == len && simd_bytes_eq(p + pos + 10, key, len)) {
            if (out_val_off) *out_val_off = pos + 2;
            return true;
        }
        pos += 10u + (uint32_t)klen;
    }
    return false;
}

static bool ah_insert(ArrayHash *ah, const uint8_t *key, uint16_t len, uint64_t val) {
    uint32_t sidx = simd_relaxed_hash_fold(key, len) & (AH_SLOTS - 1u);
    AHSlot *slot = &ah->slots[sidx];

    uint32_t val_off = 0;
    if (ah_find_in_slot(slot, key, len, &val_off)) {
        memcpy(slot->data + val_off, &val, 8);
        return false;
    }

    uint32_t rec_bytes = 10u + (uint32_t)len;
    if (slot->used + rec_bytes > slot->cap) {
        uint32_t new_cap = slot->cap ? slot->cap * 2u : 128u;
        while (new_cap < slot->used + rec_bytes) new_cap *= 2u;
        uint8_t *nb = (uint8_t *)glorp_malloc(new_cap);
        if (slot->data && slot->used > 0) {
            memcpy(nb, slot->data, slot->used);
        }
        if (slot->data) glorp_free(slot->data);
        slot->data = nb;
        slot->cap = new_cap;
    }

    memcpy(slot->data + slot->used, &len, 2);
    memcpy(slot->data + slot->used + 2, &val, 8);
    if (len > 0) {
        memcpy(slot->data + slot->used + 10, key, len);
    }
    slot->used += rec_bytes;
    slot->count++;
    ah->num_keys++;
    ah->total_bytes += rec_bytes;
    return true;
}

static bool ah_lookup(const ArrayHash *ah, const uint8_t *key, uint16_t len, uint64_t *out_val) {
    uint32_t sidx = simd_relaxed_hash_fold(key, len) & (AH_SLOTS - 1u);
    const AHSlot *slot = &ah->slots[sidx];
    uint32_t val_off = 0;
    if (ah_find_in_slot(slot, key, len, &val_off)) {
        memcpy(out_val, slot->data + val_off, 8);
        return true;
    }
    return false;
}

static void ah_free(ArrayHash *ah) {
    for (int s = 0; s < AH_SLOTS; s++) {
        if (ah->slots[s].data) glorp_free(ah->slots[s].data);
    }
    glorp_free(ah);
}

static void hat_burst_pure(HatTrie *t, HatNode *parent, uint8_t edge_ch, ArrayHash *ah) {
    t->pure_bursts++;
    HatNode *sub = node_create();
    t->num_nodes++;

    /* Count keys per first remaining byte to group sparse bytes into hybrid containers */
    uint32_t char_counts[256];
    memset(char_counts, 0, sizeof(char_counts));
    for (int s = 0; s < AH_SLOTS; s++) {
        const AHSlot *slot = &ah->slots[s];
        uint32_t pos = 0;
        while (pos < slot->used) {
            uint16_t klen;
            uint64_t val;
            memcpy(&klen, slot->data + pos, 2);
            memcpy(&val, slot->data + pos + 2, 8);
            if (klen == 0) {
                sub->has_terminal = true;
                sub->terminal_val = val;
            } else {
                uint8_t c0 = slot->data[pos + 10];
                char_counts[c0]++;
            }
            pos += 10u + (uint32_t)klen;
        }
    }

    /* Partition 0..255 into contiguous ranges each holding <= HAT_BURST_THRESHOLD/2 keys */
    int c = 0;
    while (c < 256) {
        if (char_counts[c] == 0) {
            c++;
            continue;
        }
        int lo = c;
        uint32_t acc = char_counts[c];
        int hi = c;
        while (hi + 1 < 256 && acc + char_counts[hi + 1] <= (HAT_BURST_THRESHOLD / 2u)) {
            hi++;
            acc += char_counts[hi];
        }
        ArrayHash *child_ah = ah_create((uint8_t)lo, (uint8_t)hi, lo < hi);
        t->num_buckets++;
        for (int k = lo; k <= hi; k++) {
            sub->kind[k] = HAT_PTR_AHT;
            sub->child[k] = child_ah;
        }
        c = hi + 1;
    }

    /* Redistribute keys (stripping 1st byte since it is now encoded in parent edge) */
    for (int s = 0; s < AH_SLOTS; s++) {
        const AHSlot *slot = &ah->slots[s];
        uint32_t pos = 0;
        while (pos < slot->used) {
            uint16_t klen;
            uint64_t val;
            memcpy(&klen, slot->data + pos, 2);
            memcpy(&val, slot->data + pos + 2, 8);
            if (klen > 0) {
                uint8_t c0 = slot->data[pos + 10];
                ArrayHash *dst = (ArrayHash *)sub->child[c0];
                ah_insert(dst, slot->data + pos + 11, (uint16_t)(klen - 1), val);
            }
            pos += 10u + (uint32_t)klen;
        }
    }

    parent->kind[edge_ch] = HAT_PTR_TRIE;
    parent->child[edge_ch] = sub;
    ah_free(ah);
    t->num_buckets--;
}

static void hat_burst_hybrid(HatTrie *t, HatNode *parent, ArrayHash *ah) {
    t->hybrid_bursts++;
    uint8_t lo = ah->range_lo;
    uint8_t hi = ah->range_hi;

    /* Count keys per leading byte inside [lo, hi] (first byte still stored inside hybrid bucket) */
    uint32_t counts[256];
    memset(counts, 0, sizeof(counts));
    for (int s = 0; s < AH_SLOTS; s++) {
        const AHSlot *slot = &ah->slots[s];
        uint32_t pos = 0;
        while (pos < slot->used) {
            uint16_t klen;
            memcpy(&klen, slot->data + pos, 2);
            if (klen > 0) {
                counts[slot->data[pos + 10]]++;
            }
            pos += 10u + (uint32_t)klen;
        }
    }

    /* Choose balanced split point mid in [lo, hi-1] */
    uint32_t half = ah->num_keys / 2u;
    uint32_t run = 0;
    int mid = lo;
    for (int c = lo; c < hi; c++) {
        run += counts[c];
        mid = c;
        if (run >= half) break;
    }

    ArrayHash *left_ah = ah_create(lo, (uint8_t)mid, lo < (uint8_t)mid);
    ArrayHash *right_ah = ah_create((uint8_t)(mid + 1), hi, (uint8_t)(mid + 1) < hi);
    t->num_buckets += 2;

    for (int c = lo; c <= mid; c++) {
        parent->kind[c] = HAT_PTR_AHT;
        parent->child[c] = left_ah;
    }
    for (int c = mid + 1; c <= hi; c++) {
        parent->kind[c] = HAT_PTR_AHT;
        parent->child[c] = right_ah;
    }

    /* Keys moving into a pure single-byte bucket have their leading byte stripped! */
    for (int s = 0; s < AH_SLOTS; s++) {
        const AHSlot *slot = &ah->slots[s];
        uint32_t pos = 0;
        while (pos < slot->used) {
            uint16_t klen;
            uint64_t val;
            memcpy(&klen, slot->data + pos, 2);
            memcpy(&val, slot->data + pos + 2, 8);
            if (klen > 0) {
                uint8_t c0 = slot->data[pos + 10];
                if (c0 <= (uint8_t)mid) {
                    if (left_ah->is_hybrid) {
                        ah_insert(left_ah, slot->data + pos + 10, klen, val);
                    } else {
                        ah_insert(left_ah, slot->data + pos + 11, (uint16_t)(klen - 1), val);
                    }
                } else {
                    if (right_ah->is_hybrid) {
                        ah_insert(right_ah, slot->data + pos + 10, klen, val);
                    } else {
                        ah_insert(right_ah, slot->data + pos + 11, (uint16_t)(klen - 1), val);
                    }
                }
            }
            pos += 10u + (uint32_t)klen;
        }
    }

    ah_free(ah);
    t->num_buckets--;
}

HatTrie *hat_create(void) {
    HatTrie *t = (HatTrie *)glorp_calloc(1, sizeof(HatTrie));
    t->root = node_create();
    t->num_nodes = 1;
    /* Start with a single hybrid ArrayHash spanning [0..255] */
    ArrayHash *ah = ah_create(0, 255, true);
    t->num_buckets = 1;
    for (int c = 0; c < 256; c++) {
        t->root->kind[c] = HAT_PTR_AHT;
        t->root->child[c] = ah;
    }
    return t;
}

bool hat_insert(HatTrie *t, const uint8_t *key, size_t len, uint64_t val) {
    HatNode *cur = t->root;
    size_t depth = 0;

    while (true) {
        if (depth == len) {
            bool added = !cur->has_terminal;
            cur->has_terminal = true;
            cur->terminal_val = val;
            if (added) t->size++;
            return added;
        }
        uint8_t ch = key[depth];
        HatPtrKind k = (HatPtrKind)cur->kind[ch];
        if (k == HAT_PTR_TRIE) {
            cur = (HatNode *)cur->child[ch];
            depth++;
        } else if (k == HAT_PTR_EMPTY) {
            ArrayHash *ah = ah_create(ch, ch, false);
            t->num_buckets++;
            cur->kind[ch] = HAT_PTR_AHT;
            cur->child[ch] = ah;
            ah_insert(ah, key + depth + 1, (uint16_t)(len - depth - 1), val);
            t->size++;
            return true;
        } else {
            ArrayHash *ah = (ArrayHash *)cur->child[ch];
            const uint8_t *rem = ah->is_hybrid ? (key + depth) : (key + depth + 1);
            uint16_t rem_len = (uint16_t)(ah->is_hybrid ? (len - depth) : (len - depth - 1));
            bool added = ah_insert(ah, rem, rem_len, val);
            if (added) t->size++;

            if (hat_check_burst_exn(ah->num_keys, HAT_BURST_THRESHOLD)) {
                if (ah->is_hybrid) {
                    hat_burst_hybrid(t, cur, ah);
                } else {
                    hat_burst_pure(t, cur, ch, ah);
                }
            }
            return added;
        }
    }
}

bool hat_lookup(const HatTrie *t, const uint8_t *key, size_t len, uint64_t *out_val) {
    const HatNode *cur = t->root;
    size_t depth = 0;

    while (true) {
        if (depth == len) {
            if (cur->has_terminal) {
                *out_val = cur->terminal_val;
                return true;
            }
            return false;
        }
        uint8_t ch = key[depth];
        HatPtrKind k = (HatPtrKind)cur->kind[ch];
        if (k == HAT_PTR_EMPTY) {
            return false;
        } else if (k == HAT_PTR_TRIE) {
            cur = (const HatNode *)cur->child[ch];
            depth++;
        } else {
            const ArrayHash *ah = (const ArrayHash *)cur->child[ch];
            const uint8_t *rem = ah->is_hybrid ? (key + depth) : (key + depth + 1);
            uint16_t rem_len = (uint16_t)(ah->is_hybrid ? (len - depth) : (len - depth - 1));
            return ah_lookup(ah, rem, rem_len, out_val);
        }
    }
}

typedef struct {
    const uint8_t *kptr;
    uint16_t klen;
    uint64_t val;
    bool prepend_ch;
    uint8_t lead_ch;
} SortEntry;

static int cmp_sort_entry(const SortEntry *a, const SortEntry *b) {
    size_t minl = a->klen < b->klen ? a->klen : b->klen;
    for (size_t i = 0; i < minl; i++) {
        if (a->kptr[i] < b->kptr[i]) return -1;
        if (a->kptr[i] > b->kptr[i]) return 1;
    }
    if (a->klen < b->klen) return -1;
    if (a->klen > b->klen) return 1;
    return 0;
}

static void dfs_digest(const HatNode *node, uint8_t *prefix, size_t depth, uint64_t *digest, size_t *count) {
    if (node->has_terminal) {
        *digest = glorp_fnv1a64_bytes(*digest, prefix, depth);
        *digest = glorp_fnv1a64_u64(*digest, node->terminal_val);
        (*count)++;
    }

    const ArrayHash *last_ah = NULL;
    for (int c = 0; c < 256; c++) {
        HatPtrKind k = (HatPtrKind)node->kind[c];
        if (k == HAT_PTR_EMPTY) continue;
        if (k == HAT_PTR_TRIE) {
            prefix[depth] = (uint8_t)c;
            dfs_digest((const HatNode *)node->child[c], prefix, depth + 1, digest, count);
        } else {
            const ArrayHash *ah = (const ArrayHash *)node->child[c];
            if (ah == last_ah) continue;
            last_ah = ah;
            if (ah->num_keys == 0) continue;

            SortEntry *arr = (SortEntry *)glorp_malloc(ah->num_keys * sizeof(SortEntry));
            uint32_t idx = 0;
            for (int s = 0; s < AH_SLOTS; s++) {
                const AHSlot *slot = &ah->slots[s];
                uint32_t pos = 0;
                while (pos < slot->used) {
                    uint16_t klen;
                    uint64_t val;
                    memcpy(&klen, slot->data + pos, 2);
                    memcpy(&val, slot->data + pos + 2, 8);
                    arr[idx].kptr = slot->data + pos + 10;
                    arr[idx].klen = klen;
                    arr[idx].val = val;
                    arr[idx].prepend_ch = !ah->is_hybrid;
                    arr[idx].lead_ch = (uint8_t)c;
                    idx++;
                    pos += 10u + (uint32_t)klen;
                }
            }
            /* Insertion sort on small cache-conscious bucket (<= HAT_BURST_THRESHOLD entries) */
            for (uint32_t i = 1; i < idx; i++) {
                SortEntry key = arr[i];
                int32_t j = (int32_t)i - 1;
                while (j >= 0 && cmp_sort_entry(&arr[j], &key) > 0) {
                    arr[j + 1] = arr[j];
                    j--;
                }
                arr[j + 1] = key;
            }
            for (uint32_t i = 0; i < idx; i++) {
                *digest = glorp_fnv1a64_bytes(*digest, prefix, depth);
                if (arr[i].prepend_ch) {
                    *digest = glorp_fnv1a64_bytes(*digest, &arr[i].lead_ch, 1);
                }
                *digest = glorp_fnv1a64_bytes(*digest, arr[i].kptr, arr[i].klen);
                *digest = glorp_fnv1a64_u64(*digest, arr[i].val);
                (*count)++;
            }
            glorp_free(arr);
        }
    }
}

uint64_t hat_sorted_digest(const HatTrie *t, size_t *out_count) {
    uint8_t prefix[256];
    uint64_t digest = glorp_fnv1a64_init();
    size_t count = 0;
    dfs_digest(t->root, prefix, 0, &digest, &count);
    *out_count = count;
    return digest;
}
