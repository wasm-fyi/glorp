module aa_tree;

const usz MAX_NODES = 4096;

struct AANode {
    uint key;
    ulong val;
    uint left;
    uint right;
    uint level;
}

struct AATree {
    AANode[MAX_NODES] nodes;
    uint root;
    uint next_alloc;
    uint free_head;
    uint count;
}

fn void init(AATree* t) {
    // Sentinel node 0: level 0, self-loops on left/right for branchless skew/split
    t.nodes[0].key = 0;
    t.nodes[0].val = 0;
    t.nodes[0].left = 0;
    t.nodes[0].right = 0;
    t.nodes[0].level = 0;
    t.root = 0;
    t.next_alloc = 1;
    t.free_head = 0;
    t.count = 0;
}

fn uint alloc_node(AATree* t, uint key, ulong val) {
    uint idx = 0;
    if (t.free_head != 0) {
        idx = t.free_head;
        t.free_head = t.nodes[idx].right;
    } else if (t.next_alloc < (uint)MAX_NODES) {
        idx = t.next_alloc++;
    } else {
        return 0;
    }
    t.nodes[idx].key = key;
    t.nodes[idx].val = val;
    t.nodes[idx].left = 0;
    t.nodes[idx].right = 0;
    t.nodes[idx].level = 1;
    t.count += 1;
    return idx;
}

fn void free_node(AATree* t, uint idx) {
    if (idx == 0) return;
    t.nodes[idx].right = t.free_head;
    t.nodes[idx].left = 0;
    t.nodes[idx].level = 0;
    t.free_head = idx;
    t.count -= 1;
}

fn uint skew(AATree* t, uint node) {
    if (node == 0) return 0;
    uint l = t.nodes[node].left;
    if (t.nodes[l].level == t.nodes[node].level) {
        t.nodes[node].left = t.nodes[l].right;
        t.nodes[l].right = node;
        return l;
    }
    return node;
}

fn uint split(AATree* t, uint node) {
    if (node == 0) return 0;
    uint r = t.nodes[node].right;
    uint rr = t.nodes[r].right;
    if (t.nodes[node].level == t.nodes[rr].level) {
        t.nodes[node].right = t.nodes[r].left;
        t.nodes[r].left = node;
        t.nodes[r].level += 1;
        return r;
    }
    return node;
}

fn uint insert_rec(AATree* t, uint node, uint key, ulong val) {
    if (node == 0) {
        return alloc_node(t, key, val);
    }
    if (key < t.nodes[node].key) {
        t.nodes[node].left = insert_rec(t, t.nodes[node].left, key, val);
    } else if (key > t.nodes[node].key) {
        t.nodes[node].right = insert_rec(t, t.nodes[node].right, key, val);
    } else {
        t.nodes[node].val = val;
        return node;
    }
    node = skew(t, node);
    node = split(t, node);
    return node;
}

fn void insert(AATree* t, uint key, ulong val) {
    t.root = insert_rec(t, t.root, key, val);
}

fn uint decrease_level(AATree* t, uint node) {
    uint ll = t.nodes[t.nodes[node].left].level;
    uint rl = t.nodes[t.nodes[node].right].level;
    uint should_be = (ll < rl ? ll : rl) + 1;
    if (should_be < t.nodes[node].level) {
        t.nodes[node].level = should_be;
        uint r = t.nodes[node].right;
        if (should_be < t.nodes[r].level) {
            t.nodes[r].level = should_be;
        }
    }
    return node;
}

fn uint erase_rec(AATree* t, uint node, uint key) {
    if (node == 0) return 0;

    if (key < t.nodes[node].key) {
        t.nodes[node].left = erase_rec(t, t.nodes[node].left, key);
    } else if (key > t.nodes[node].key) {
        t.nodes[node].right = erase_rec(t, t.nodes[node].right, key);
    } else {
        if (t.nodes[node].left == 0 && t.nodes[node].right == 0) {
            free_node(t, node);
            return 0;
        } else if (t.nodes[node].left == 0) {
            // Successor in right subtree
            uint succ = t.nodes[node].right;
            while (t.nodes[succ].left != 0) {
                succ = t.nodes[succ].left;
            }
            t.nodes[node].key = t.nodes[succ].key;
            t.nodes[node].val = t.nodes[succ].val;
            t.nodes[node].right = erase_rec(t, t.nodes[node].right, t.nodes[succ].key);
        } else {
            // Predecessor in left subtree
            uint pred = t.nodes[node].left;
            while (t.nodes[pred].right != 0) {
                pred = t.nodes[pred].right;
            }
            t.nodes[node].key = t.nodes[pred].key;
            t.nodes[node].val = t.nodes[pred].val;
            t.nodes[node].left = erase_rec(t, t.nodes[node].left, t.nodes[pred].key);
        }
    }

    node = decrease_level(t, node);
    node = skew(t, node);
    uint r = skew(t, t.nodes[node].right);
    t.nodes[node].right = r;
    if (r != 0) {
        t.nodes[r].right = skew(t, t.nodes[r].right);
    }
    node = split(t, node);
    t.nodes[node].right = split(t, t.nodes[node].right);
    return node;
}

fn void erase(AATree* t, uint key) {
    t.root = erase_rec(t, t.root, key);
}

fn bool find(AATree* t, uint key, ulong* out_val) {
    uint cur = t.root;
    while (cur != 0) {
        uint k = t.nodes[cur].key;
        if (key < k) {
            cur = t.nodes[cur].left;
        } else if (key > k) {
            cur = t.nodes[cur].right;
        } else {
            *out_val = t.nodes[cur].val;
            return true;
        }
    }
    return false;
}

fn bool lower_bound(AATree* t, uint key, uint* out_key, ulong* out_val) {
    uint cur = t.root;
    uint best = 0;
    while (cur != 0) {
        uint k = t.nodes[cur].key;
        if (k >= key) {
            best = cur;
            cur = t.nodes[cur].left;
        } else {
            cur = t.nodes[cur].right;
        }
    }
    if (best == 0) return false;
    *out_key = t.nodes[best].key;
    *out_val = t.nodes[best].val;
    return true;
}

fn bool verify_node(AATree* t, uint node, bool has_min, uint min_k, bool has_max, uint max_k, uint* seen) {
    if (node == 0) return true;
    uint k = t.nodes[node].key;
    if (has_min && k <= min_k) return false;
    if (has_max && k >= max_k) return false;

    uint l = t.nodes[node].left;
    uint r = t.nodes[node].right;
    uint lvl = t.nodes[node].level;

    if (l == 0 && r == 0) {
        if (lvl != 1) return false;
    } else {
        if (lvl < 2 && l != 0) return false;
        if (l != 0 && t.nodes[l].level != lvl - 1) return false;
        if (l == 0 && lvl != 1) return false;
        if (r != 0) {
            uint rl = t.nodes[r].level;
            if (rl != lvl && rl != lvl - 1) return false;
            uint rr = t.nodes[r].right;
            if (rr != 0 && t.nodes[rr].level >= lvl) return false;
        }
    }

    *seen += 1;
    if (!verify_node(t, l, has_min, min_k, true, k, seen)) return false;
    if (!verify_node(t, r, true, k, has_max, max_k, seen)) return false;
    return true;
}

fn bool verify_invariants(AATree* t) {
    uint seen = 0;
    if (!verify_node(t, t.root, false, 0, false, 0, &seen)) return false;
    return seen == t.count;
}
