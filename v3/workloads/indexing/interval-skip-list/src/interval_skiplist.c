#include "interval_skiplist.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void idvec_push(IslIdVec *v, int32_t id) {
    if (v->count == v->cap) {
        uint32_t ncap = v->cap == 0 ? 4u : v->cap * 2u;
        v->items = (int32_t *)glorp_realloc(v->items, (size_t)ncap * sizeof(int32_t));
        v->cap = ncap;
    }
    v->items[v->count++] = id;
}

static int idvec_contains(const IslIdVec *v, int32_t id) {
    for (uint32_t i = 0; i < v->count; i++) {
        if (v->items[i] == id) return 1;
    }
    return 0;
}

static int idvec_remove(IslIdVec *v, int32_t id) {
    for (uint32_t i = 0; i < v->count; i++) {
        if (v->items[i] == id) {
            v->items[i] = v->items[v->count - 1];
            v->count--;
            return 1;
        }
    }
    return 0;
}

static void idvec_copy_append(IslIdVec *dst, const IslIdVec *src) {
    for (uint32_t i = 0; i < src->count; i++) {
        if (!idvec_contains(dst, src->items[i])) {
            idvec_push(dst, src->items[i]);
        }
    }
}

static uint8_t deterministic_level(int32_t key) {
    uint64_t h = XXH64(&key, sizeof(key), 0x49534C5F4C564C01ULL);
    uint8_t lvl = 1;
    while (lvl < ISL_MAX_LEVEL && (h & 1ULL) == 0ULL) {
        lvl++;
        h >>= 1;
    }
    return lvl;
}

static IslNode *alloc_node(int32_t key, uint8_t level, uint8_t is_head) {
    IslNode *n = (IslNode *)glorp_calloc(1, sizeof(IslNode));
    n->key = key;
    n->level = level;
    n->is_head = is_head;
    return n;
}

IntervalSkipList *isl_create(void) {
    IntervalSkipList *isl = (IntervalSkipList *)glorp_calloc(1, sizeof(IntervalSkipList));
    isl->head = alloc_node(INT32_MIN, ISL_MAX_LEVEL, 1);
    isl->max_level = 1;
    return isl;
}

static IslNode *find_node(const IntervalSkipList *isl, int32_t key) {
    IslNode *curr = isl->head;
    for (int lvl = (int)isl->max_level - 1; lvl >= 0; lvl--) {
        while (curr->forward[lvl] != NULL && curr->forward[lvl]->key <= key) {
            curr = curr->forward[lvl];
        }
        if (!curr->is_head && curr->key == key) {
            return curr;
        }
    }
    return NULL;
}

/*
 * Insert endpoint node if absent, splitting spanned forward edges at levels
 * [0 .. new_lvl-1] so Hanson's marker partition invariant remains exact.
 */
static IslNode *ensure_endpoint_node(IntervalSkipList *isl, int32_t key) {
    IslNode *update[ISL_MAX_LEVEL];
    IslNode *curr = isl->head;
    for (int lvl = (int)isl->max_level - 1; lvl >= 0; lvl--) {
        while (curr->forward[lvl] != NULL && curr->forward[lvl]->key < key) {
            curr = curr->forward[lvl];
        }
        update[lvl] = curr;
    }
    IslNode *cand = curr->forward[0];
    if (cand != NULL && cand->key == key) {
        return cand;
    }

    uint8_t lvl = deterministic_level(key);
    if (lvl > isl->max_level) {
        for (int i = (int)isl->max_level; i < (int)lvl; i++) {
            update[i] = isl->head;
        }
        isl->max_level = lvl;
    }

    IslNode *node = alloc_node(key, lvl, 0);
    for (int i = 0; i < (int)lvl; i++) {
        IslNode *prev = update[i];
        IslNode *old_next = prev->forward[i];
        node->forward[i] = old_next;
        prev->forward[i] = node;

        /* Edge (prev, old_next) at level i is split into (prev, node) and (node, old_next).
         * Intervals on prev->markers[i] span strictly across `key`. */
        if (prev->markers[i].count > 0) {
            idvec_copy_append(&node->markers[i], &prev->markers[i]);
            idvec_copy_append(&node->eq_markers, &prev->markers[i]);
        }
    }

    isl->node_count++;
    return node;
}

static void maybe_delete_orphan_node(IntervalSkipList *isl, int32_t key) {
    IslNode *update[ISL_MAX_LEVEL];
    IslNode *curr = isl->head;
    for (int lvl = (int)isl->max_level - 1; lvl >= 0; lvl--) {
        while (curr->forward[lvl] != NULL && curr->forward[lvl]->key < key) {
            curr = curr->forward[lvl];
        }
        update[lvl] = curr;
    }
    IslNode *target = curr->forward[0];
    if (target == NULL || target->key != key || target->eq_markers.count != 0) {
        return;
    }
    for (int i = 0; i < (int)target->level; i++) {
        if (target->markers[i].count != 0) return;
        if (update[i]->markers[i].count != 0) return;
    }

    for (int i = 0; i < (int)target->level; i++) {
        if (update[i]->forward[i] == target) {
            update[i]->forward[i] = target->forward[i];
        }
        if (target->markers[i].items) glorp_free(target->markers[i].items);
    }
    if (target->eq_markers.items) glorp_free(target->eq_markers.items);
    glorp_free(target);
    isl->node_count--;

    while (isl->max_level > 1 && isl->head->forward[isl->max_level - 1] == NULL) {
        isl->max_level--;
    }
}

