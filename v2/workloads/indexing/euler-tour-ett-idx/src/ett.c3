module ett;

const uint MAX_VERTS = 2048;
const uint MAX_EDGES = 4096;
const uint MAX_TREAP_NODES = MAX_VERTS + 2 * MAX_EDGES + 16;
const uint EDGE_HASH_CAP = 16384; // power of 2

// SIMD 4-lane aggregate vector: [v_count, val_sum, val_max, tag_or_mask]
alias AggVec = uint[<4>];

struct TreapNode {
    uint left;
    uint right;
    uint parent;
    uint size;
    uint prio;
    uint own_val;
    uint own_mask;
    uint is_vertex;
    AggVec agg;
}

struct EdgeSlot {
    uint u;
    uint v;
    uint uv_node;
    uint vu_node;
    bool active;
}

struct EdgeHashEntry {
    ulong key; // (min(u,v) << 32) | max(u,v)
    uint edge_idx;
    uint state; // 0 = empty, 1 = occupied, 2 = tombstone
}

struct Forest {
    TreapNode[MAX_TREAP_NODES] nodes;
    EdgeSlot[MAX_EDGES] edges;
    EdgeHashEntry[EDGE_HASH_CAP] edge_map;
    uint[MAX_EDGES] free_edges;
    uint free_edge_top;
    uint[MAX_TREAP_NODES] free_nodes;
    uint free_node_top;
    uint num_verts;
    uint active_edges;
    uint rng;
}

Forest g_forest;

