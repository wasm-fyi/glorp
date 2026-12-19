module day_rf;

import newick;

const uint BSET_CAP = 1024; // power of 2 > 2 * MAX_LEAVES

struct BipartitionSet {
    uint[BSET_CAP] keys;
    bool[BSET_CAP] used;
}

struct RfResult {
    uint internal_1;
    uint internal_2;
    uint shared;
    uint rf_dist;
    uint norm_rf_ppm;
    bool valid;
}

fn void bset_clear(BipartitionSet* s) {
    for (uint i = 0; i < BSET_CAP; i++) {
        s.used[i] = false;
    }
}

fn uint bset_hash(uint k) @inline {
    uint x = k * 2654435761;
    return (x ^ (x >> 16)) & (BSET_CAP - 1);
}

fn void bset_insert(BipartitionSet* s, uint min_id, uint max_id) {
    uint key = (min_id << 16) | max_id;
    uint idx = bset_hash(key);
    while (s.used[idx]) {
        if (s.keys[idx] == key) return;
        idx = (idx + 1) & (BSET_CAP - 1);
    }
    s.used[idx] = true;
    s.keys[idx] = key;
}

fn bool bset_contains(BipartitionSet* s, uint min_id, uint max_id) {
    uint key = (min_id << 16) | max_id;
    uint idx = bset_hash(key);
    while (s.used[idx]) {
        if (s.keys[idx] == key) return true;
        idx = (idx + 1) & (BSET_CAP - 1);
    }
    return false;
}

