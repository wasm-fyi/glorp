#include "ctc.h"
#include "xxhash.h"
#include <string.h>

static uint64_t hash_pair(int32_t parent, uint8_t ch) {
    uint64_t key = ((uint64_t)(uint32_t)parent << 8) | (uint64_t)ch;
    return XXH64(&key, sizeof(key), 0x721E0001ULL);
}

PrefixTrie *trie_create(int32_t cap) {
    PrefixTrie *t = (PrefixTrie *)glorp_malloc(sizeof(PrefixTrie));
    t->nodes = (TrieNode *)glorp_malloc((size_t)cap * sizeof(TrieNode));
    t->cap = cap;
    t->count = 1;
    // Root node 0: empty prefix
    t->nodes[0] = (TrieNode){-1, 0, 0, 0x9E3779B97F4A7C15ULL};

    int32_t ht_sz = 1;
    while (ht_sz < cap * 2) ht_sz <<= 1;
    t->ht_slots = (int32_t *)glorp_malloc((size_t)ht_sz * sizeof(int32_t));
    for (int32_t i = 0; i < ht_sz; i++) t->ht_slots[i] = -1;
    t->ht_mask = ht_sz - 1;
    return t;
}

int32_t trie_get_or_insert(PrefixTrie *t, int32_t parent, uint8_t ch) {
    uint64_t h = hash_pair(parent, ch);
    int32_t idx = (int32_t)(h & (uint64_t)t->ht_mask);
    while (t->ht_slots[idx] != -1) {
        int32_t nid = t->ht_slots[idx];
        if (t->nodes[nid].parent == parent && t->nodes[nid].ch == ch) {
            return nid;
        }
        idx = (idx + 1) & t->ht_mask;
    }
    if (t->count >= t->cap) {
        __builtin_trap();
    }
    int32_t nid = t->count++;
    uint64_t ph = t->nodes[parent].hash;
    uint64_t new_hash = XXH64(&ch, 1, ph);
    t->nodes[nid] = (TrieNode){parent, ch, t->nodes[parent].len + 1, new_hash};
    t->ht_slots[idx] = nid;
    return nid;
}

static void extract_tail(const PrefixTrie *t, int32_t node_idx, char *out, int32_t pos) {
    if (node_idx <= 0 || pos < 0) {
        return;
    }
    out[pos] = ctc_id_to_char(t->nodes[node_idx].ch);
    __attribute__((musttail))
    return extract_tail(t, t->nodes[node_idx].parent, out, pos - 1);
}

void trie_extract_text(const PrefixTrie *t, int32_t node_idx, char *out, int32_t *out_len) {
    int32_t len = t->nodes[node_idx].len;
    if (len > 255) len = 255;
    *out_len = len;
    out[len] = '\0';
    if (len > 0) {
        extract_tail(t, node_idx, out, len - 1);
    }
}

HypArena *hyp_arena_create(int32_t cap) {
    HypArena *a = (HypArena *)glorp_malloc(sizeof(HypArena));
    a->cap = cap;
    a->hyps = (BeamHyp *)glorp_malloc((size_t)cap * sizeof(BeamHyp));
    int32_t ht_sz = 1;
    while (ht_sz < cap * 2) ht_sz <<= 1;
    a->mask = ht_sz - 1;
    a->keys = (int32_t *)glorp_malloc((size_t)ht_sz * sizeof(int32_t));
    a->vals = (int32_t *)glorp_malloc((size_t)ht_sz * sizeof(int32_t));
    hyp_arena_reset(a);
    return a;
}

void hyp_arena_reset(HypArena *a) {
    a->count = 0;
    a->merges = 0;
    for (int32_t i = 0; i <= a->mask; i++) {
        a->keys[i] = -1;
    }
}

void hyp_arena_add(HypArena *a, int32_t node_idx, float add_pb, float add_pnb, float lm_score, float lm_weight) {
    uint32_t h = (uint32_t)node_idx * 2654435761u;
    int32_t slot = (int32_t)(h & (uint32_t)a->mask);
    while (a->keys[slot] != -1) {
        if (a->keys[slot] == node_idx) {
            int32_t hi = a->vals[slot];
            if (add_pb > CTC_NEG_INF * 0.5f) {
                a->hyps[hi].p_blank = log_sum_exp(a->hyps[hi].p_blank, add_pb);
            }
            if (add_pnb > CTC_NEG_INF * 0.5f) {
                a->hyps[hi].p_non_blank = log_sum_exp(a->hyps[hi].p_non_blank, add_pnb);
            }
            a->hyps[hi].p_total = log_sum_exp(a->hyps[hi].p_blank, a->hyps[hi].p_non_blank);
            a->hyps[hi].combined = a->hyps[hi].p_total + lm_weight * a->hyps[hi].lm_score;
            a->merges++;
            return;
        }
        slot = (slot + 1) & a->mask;
    }
    if (a->count >= a->cap) {
        __builtin_trap();
    }
    int32_t hi = a->count++;
    a->keys[slot] = node_idx;
    a->vals[slot] = hi;
    float pt = log_sum_exp(add_pb, add_pnb);
    a->hyps[hi] = (BeamHyp){
        node_idx,
        add_pb,
        add_pnb,
        pt,
        lm_score,
        pt + lm_weight * lm_score
    };
}
