#include "btree.h"
#include "glorp_shim.h"

static uint32_t alloc_node(BTree *t, uint32_t is_leaf) {
    uint32_t id;
    if (t->free_top > 0u) {
        id = t->free_stack[--t->free_top];
    } else {
        if (t->allocated >= t->capacity) return BTREE_NULL;
        id = t->allocated++;
    }
    BTreeNode *n = &t->nodes[id];
    n->is_leaf = is_leaf;
    n->count = 0u;
    n->prev = BTREE_NULL;
    n->next = BTREE_NULL;
    return id;
}

static void free_node(BTree *t, uint32_t id) {
    if (id != BTREE_NULL && t->free_top < t->capacity) {
        t->free_stack[t->free_top++] = id;
    }
}

/* Binary search: returns smallest i in [0, count] with keys[i] >= key. */
static uint32_t lower_bound(const uint64_t *keys, uint32_t count, uint64_t key) {
    uint32_t lo = 0u;
    uint32_t hi = count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        if (keys[mid] < key) {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
    return lo;
}

/* Binary search for internal routing: returns child index for key.
 * Child i covers keys in [keys[i-1], keys[i]), so we want first i with keys[i] > key. */
static uint32_t upper_bound(const uint64_t *keys, uint32_t count, uint64_t key) {
    uint32_t lo = 0u;
    uint32_t hi = count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        if (keys[mid] <= key) {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
    return lo;
}

bool btree_init(BTree *t, uint32_t max_nodes) {
    uintptr_t raw = (uintptr_t)glorp_malloc((size_t)(max_nodes + 1u) * BTREE_NODE_BYTES);
    if (!raw) return false;
    uintptr_t aligned = (raw + (BTREE_NODE_BYTES - 1u)) & ~(uintptr_t)(BTREE_NODE_BYTES - 1u);
    t->nodes = (BTreeNode *)aligned;
    t->free_stack = (uint32_t *)glorp_malloc((size_t)max_nodes * sizeof(uint32_t));
    if (!t->free_stack) return false;
    t->capacity = max_nodes;
    t->allocated = 0u;
    t->free_top = 0u;
    t->root = BTREE_NULL;
    t->head_leaf = BTREE_NULL;
    t->tail_leaf = BTREE_NULL;
    t->height = 0u;
    t->size = 0u;
    t->split_count = 0u;
    t->borrow_count = 0u;
    t->merge_count = 0u;
    return true;
}

bool btree_bulk_load(BTree *t, const uint64_t *keys, const uint64_t *vals, uint32_t n, uint32_t leaf_fill) {
    t->allocated = 0u;
    t->free_top = 0u;
    t->root = BTREE_NULL;
    t->head_leaf = BTREE_NULL;
    t->tail_leaf = BTREE_NULL;
    t->height = 0u;
    t->size = n;

    if (n == 0u) return true;
    if (leaf_fill < BTREE_MIN_KEYS) leaf_fill = BTREE_MIN_KEYS;
    if (leaf_fill > BTREE_MAX_KEYS) leaf_fill = BTREE_MAX_KEYS;

    uint32_t max_leaves = (n + leaf_fill - 1u) / leaf_fill;
    uint32_t *cur_ids = (uint32_t *)glorp_malloc((size_t)(max_leaves + 2u) * sizeof(uint32_t));
    uint64_t *cur_mins = (uint64_t *)glorp_malloc((size_t)(max_leaves + 2u) * sizeof(uint64_t));
    if (!cur_ids || !cur_mins) return false;

    uint32_t num_cur = 0u;
    uint32_t pos = 0u;
    uint32_t prev_leaf = BTREE_NULL;

    while (pos < n) {
        uint32_t take = n - pos;
        if (take > leaf_fill) take = leaf_fill;
        uint32_t lid = alloc_node(t, 1u);
        if (lid == BTREE_NULL) return false;
        BTreeNode *leaf = &t->nodes[lid];
        leaf->count = take;
        for (uint32_t i = 0u; i < take; i++) {
            leaf->keys[i] = keys[pos + i];
            leaf->u.vals[i] = vals[pos + i];
        }
        leaf->prev = prev_leaf;
        leaf->next = BTREE_NULL;
        if (prev_leaf != BTREE_NULL) {
            t->nodes[prev_leaf].next = lid;
        } else {
            t->head_leaf = lid;
        }
        prev_leaf = lid;
        cur_ids[num_cur] = lid;
        cur_mins[num_cur] = leaf->keys[0];
        num_cur++;
        pos += take;
    }
    t->tail_leaf = prev_leaf;

    /* If final leaf is underfull and has a left sibling, borrow keys from left sibling */
    if (num_cur > 1u) {
        BTreeNode *last = &t->nodes[cur_ids[num_cur - 1u]];
        BTreeNode *left = &t->nodes[cur_ids[num_cur - 2u]];
        if (last->count < BTREE_MIN_KEYS) {
            uint32_t total = left->count + last->count;
            uint32_t new_left = total / 2u;
            uint32_t shift = left->count - new_left;
            for (uint32_t i = last->count; i > 0u; i--) {
                last->keys[i + shift - 1u] = last->keys[i - 1u];
                last->u.vals[i + shift - 1u] = last->u.vals[i - 1u];
            }
            for (uint32_t i = 0u; i < shift; i++) {
                last->keys[i] = left->keys[new_left + i];
                last->u.vals[i] = left->u.vals[new_left + i];
            }
            left->count = new_left;
            last->count += shift;
            cur_mins[num_cur - 1u] = last->keys[0];
            t->borrow_count++;
        }
    }

    t->height = 1u;
    uint32_t fanout = leaf_fill + 1u;
    if (fanout > BTREE_ORDER) fanout = BTREE_ORDER;

    while (num_cur > 1u) {
        uint32_t next_cap = (num_cur + fanout - 1u) / fanout;
        uint32_t *next_ids = (uint32_t *)glorp_malloc((size_t)(next_cap + 2u) * sizeof(uint32_t));
        uint64_t *next_mins = (uint64_t *)glorp_malloc((size_t)(next_cap + 2u) * sizeof(uint64_t));
        if (!next_ids || !next_mins) return false;

        uint32_t num_next = 0u;
        uint32_t cpos = 0u;
        while (cpos < num_cur) {
            uint32_t take = num_cur - cpos;
            if (take > fanout) take = fanout;
            uint32_t pid = alloc_node(t, 0u);
            if (pid == BTREE_NULL) return false;
            BTreeNode *p = &t->nodes[pid];
            p->count = take - 1u;
            for (uint32_t i = 0u; i < take; i++) {
                p->u.internal.children[i] = cur_ids[cpos + i];
                if (i > 0u) {
                    p->keys[i - 1u] = cur_mins[cpos + i];
                }
            }
            next_ids[num_next] = pid;
            next_mins[num_next] = cur_mins[cpos];
            num_next++;
            cpos += take;
        }

        /* Rebalance rightmost internal node if underfull (< BTREE_MIN_KEYS keys) */
        if (num_next > 1u) {
            BTreeNode *last = &t->nodes[next_ids[num_next - 1u]];
            BTreeNode *left = &t->nodes[next_ids[num_next - 2u]];
            if (last->count < BTREE_MIN_KEYS) {
                uint32_t left_children = left->count + 1u;
                uint32_t last_children = last->count + 1u;
                uint32_t total = left_children + last_children;
                uint32_t new_left_children = total / 2u;
                uint32_t shift = left_children - new_left_children;

                /* Shift last's children and keys right by shift */
                for (uint32_t i = last_children; i > 0u; i--) {
                    last->u.internal.children[i + shift - 1u] = last->u.internal.children[i - 1u];
                }
                for (uint32_t i = last->count; i > 0u; i--) {
                    last->keys[i + shift - 1u] = last->keys[i - 1u];
                }
                /* The old min key of last becomes keys[shift - 1] */
                last->keys[shift - 1u] = next_mins[num_next - 1u];
                for (uint32_t i = 0u; i < shift; i++) {
                    last->u.internal.children[i] = left->u.internal.children[new_left_children + i];
                }
                for (uint32_t i = 0u; i + 1u < shift; i++) {
                    last->keys[i] = left->keys[new_left_children + i];
                }
                next_mins[num_next - 1u] = left->keys[new_left_children - 1u];
                left->count = new_left_children - 1u;
                last->count = last_children + shift - 1u;
                t->borrow_count++;
            }
        }

        cur_ids = next_ids;
        cur_mins = next_mins;
        num_cur = num_next;
        t->height++;
    }

    t->root = cur_ids[0];
    return true;
}

static uint32_t descend_to_leaf(const BTree *t, uint64_t key, uint32_t *path_nodes, uint32_t *path_idx, uint32_t *depth_out) {
    uint32_t cur = t->root;
    uint32_t d = 0u;
    while (cur != BTREE_NULL && !t->nodes[cur].is_leaf) {
        const BTreeNode *n = &t->nodes[cur];
        uint32_t ci = upper_bound(n->keys, n->count, key);
        if (path_nodes) {
            path_nodes[d] = cur;
            path_idx[d] = ci;
        }
        d++;
        cur = n->u.internal.children[ci];
    }
    if (depth_out) *depth_out = d;
    return cur;
}

bool btree_get(const BTree *t, uint64_t key, uint64_t *out_val) {
    if (t->root == BTREE_NULL) return false;
    uint32_t lid = descend_to_leaf(t, key, NULL, NULL, NULL);
    const BTreeNode *leaf = &t->nodes[lid];
    uint32_t idx = lower_bound(leaf->keys, leaf->count, key);
    if (idx < leaf->count && leaf->keys[idx] == key) {
        if (out_val) *out_val = leaf->u.vals[idx];
        return true;
    }
    return false;
}

bool btree_insert(BTree *t, uint64_t key, uint64_t val) {
    if (t->root == BTREE_NULL) {
        uint32_t lid = alloc_node(t, 1u);
        if (lid == BTREE_NULL) return false;
        BTreeNode *leaf = &t->nodes[lid];
        leaf->count = 1u;
        leaf->keys[0] = key;
        leaf->u.vals[0] = val;
        t->root = lid;
        t->head_leaf = lid;
        t->tail_leaf = lid;
        t->height = 1u;
        t->size = 1u;
        return true;
    }

    uint32_t path_nodes[16];
    uint32_t path_idx[16];
    uint32_t depth = 0u;
    uint32_t lid = descend_to_leaf(t, key, path_nodes, path_idx, &depth);
    BTreeNode *leaf = &t->nodes[lid];
    uint32_t pos = lower_bound(leaf->keys, leaf->count, key);

    if (pos < leaf->count && leaf->keys[pos] == key) {
        leaf->u.vals[pos] = val;
        return true;
    }

    if (leaf->count < BTREE_MAX_KEYS) {
        for (uint32_t i = leaf->count; i > pos; i--) {
            leaf->keys[i] = leaf->keys[i - 1u];
            leaf->u.vals[i] = leaf->u.vals[i - 1u];
        }
        leaf->keys[pos] = key;
        leaf->u.vals[pos] = val;
        leaf->count++;
        t->size++;
        return true;
    }

    /* Leaf split: temporary 64-entry buffer */
    uint64_t tmp_k[BTREE_ORDER];
    uint64_t tmp_v[BTREE_ORDER];
    for (uint32_t i = 0u; i < pos; i++) {
        tmp_k[i] = leaf->keys[i];
        tmp_v[i] = leaf->u.vals[i];
    }
    tmp_k[pos] = key;
    tmp_v[pos] = val;
    for (uint32_t i = pos; i < leaf->count; i++) {
        tmp_k[i + 1u] = leaf->keys[i];
        tmp_v[i + 1u] = leaf->u.vals[i];
    }

    uint32_t right_id = alloc_node(t, 1u);
    if (right_id == BTREE_NULL) return false;
    leaf = &t->nodes[lid];
    BTreeNode *right = &t->nodes[right_id];

    uint32_t left_cnt = BTREE_ORDER / 2u; /* 32 */
    uint32_t right_cnt = BTREE_ORDER - left_cnt; /* 32 */
    leaf->count = left_cnt;
    for (uint32_t i = 0u; i < left_cnt; i++) {
        leaf->keys[i] = tmp_k[i];
        leaf->u.vals[i] = tmp_v[i];
    }
    right->count = right_cnt;
    for (uint32_t i = 0u; i < right_cnt; i++) {
        right->keys[i] = tmp_k[left_cnt + i];
        right->u.vals[i] = tmp_v[left_cnt + i];
    }

    right->prev = lid;
    right->next = leaf->next;
    if (leaf->next != BTREE_NULL) {
        t->nodes[leaf->next].prev = right_id;
    } else {
        t->tail_leaf = right_id;
    }
    leaf->next = right_id;

    t->size++;
    t->split_count++;

    uint64_t sep = right->keys[0];
    uint32_t child_id = right_id;

    /* Propagate separator up internal path */
    while (depth > 0u) {
        depth--;
        uint32_t pid = path_nodes[depth];
        uint32_t cidx = path_idx[depth];
        BTreeNode *p = &t->nodes[pid];

        if (p->count < BTREE_MAX_KEYS) {
            for (uint32_t i = p->count; i > cidx; i--) {
                p->keys[i] = p->keys[i - 1u];
                p->u.internal.children[i + 1u] = p->u.internal.children[i];
            }
            p->keys[cidx] = sep;
            p->u.internal.children[cidx + 1u] = child_id;
            p->count++;
            return true;
        }

        /* Internal split: 64 keys, 65 children */
        uint64_t ik[BTREE_ORDER];
        uint32_t ic[BTREE_ORDER + 1u];
        for (uint32_t i = 0u; i < cidx; i++) {
            ik[i] = p->keys[i];
        }
        ik[cidx] = sep;
        for (uint32_t i = cidx; i < p->count; i++) {
            ik[i + 1u] = p->keys[i];
        }
        for (uint32_t i = 0u; i <= cidx; i++) {
            ic[i] = p->u.internal.children[i];
        }
        ic[cidx + 1u] = child_id;
        for (uint32_t i = cidx + 1u; i <= p->count; i++) {
            ic[i + 1u] = p->u.internal.children[i];
        }

        uint32_t rpid = alloc_node(t, 0u);
        if (rpid == BTREE_NULL) return false;
        p = &t->nodes[pid];
        BTreeNode *rp = &t->nodes[rpid];

        uint32_t mid = BTREE_ORDER / 2u; /* 32: left gets 32 keys, promoted key is ik[32], right gets 31 keys */
        p->count = mid;
        for (uint32_t i = 0u; i < mid; i++) {
            p->keys[i] = ik[i];
            p->u.internal.children[i] = ic[i];
        }
        p->u.internal.children[mid] = ic[mid];

        uint32_t r_keys = BTREE_ORDER - mid - 1u; /* 31 */
        rp->count = r_keys;
        for (uint32_t i = 0u; i < r_keys; i++) {
            rp->keys[i] = ik[mid + 1u + i];
            rp->u.internal.children[i] = ic[mid + 1u + i];
        }
        rp->u.internal.children[r_keys] = ic[BTREE_ORDER];

        sep = ik[mid];
        child_id = rpid;
        t->split_count++;
    }

    /* New root */
    uint32_t new_root = alloc_node(t, 0u);
    if (new_root == BTREE_NULL) return false;
    BTreeNode *nr = &t->nodes[new_root];
    nr->count = 1u;
    nr->keys[0] = sep;
    nr->u.internal.children[0] = t->root;
    nr->u.internal.children[1] = child_id;
    t->root = new_root;
    t->height++;
    return true;
}

static void leaf_borrow_from_left(BTreeNode *parent, uint32_t cidx, BTreeNode *left, BTreeNode *node) {
    for (uint32_t i = node->count; i > 0u; i--) {
        node->keys[i] = node->keys[i - 1u];
        node->u.vals[i] = node->u.vals[i - 1u];
    }
    node->keys[0] = left->keys[left->count - 1u];
    node->u.vals[0] = left->u.vals[left->count - 1u];
    left->count--;
    node->count++;
    parent->keys[cidx - 1u] = node->keys[0];
}

static void leaf_borrow_from_right(BTreeNode *parent, uint32_t cidx, BTreeNode *node, BTreeNode *right) {
    node->keys[node->count] = right->keys[0];
    node->u.vals[node->count] = right->u.vals[0];
    node->count++;
    for (uint32_t i = 0u; i + 1u < right->count; i++) {
        right->keys[i] = right->keys[i + 1u];
        right->u.vals[i] = right->u.vals[i + 1u];
    }
    right->count--;
    parent->keys[cidx] = right->keys[0];
}

static void leaf_merge(BTree *t, BTreeNode *parent, uint32_t left_cidx, uint32_t left_id, uint32_t right_id) {
    BTreeNode *left = &t->nodes[left_id];
    BTreeNode *right = &t->nodes[right_id];
    for (uint32_t i = 0u; i < right->count; i++) {
        left->keys[left->count + i] = right->keys[i];
        left->u.vals[left->count + i] = right->u.vals[i];
    }
    left->count += right->count;
    left->next = right->next;
    if (right->next != BTREE_NULL) {
        t->nodes[right->next].prev = left_id;
    } else {
        t->tail_leaf = left_id;
    }
    free_node(t, right_id);

    for (uint32_t i = left_cidx; i + 1u < parent->count; i++) {
        parent->keys[i] = parent->keys[i + 1u];
        parent->u.internal.children[i + 1u] = parent->u.internal.children[i + 2u];
    }
    parent->count--;
}

static void internal_borrow_from_left(BTreeNode *parent, uint32_t cidx, BTreeNode *left, BTreeNode *node) {
    for (uint32_t i = node->count; i > 0u; i--) {
        node->keys[i] = node->keys[i - 1u];
    }
    for (uint32_t i = node->count + 1u; i > 0u; i--) {
        node->u.internal.children[i] = node->u.internal.children[i - 1u];
    }
    node->keys[0] = parent->keys[cidx - 1u];
    node->u.internal.children[0] = left->u.internal.children[left->count];
    parent->keys[cidx - 1u] = left->keys[left->count - 1u];
    left->count--;
    node->count++;
}

static void internal_borrow_from_right(BTreeNode *parent, uint32_t cidx, BTreeNode *node, BTreeNode *right) {
    node->keys[node->count] = parent->keys[cidx];
    node->u.internal.children[node->count + 1u] = right->u.internal.children[0];
    node->count++;
    parent->keys[cidx] = right->keys[0];
    for (uint32_t i = 0u; i + 1u < right->count; i++) {
        right->keys[i] = right->keys[i + 1u];
    }
    for (uint32_t i = 0u; i < right->count; i++) {
        right->u.internal.children[i] = right->u.internal.children[i + 1u];
    }
    right->count--;
}

static void internal_merge(BTree *t, BTreeNode *parent, uint32_t left_cidx, uint32_t left_id, uint32_t right_id) {
    BTreeNode *left = &t->nodes[left_id];
    BTreeNode *right = &t->nodes[right_id];
    left->keys[left->count] = parent->keys[left_cidx];
    left->count++;
    for (uint32_t i = 0u; i < right->count; i++) {
        left->keys[left->count + i] = right->keys[i];
        left->u.internal.children[left->count + i] = right->u.internal.children[i];
    }
    left->u.internal.children[left->count + right->count] = right->u.internal.children[right->count];
    left->count += right->count;
    free_node(t, right_id);

    for (uint32_t i = left_cidx; i + 1u < parent->count; i++) {
        parent->keys[i] = parent->keys[i + 1u];
        parent->u.internal.children[i + 1u] = parent->u.internal.children[i + 2u];
    }
    parent->count--;
}

bool btree_delete(BTree *t, uint64_t key) {
    if (t->root == BTREE_NULL) return false;
    uint32_t path_nodes[16];
    uint32_t path_idx[16];
    uint32_t depth = 0u;
    uint32_t lid = descend_to_leaf(t, key, path_nodes, path_idx, &depth);
    BTreeNode *leaf = &t->nodes[lid];
    uint32_t pos = lower_bound(leaf->keys, leaf->count, key);
    if (pos >= leaf->count || leaf->keys[pos] != key) return false;

    for (uint32_t i = pos; i + 1u < leaf->count; i++) {
        leaf->keys[i] = leaf->keys[i + 1u];
        leaf->u.vals[i] = leaf->u.vals[i + 1u];
    }
    leaf->count--;
    t->size--;

    if (depth == 0u) {
        if (leaf->count == 0u) {
            free_node(t, lid);
            t->root = BTREE_NULL;
            t->head_leaf = BTREE_NULL;
            t->tail_leaf = BTREE_NULL;
            t->height = 0u;
        }
        return true;
    }

    if (leaf->count >= BTREE_MIN_KEYS) return true;

    /* Rebalance leaf with parent */
    uint32_t d = depth - 1u;
    uint32_t pid = path_nodes[d];
    uint32_t cidx = path_idx[d];
    BTreeNode *parent = &t->nodes[pid];

    if (cidx > 0u) {
        BTreeNode *left = &t->nodes[parent->u.internal.children[cidx - 1u]];
        if (left->count > BTREE_MIN_KEYS) {
            leaf_borrow_from_left(parent, cidx, left, leaf);
            t->borrow_count++;
            return true;
        }
    }
    if (cidx < parent->count) {
        BTreeNode *right = &t->nodes[parent->u.internal.children[cidx + 1u]];
        if (right->count > BTREE_MIN_KEYS) {
            leaf_borrow_from_right(parent, cidx, leaf, right);
            t->borrow_count++;
            return true;
        }
    }
    if (cidx > 0u) {
        leaf_merge(t, parent, cidx - 1u, parent->u.internal.children[cidx - 1u], lid);
    } else {
        leaf_merge(t, parent, cidx, lid, parent->u.internal.children[cidx + 1u]);
    }
    t->merge_count++;

    /* Rebalance internal ancestors up to root */
    while (d > 0u) {
        uint32_t cur_id = path_nodes[d];
        BTreeNode *cur = &t->nodes[cur_id];
        if (cur->count >= BTREE_MIN_KEYS) return true;

        d--;
        pid = path_nodes[d];
        cidx = path_idx[d];
        parent = &t->nodes[pid];

        if (cidx > 0u) {
            BTreeNode *left = &t->nodes[parent->u.internal.children[cidx - 1u]];
            if (left->count > BTREE_MIN_KEYS) {
                internal_borrow_from_left(parent, cidx, left, cur);
                t->borrow_count++;
                return true;
            }
        }
        if (cidx < parent->count) {
            BTreeNode *right = &t->nodes[parent->u.internal.children[cidx + 1u]];
            if (right->count > BTREE_MIN_KEYS) {
                internal_borrow_from_right(parent, cidx, cur, right);
                t->borrow_count++;
                return true;
            }
        }
        if (cidx > 0u) {
            internal_merge(t, parent, cidx - 1u, parent->u.internal.children[cidx - 1u], cur_id);
        } else {
            internal_merge(t, parent, cidx, cur_id, parent->u.internal.children[cidx + 1u]);
        }
        t->merge_count++;
    }

    /* Collapse root if it now has 0 keys and 1 child */
    BTreeNode *root_n = &t->nodes[t->root];
    if (!root_n->is_leaf && root_n->count == 0u) {
        uint32_t old_root = t->root;
        t->root = root_n->u.internal.children[0];
        free_node(t, old_root);
        t->height--;
    }
    return true;
}

BTreeCursor btree_seek_ge(const BTree *t, uint64_t key) {
    BTreeCursor cur = { BTREE_NULL, 0u, false };
    if (t->root == BTREE_NULL) return cur;
    uint32_t lid = descend_to_leaf(t, key, NULL, NULL, NULL);
    const BTreeNode *leaf = &t->nodes[lid];
    uint32_t pos = lower_bound(leaf->keys, leaf->count, key);
    if (pos < leaf->count) {
        cur.node = lid;
        cur.idx = pos;
        cur.valid = true;
    } else if (leaf->next != BTREE_NULL) {
        cur.node = leaf->next;
        cur.idx = 0u;
        cur.valid = true;
    }
    return cur;
}

BTreeCursor btree_seek_le(const BTree *t, uint64_t key) {
    BTreeCursor cur = { BTREE_NULL, 0u, false };
    if (t->root == BTREE_NULL) return cur;
    uint32_t lid = descend_to_leaf(t, key, NULL, NULL, NULL);
    const BTreeNode *leaf = &t->nodes[lid];
    uint32_t pos = upper_bound(leaf->keys, leaf->count, key);
    if (pos > 0u) {
        cur.node = lid;
        cur.idx = pos - 1u;
        cur.valid = true;
    } else if (leaf->prev != BTREE_NULL) {
        uint32_t pid = leaf->prev;
        cur.node = pid;
        cur.idx = t->nodes[pid].count - 1u;
        cur.valid = true;
    }
    return cur;
}

bool btree_cursor_read(const BTree *t, const BTreeCursor *cur, uint64_t *out_key, uint64_t *out_val) {
    if (!cur->valid || cur->node == BTREE_NULL) return false;
    const BTreeNode *leaf = &t->nodes[cur->node];
    if (cur->idx >= leaf->count) return false;
    if (out_key) *out_key = leaf->keys[cur->idx];
    if (out_val) *out_val = leaf->u.vals[cur->idx];
    return true;
}

bool btree_cursor_next(const BTree *t, BTreeCursor *cur) {
    if (!cur->valid || cur->node == BTREE_NULL) return false;
    const BTreeNode *leaf = &t->nodes[cur->node];
    if (cur->idx + 1u < leaf->count) {
        cur->idx++;
        return true;
    }
    if (leaf->next != BTREE_NULL) {
        cur->node = leaf->next;
        cur->idx = 0u;
        return true;
    }
    cur->valid = false;
    return false;
}

bool btree_cursor_prev(const BTree *t, BTreeCursor *cur) {
    if (!cur->valid || cur->node == BTREE_NULL) return false;
    if (cur->idx > 0u) {
        cur->idx--;
        return true;
    }
    const BTreeNode *leaf = &t->nodes[cur->node];
    if (leaf->prev != BTREE_NULL) {
        cur->node = leaf->prev;
        cur->idx = t->nodes[cur->node].count - 1u;
        return true;
    }
    cur->valid = false;
    return false;
}

static uint32_t verify_rec(const BTree *t, uint32_t nid, bool is_root, uint32_t depth, uint32_t *leaf_depth,
                           uint64_t *min_k, uint64_t *max_k, BTreeStats *st) {
    const BTreeNode *n = &t->nodes[nid];
    if (!is_root && (n->count < BTREE_MIN_KEYS || n->count > BTREE_MAX_KEYS)) {
        st->ok = 0u;
    }
    if (is_root && n->count > BTREE_MAX_KEYS) st->ok = 0u;
    for (uint32_t i = 1u; i < n->count; i++) {
        if (n->keys[i - 1u] >= n->keys[i]) st->ok = 0u;
    }
    if (n->is_leaf) {
        st->leaf_count++;
        if (*leaf_depth == 0u) *leaf_depth = depth;
        else if (*leaf_depth != depth) st->ok = 0u;
        if (n->count < st->min_leaf_keys) st->min_leaf_keys = n->count;
        if (n->count > st->max_leaf_keys) st->max_leaf_keys = n->count;
        *min_k = n->keys[0];
        *max_k = n->keys[n->count - 1u];
        return n->count;
    }
    st->internal_count++;
    uint32_t total = 0u;
    uint64_t cmin = 0u, cmax = 0u;
    total += verify_rec(t, n->u.internal.children[0], false, depth + 1u, leaf_depth, &cmin, &cmax, st);
    *min_k = cmin;
    uint64_t prev_max = cmax;
    for (uint32_t i = 1u; i <= n->count; i++) {
        total += verify_rec(t, n->u.internal.children[i], false, depth + 1u, leaf_depth, &cmin, &cmax, st);
        if (prev_max >= n->keys[i - 1u] || cmin < n->keys[i - 1u]) {
            st->ok = 0u;
        }
        prev_max = cmax;
    }
    *max_k = prev_max;
    return total;
}

BTreeStats btree_verify_invariants(const BTree *t) {
    BTreeStats st = { 0u, 0u, 0xFFFFFFFFu, 0u, 1u };
    if (t->root == BTREE_NULL) {
        if (t->size != 0u) st.ok = 0u;
        return st;
    }
    uint32_t leaf_depth = 0u;
    uint64_t mn = 0u, mx = 0u;
    uint32_t total = verify_rec(t, t->root, true, 1u, &leaf_depth, &mn, &mx, &st);
    if (total != t->size || leaf_depth != t->height) st.ok = 0u;

    /* Verify doubly-linked leaf chain matches total count and strict sort order */
    uint32_t cur = t->head_leaf;
    uint32_t prev = BTREE_NULL;
    uint32_t chain_items = 0u;
    uint64_t last_k = 0u;
    bool has_last = false;
    while (cur != BTREE_NULL) {
        const BTreeNode *leaf = &t->nodes[cur];
        if (leaf->prev != prev) st.ok = 0u;
        for (uint32_t i = 0u; i < leaf->count; i++) {
            if (has_last && leaf->keys[i] <= last_k) st.ok = 0u;
            last_k = leaf->keys[i];
            has_last = true;
            chain_items++;
        }
        prev = cur;
        cur = leaf->next;
    }
    if (prev != t->tail_leaf || chain_items != t->size) st.ok = 0u;
    return st;
}