fn uint xorshift32(uint* s) @inline {
    uint x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

fn AggVec combine_agg(AggVec a, AggVec b) @inline {
    // Lane 0: v_count (+), Lane 1: val_sum (+), Lane 2: val_max (max), Lane 3: tag_mask (|)
    AggVec sum_v = a + b;
    uint max_val = a[2] > b[2] ? a[2] : b[2];
    uint or_mask = a[3] | b[3];
    return { sum_v[0], sum_v[1], max_val, or_mask };
}

fn void pull(uint idx) @inline {
    if (idx == 0) return;
    TreapNode* n = &g_forest.nodes[idx];
    uint cnt = 1;
    AggVec acc = n.is_vertex != 0
        ? (AggVec){ 1, n.own_val, n.own_val, n.own_mask }
        : (AggVec){ 0, 0, 0, 0 };

    if (n.left != 0) {
        TreapNode* l = &g_forest.nodes[n.left];
        cnt += l.size;
        acc = combine_agg(acc, l.agg);
    }
    if (n.right != 0) {
        TreapNode* r = &g_forest.nodes[n.right];
        cnt += r.size;
        acc = combine_agg(acc, r.agg);
    }
    n.size = cnt;
    n.agg = acc;
}

fn uint alloc_treap_node(uint is_vertex, uint val, uint mask) {
    uint idx = g_forest.free_nodes[--g_forest.free_node_top];
    uint pr = xorshift32(&g_forest.rng);
    g_forest.nodes[idx] = {
        .left = 0,
        .right = 0,
        .parent = 0,
        .size = 1,
        .prio = pr,
        .own_val = val,
        .own_mask = mask,
        .is_vertex = is_vertex,
        .agg = is_vertex != 0 ? (AggVec){ 1, val, val, mask } : (AggVec){ 0, 0, 0, 0 },
    };
    return idx;
}

fn void free_treap_node(uint idx) @inline {
    g_forest.nodes[idx] = {};
    g_forest.free_nodes[g_forest.free_node_top++] = idx;
}

fn void init_forest(uint n) {
    g_forest = {};
    g_forest.num_verts = n;
    g_forest.rng = 0x243F6A88;

    // Reserve node 0 as null; nodes 1..n are vertex occurrence nodes
    for (uint i = MAX_TREAP_NODES - 1; i > n; i--) {
        g_forest.free_nodes[g_forest.free_node_top++] = i;
    }
    for (uint i = MAX_EDGES - 1; i > 0; i--) {
        g_forest.free_edges[g_forest.free_edge_top++] = i;
    }
    g_forest.free_edges[g_forest.free_edge_top++] = 0;

    for (uint v = 0; v < n; v++) {
        uint nid = v + 1;
        uint val = ((v * 73 + 19) & 1023) + 1;
        uint mask = 1u << (v & 31);
        g_forest.nodes[nid] = {
            .left = 0,
            .right = 0,
            .parent = 0,
            .size = 1,
            .prio = xorshift32(&g_forest.rng),
            .own_val = val,
            .own_mask = mask,
            .is_vertex = 1,
            .agg = { 1, val, val, mask },
        };
    }
}

fn uint treap_root(uint x) {
    uint cur = x;
    while (g_forest.nodes[cur].parent != 0) {
        cur = g_forest.nodes[cur].parent;
    }
    return cur;
}

fn uint treap_rank(uint x) {
    uint r = g_forest.nodes[x].left != 0 ? g_forest.nodes[g_forest.nodes[x].left].size : 0;
    uint cur = x;
    while (g_forest.nodes[cur].parent != 0) {
        uint p = g_forest.nodes[cur].parent;
        if (g_forest.nodes[p].right == cur) {
            uint ls = g_forest.nodes[p].left != 0 ? g_forest.nodes[g_forest.nodes[p].left].size : 0;
            r += ls + 1;
        }
        cur = p;
    }
    return r;
}

fn void split_by_rank(uint t, uint k, uint* out_l, uint* out_r) {
    if (t == 0) {
        *out_l = 0;
        *out_r = 0;
        return;
    }
    uint l = g_forest.nodes[t].left;
    uint lsize = l != 0 ? g_forest.nodes[l].size : 0;
    if (k <= lsize) {
        uint ll, lr;
        split_by_rank(l, k, &ll, &lr);
        g_forest.nodes[t].left = lr;
        if (lr != 0) g_forest.nodes[lr].parent = t;
        g_forest.nodes[t].parent = 0;
        pull(t);
        *out_l = ll;
        *out_r = t;
    } else {
        uint rl, rr;
        split_by_rank(g_forest.nodes[t].right, k - lsize - 1, &rl, &rr);
        g_forest.nodes[t].right = rl;
        if (rl != 0) g_forest.nodes[rl].parent = t;
        g_forest.nodes[t].parent = 0;
        pull(t);
        *out_l = t;
        *out_r = rr;
    }
}

fn uint merge_treaps(uint a, uint b) {
    if (a == 0) {
        if (b != 0) g_forest.nodes[b].parent = 0;
        return b;
    }
    if (b == 0) {
        g_forest.nodes[a].parent = 0;
        return a;
    }
    if (g_forest.nodes[a].prio > g_forest.nodes[b].prio) {
        uint nr = merge_treaps(g_forest.nodes[a].right, b);
        g_forest.nodes[a].right = nr;
        if (nr != 0) g_forest.nodes[nr].parent = a;
        g_forest.nodes[a].parent = 0;
        pull(a);
        return a;
    } else {
        uint nl = merge_treaps(a, g_forest.nodes[b].left);
        g_forest.nodes[b].left = nl;
        if (nl != 0) g_forest.nodes[nl].parent = b;
        g_forest.nodes[b].parent = 0;
        pull(b);
        return b;
    }
}

fn uint reroot(uint v) {
    uint vn = v + 1;
    uint rt = treap_root(vn);
    uint rk = treap_rank(vn);
    if (rk == 0) return rt;
    uint a, b;
    split_by_rank(rt, rk, &a, &b);
    return merge_treaps(b, a);
}

fn ulong make_edge_key(uint u, uint v) @inline {
    uint lo = u < v ? u : v;
    uint hi = u < v ? v : u;
    return ((ulong)lo << 32) | (ulong)hi;
}

fn uint hash_u64(ulong k) @inline {
    ulong z = k ^ (k >> 33);
    z *= 0xff51afd7ed558ccd;
    z ^= z >> 33;
    return (uint)(z & (EDGE_HASH_CAP - 1));
}

fn void map_insert(ulong key, uint edge_idx) {
    uint idx = hash_u64(key);
    uint first_tomb = EDGE_HASH_CAP;
    while (true) {
        EdgeHashEntry* e = &g_forest.edge_map[idx];
        if (e.state == 0) {
            uint dst = first_tomb < EDGE_HASH_CAP ? first_tomb : idx;
            g_forest.edge_map[dst] = { .key = key, .edge_idx = edge_idx, .state = 1 };
            return;
        }
        if (e.state == 2 && first_tomb == EDGE_HASH_CAP) {
            first_tomb = idx;
        } else if (e.state == 1 && e.key == key) {
            e.edge_idx = edge_idx;
            return;
        }
        idx = (idx + 1) & (EDGE_HASH_CAP - 1);
    }
}

fn bool map_find(ulong key, uint* out_edge) {
    uint idx = hash_u64(key);
    while (true) {
        EdgeHashEntry* e = &g_forest.edge_map[idx];
        if (e.state == 0) return false;
        if (e.state == 1 && e.key == key) {
            *out_edge = e.edge_idx;
            return true;
        }
        idx = (idx + 1) & (EDGE_HASH_CAP - 1);
    }
}

fn bool map_remove(ulong key, uint* out_edge) {
    uint idx = hash_u64(key);
    while (true) {
        EdgeHashEntry* e = &g_forest.edge_map[idx];
        if (e.state == 0) return false;
        if (e.state == 1 && e.key == key) {
            *out_edge = e.edge_idx;
            e.state = 2;
            return true;
        }
        idx = (idx + 1) & (EDGE_HASH_CAP - 1);
    }
}

fn bool connected(uint u, uint v) {
    return treap_root(u + 1) == treap_root(v + 1);
}

fn bool link_edge(uint u, uint v) {
    if (u == v || connected(u, v)) return false;
    uint eid = g_forest.free_edges[--g_forest.free_edge_top];
    uint uv = alloc_treap_node(0, 0, 0);
    uint vu = alloc_treap_node(0, 0, 0);

    g_forest.edges[eid] = {
        .u = u,
        .v = v,
        .uv_node = uv,
        .vu_node = vu,
        .active = true,
    };
    map_insert(make_edge_key(u, v), eid);

    uint tu = reroot(u);
    uint tv = reroot(v);
    uint joined = merge_treaps(merge_treaps(tu, uv), merge_treaps(tv, vu));
    (void)joined;
    g_forest.active_edges++;
    return true;
}

fn bool cut_edge(uint u, uint v) {
    uint eid;
    if (!map_remove(make_edge_key(u, v), &eid)) return false;

    EdgeSlot* es = &g_forest.edges[eid];
    uint uv = es.uv_node;
    uint vu = es.vu_node;
    uint rt = treap_root(uv);
    uint p = treap_rank(uv);
    uint q = treap_rank(vu);
    if (p > q) {
        uint tmp = p; p = q; q = tmp;
        uint tn = uv; uv = vu; vu = tn;
    }

    uint a, rest1, uv_solo, mid_and_c, b, rest2, vu_solo, c;
    split_by_rank(rt, p, &a, &rest1);
    split_by_rank(rest1, 1, &uv_solo, &mid_and_c);
    split_by_rank(mid_and_c, q - p - 1, &b, &rest2);
    split_by_rank(rest2, 1, &vu_solo, &c);

    uint comp_other = merge_treaps(c, a);
    (void)b;
    (void)comp_other;

    free_treap_node(uv_solo);
    free_treap_node(vu_solo);
    es.active = false;
    g_forest.free_edges[g_forest.free_edge_top++] = eid;
    g_forest.active_edges--;
    return true;
}

fn void update_vertex(uint v, uint new_val, uint new_mask) {
    uint cur = v + 1;
    g_forest.nodes[cur].own_val = new_val;
    g_forest.nodes[cur].own_mask = new_mask;
    while (cur != 0) {
        pull(cur);
        cur = g_forest.nodes[cur].parent;
    }
}

fn AggVec query_component(uint v) {
    uint rt = treap_root(v + 1);
    return g_forest.nodes[rt].agg;
}