fn bool str_eq(char* a, uint alen, char* b, uint blen) {
    if (alen != blen) return false;
    for (uint i = 0; i < alen; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

// Find node_id in t2 matching leaf name of t1's leaf 0
fn int find_matching_leaf(
    UnrootedTree* t,
    char* t_buf,
    char* target_name,
    uint target_len,
    ulong target_hash
) {
    for (uint i = 0; i < t.num_leaves; i++) {
        int nid = t.leaf_node[i];
        if (t.nodes[nid].name_hash == target_hash) {
            if (str_eq(t_buf + t.nodes[nid].name_off, t.nodes[nid].name_len, target_name, target_len)) {
                return nid;
            }
        }
    }
    return -1;
}

struct SubtreeInfo {
    uint min_id;
    uint max_id;
    uint count;
}

fn SubtreeInfo dfs_tree1(
    UnrootedTree* t1,
    int u,
    int parent,
    uint* next_euler_id,
    uint* t1_node_to_euler,
    BipartitionSet* bset,
    uint* internal_edges,
    uint total_leaves
) {
    if (t1.nodes[u].leaf_idx >= 0) {
        uint eid = (*next_euler_id)++;
        t1_node_to_euler[t1.nodes[u].leaf_idx] = eid;
        SubtreeInfo res;
        res.min_id = eid;
        res.max_id = eid;
        res.count = 1;
        return res;
    }

    SubtreeInfo agg;
    agg.min_id = 0xFFFFFFFF;
    agg.max_id = 0;
    agg.count = 0;

    for (uint i = 0; i < t1.nodes[u].degree; i++) {
        int v = t1.nodes[u].nbr[i];
        if (v == parent) continue;
        SubtreeInfo ch = dfs_tree1(t1, v, u, next_euler_id, t1_node_to_euler, bset, internal_edges, total_leaves);
        if (ch.min_id < agg.min_id) agg.min_id = ch.min_id;
        if (ch.max_id > agg.max_id) agg.max_id = ch.max_id;
        agg.count += ch.count;
    }

    // Record non-trivial bipartition (excluding root-of-clade containing anchor leaf 0, and leaves)
    if (parent >= 0 && agg.count > 1 && agg.count < total_leaves - 1) {
        bset_insert(bset, agg.min_id, agg.max_id);
        (*internal_edges)++;
    }
    return agg;
}

fn SubtreeInfo dfs_tree2(
    UnrootedTree* t2,
    int u,
    int parent,
    uint* t2_leaf_to_euler,
    BipartitionSet* bset,
    uint* internal_edges,
    uint* shared,
    uint total_leaves
) {
    int lidx = t2.nodes[u].leaf_idx;
    if (lidx >= 0) {
        uint eid = t2_leaf_to_euler[lidx];
        SubtreeInfo res;
        res.min_id = eid;
        res.max_id = eid;
        res.count = 1;
        return res;
    }

    SubtreeInfo agg;
    agg.min_id = 0xFFFFFFFF;
    agg.max_id = 0;
    agg.count = 0;

    for (uint i = 0; i < t2.nodes[u].degree; i++) {
        int v = t2.nodes[u].nbr[i];
        if (v == parent) continue;
        SubtreeInfo ch = dfs_tree2(t2, v, u, t2_leaf_to_euler, bset, internal_edges, shared, total_leaves);
        if (ch.min_id < agg.min_id) agg.min_id = ch.min_id;
        if (ch.max_id > agg.max_id) agg.max_id = ch.max_id;
        agg.count += ch.count;
    }

    if (parent >= 0 && agg.count > 1 && agg.count < total_leaves - 1) {
        (*internal_edges)++;
        if (agg.max_id - agg.min_id + 1 == agg.count) {
            if (bset_contains(bset, agg.min_id, agg.max_id)) {
                (*shared)++;
            }
        }
    }
    return agg;
}

// Day's O(n) Robinson-Foulds distance between two unrooted/rooted Newick trees on the same leaf set.
fn RfResult compute_robinson_foulds(
    UnrootedTree* t1,
    char* buf1,
    UnrootedTree* t2,
    char* buf2,
    BipartitionSet* bset
) {
    RfResult res;
    res.internal_1 = 0;
    res.internal_2 = 0;
    res.shared = 0;
    res.rf_dist = 0;
    res.norm_rf_ppm = 0;
    res.valid = false;

    uint n = t1.num_leaves;
    if (n != t2.num_leaves || n < 4) return res;

    // Build leaf-name hash map from t1 leaves to t1.leaf_idx
    const uint LMAP_CAP = 512;
    int[LMAP_CAP] lmap_idx;
    for (uint i = 0; i < LMAP_CAP; i++) lmap_idx[i] = -1;

    for (uint i = 0; i < n; i++) {
        int nid = t1.leaf_node[i];
        uint slot = (uint)(t1.nodes[nid].name_hash & (LMAP_CAP - 1));
        while (lmap_idx[slot] >= 0) {
            slot = (slot + 1) & (LMAP_CAP - 1);
        }
        lmap_idx[slot] = (int)i;
    }

    // Map each leaf in t2 -> t1's leaf_idx in O(n)
    int[newick::MAX_LEAVES] t2_to_t1;
    for (uint i = 0; i < n; i++) {
        int nid2 = t2.leaf_node[i];
        ulong h2 = t2.nodes[nid2].name_hash;
        char* nm2 = buf2 + t2.nodes[nid2].name_off;
        uint nl2 = t2.nodes[nid2].name_len;

        uint slot = (uint)(h2 & (LMAP_CAP - 1));
        int matched = -1;
        while (lmap_idx[slot] >= 0) {
            int cand_lidx = lmap_idx[slot];
            int nid1 = t1.leaf_node[cand_lidx];
            if (t1.nodes[nid1].name_hash == h2 &&
                str_eq(buf1 + t1.nodes[nid1].name_off, t1.nodes[nid1].name_len, nm2, nl2)) {
                matched = cand_lidx;
                break;
            }
            slot = (slot + 1) & (LMAP_CAP - 1);
        }
        if (matched < 0) return res;
        t2_to_t1[i] = matched;
    }

    // Anchor both trees at t1's leaf 0 (and its corresponding leaf in t2)
    int anchor1 = t1.leaf_node[0];
    int anchor2 = -1;
    for (uint i = 0; i < n; i++) {
        if (t2_to_t1[i] == 0) {
            anchor2 = t2.leaf_node[i];
            break;
        }
    }
    if (anchor2 < 0 || t1.nodes[anchor1].degree == 0 || t2.nodes[anchor2].degree == 0) return res;

    bset_clear(bset);
    uint[newick::MAX_LEAVES] t1_euler;
    uint next_id = 0;
    t1_euler[0] = next_id++; // anchor leaf gets Euler ID 0

    // Root DFS at anchor1's neighbor, ignoring anchor1
    int root1 = t1.nodes[anchor1].nbr[0];
    uint internal1 = 0;
    dfs_tree1(t1, root1, anchor1, &next_id, &t1_euler[0], bset, &internal1, n);

    uint[newick::MAX_LEAVES] t2_euler;
    for (uint i = 0; i < n; i++) {
        t2_euler[i] = t1_euler[t2_to_t1[i]];
    }

    int root2 = t2.nodes[anchor2].nbr[0];
    uint internal2 = 0;
    uint shared = 0;
    dfs_tree2(t2, root2, anchor2, &t2_euler[0], bset, &internal2, &shared, n);

    uint total_internal = internal1 + internal2;
    uint rf = total_internal - 2 * shared;
    uint norm_ppm = (total_internal > 0) ? (uint)(((ulong)rf * 1000000) / (ulong)total_internal) : 0;

    res.internal_1 = internal1;
    res.internal_2 = internal2;
    res.shared = shared;
    res.rf_dist = rf;
    res.norm_rf_ppm = norm_ppm;
    res.valid = true;
    return res;
}