int isl_insert_interval(IntervalSkipList *isl, int32_t id, int32_t lo, int32_t hi, int32_t weight, const uint8_t tag16[16]) {
    if (isl_validate_interval_exn(id, lo, hi, ISL_MAX_INTERVALS) < 0) {
        return -1;
    }
    if (isl->intervals[id].active) {
        return -2;
    }

    IslIntervalMeta *meta = &isl->intervals[id];
    meta->lo = lo;
    meta->hi = hi;
    meta->weight = weight;
    meta->active = 1;
    memcpy(meta->tag, tag16, 16);
    isl->active_intervals++;

    IslNode *node_lo = ensure_endpoint_node(isl, lo);
    IslNode *node_hi = (hi == lo) ? node_lo : ensure_endpoint_node(isl, hi);

    idvec_push(&node_lo->eq_markers, id);
    if (lo == hi) {
        isl->total_marker_placements++;
        return 0;
    }

    /* Hanson's maximally-spanning marker placement along [lo, hi] */
    IslNode *x = node_lo;
    int lvl = 0;
    while (x != node_hi) {
        while (lvl + 1 < (int)x->level &&
               x->forward[lvl + 1] != NULL &&
               x->forward[lvl + 1]->key <= hi) {
            lvl++;
        }
        while (lvl > 0 &&
               (x->forward[lvl] == NULL || x->forward[lvl]->key > hi)) {
            lvl--;
        }
        idvec_push(&x->markers[lvl], id);
        isl->total_marker_placements++;
        x = x->forward[lvl];
        idvec_push(&x->eq_markers, id);
    }
    return 0;
}

int isl_remove_interval(IntervalSkipList *isl, int32_t id) {
    if (id < 0 || id >= ISL_MAX_INTERVALS || !isl->intervals[id].active) {
        return -1;
    }
    int32_t lo = isl->intervals[id].lo;
    int32_t hi = isl->intervals[id].hi;
    isl->intervals[id].active = 0;
    isl->active_intervals--;

    IslNode *node_lo = find_node(isl, lo);
    IslNode *node_hi = (hi == lo) ? node_lo : find_node(isl, hi);
    if (!node_lo || !node_hi) return -2;

    idvec_remove(&node_lo->eq_markers, id);
    if (lo != hi) {
        IslNode *x = node_lo;
        while (x != node_hi) {
            int found_lvl = -1;
            for (int lvl = (int)x->level - 1; lvl >= 0; lvl--) {
                if (idvec_remove(&x->markers[lvl], id)) {
                    found_lvl = lvl;
                    break;
                }
            }
            if (found_lvl < 0) break;
            isl->total_marker_removals++;
            x = x->forward[found_lvl];
            idvec_remove(&x->eq_markers, id);
        }
    } else {
        isl->total_marker_removals++;
    }

    maybe_delete_orphan_node(isl, lo);
    if (hi != lo) {
        maybe_delete_orphan_node(isl, hi);
    }
    return 0;
}

uint32_t isl_stab(const IntervalSkipList *isl, int32_t q, int32_t *out_ids, uint32_t cap) {
    uint32_t count = 0;
    const IslNode *curr = isl->head;

    for (int lvl = (int)isl->max_level - 1; lvl >= 0; lvl--) {
        while (curr->forward[lvl] != NULL && curr->forward[lvl]->key <= q) {
            curr = curr->forward[lvl];
        }
        if (!curr->is_head && curr->key == q) {
            break;
        }
        const IslIdVec *mv = &curr->markers[lvl];
        for (uint32_t i = 0; i < mv->count; i++) {
            if (count < cap) {
                out_ids[count] = mv->items[i];
            }
            count++;
        }
    }

    if (!curr->is_head && curr->key == q) {
        const IslIdVec *ev = &curr->eq_markers;
        for (uint32_t i = 0; i < ev->count; i++) {
            if (count < cap) {
                out_ids[count] = ev->items[i];
            }
            count++;
        }
    }

    return count;
}

uint64_t isl_structure_digest(const IntervalSkipList *isl) {
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, isl->node_count);
    h = glorp_fnv1a64_u64(h, isl->active_intervals);
    h = glorp_fnv1a64_u64(h, isl->max_level);
    h = glorp_fnv1a64_u64(h, isl->total_marker_placements);
    h = glorp_fnv1a64_u64(h, isl->total_marker_removals);

    const IslNode *curr = isl->head->forward[0];
    while (curr != NULL) {
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)curr->key);
        h = glorp_fnv1a64_u64(h, curr->level);
        h = glorp_fnv1a64_u64(h, curr->eq_markers.count);
        for (int i = 0; i < (int)curr->level; i++) {
            h = glorp_fnv1a64_u64(h, curr->markers[i].count);
        }
        curr = curr->forward[0];
    }
    return h;
}
