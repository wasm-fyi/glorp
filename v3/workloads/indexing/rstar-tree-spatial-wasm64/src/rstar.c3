module glorp::rstar;

alias Float4 = float[<4>];

const uint MAX_ENTRIES = 12;
const uint MIN_ENTRIES = 4;
const uint REINSERT_P  = 4;   // ~30% of 13 entries
const uint MAX_NODES   = 1024;
const uint MAX_DEPTH   = 16;
const uint MAX_ITEMS   = 2048;

struct Mbr {
    Float4 min_pt; // (min_x, min_y, min_z, 0)
    Float4 max_pt; // (max_x, max_y, max_z, 0)
}

struct Entry {
    Mbr box;
    uint child_or_id;
}

struct RStarNode {
    Entry[MAX_ENTRIES] entries;
    uint count;
    uint level; // 0 = leaf
    bool in_use;
}

struct RStarTree {
    RStarNode[MAX_NODES] nodes;
    uint root;
    uint root_level;
    uint node_count;
    uint item_count;
    uint split_count;
    uint reinsert_count;
    bool[MAX_DEPTH] reinsert_done;
    // Scratch buffer for deferred reinsertions
    Entry[128] reinsert_buf;
    uint[128] reinsert_lvl;
    uint reinsert_top;
}

fn Float4 v4_min(Float4 a, Float4 b) @inline {
    return $$select($$veccomplt(a, b), a, b);
}

fn Float4 v4_max(Float4 a, Float4 b) @inline {
    return $$select($$veccompgt(a, b), a, b);
}

fn Mbr mbr_empty() @inline {
    Mbr m;
    m.min_pt = { 1e30f, 1e30f, 1e30f, 0.0f };
    m.max_pt = { -1e30f, -1e30f, -1e30f, 0.0f };
    return m;
}

fn Mbr mbr_make(float x0, float y0, float z0, float x1, float y1, float z1) @inline {
    Mbr m;
    m.min_pt = { x0, y0, z0, 0.0f };
    m.max_pt = { x1, y1, z1, 0.0f };
    return m;
}

fn Mbr mbr_union(Mbr a, Mbr b) @inline {
    Mbr r;
    r.min_pt = v4_min(a.min_pt, b.min_pt);
    r.max_pt = v4_max(a.max_pt, b.max_pt);
    return r;
}

fn float mbr_area(Mbr a) @inline {
    Float4 d = a.max_pt - a.min_pt;
    return d[0] * d[1] * d[2];
}

fn float mbr_margin(Mbr a) @inline {
    Float4 d = a.max_pt - a.min_pt;
    return 4.0f * (d[0] + d[1] + d[2]);
}

fn float mbr_overlap(Mbr a, Mbr b) @inline {
    Float4 lo = v4_max(a.min_pt, b.min_pt);
    Float4 hi = v4_min(a.max_pt, b.max_pt);
    Float4 d = v4_max(hi - lo, { 0.0f, 0.0f, 0.0f, 0.0f });
    return d[0] * d[1] * d[2];
}

fn bool mbr_intersects(Mbr a, Mbr b) @inline {
    return a.max_pt[0] >= b.min_pt[0] && b.max_pt[0] >= a.min_pt[0]
        && a.max_pt[1] >= b.min_pt[1] && b.max_pt[1] >= a.min_pt[1]
        && a.max_pt[2] >= b.min_pt[2] && b.max_pt[2] >= a.min_pt[2];
}

fn bool mbr_contains(Mbr outer, Mbr inner) @inline {
    return outer.min_pt[0] <= inner.min_pt[0] && outer.max_pt[0] >= inner.max_pt[0]
        && outer.min_pt[1] <= inner.min_pt[1] && outer.max_pt[1] >= inner.max_pt[1]
        && outer.min_pt[2] <= inner.min_pt[2] && outer.max_pt[2] >= inner.max_pt[2];
}

fn float mbr_mindist_sq(Mbr a, Float4 pt) @inline {
    Float4 cl = v4_max(a.min_pt, v4_min(pt, a.max_pt));
    Float4 d = pt - cl;
    return d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
}

fn float mbr_center_dist_sq(Mbr a, Mbr b) @inline {
    Float4 ca = (a.min_pt + a.max_pt) * 0.5f;
    Float4 cb = (b.min_pt + b.max_pt) * 0.5f;
    Float4 d = ca - cb;
    return d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
}

fn Mbr node_mbr(RStarTree* t, uint nid) {
    RStarNode* n = &t.nodes[nid];
    Mbr m = mbr_empty();
    for (uint i = 0; i < n.count; i++) {
        m = mbr_union(m, n.entries[i].box);
    }
    return m;
}

fn uint alloc_node(RStarTree* t, uint level) {
    for (uint i = 0; i < MAX_NODES; i++) {
        if (!t.nodes[i].in_use) {
            t.nodes[i].in_use = true;
            t.nodes[i].count = 0;
            t.nodes[i].level = level;
            t.node_count++;
            return i;
        }
    }
    return 0xFFFFFFFFu;
}

fn void free_node(RStarTree* t, uint nid) {
    if (nid < MAX_NODES && t.nodes[nid].in_use) {
        t.nodes[nid].in_use = false;
        t.nodes[nid].count = 0;
        t.node_count--;
    }
}

fn void tree_init(RStarTree* t) {
    for (uint i = 0; i < MAX_NODES; i++) {
        t.nodes[i].in_use = false;
        t.nodes[i].count = 0;
        t.nodes[i].level = 0;
    }
    t.node_count = 0;
    t.item_count = 0;
    t.split_count = 0;
    t.reinsert_count = 0;
    t.reinsert_top = 0;
    t.root = alloc_node(t, 0);
    t.root_level = 0;
}

fn void sort_entries(Entry* arr, uint n, uint axis, bool by_max) {
    for (uint i = 1; i < n; i++) {
        Entry key = arr[i];
        float kv = by_max ? key.box.max_pt[axis] : key.box.min_pt[axis];
        float k_alt = by_max ? key.box.min_pt[axis] : key.box.max_pt[axis];
        uint j = i;
        while (j > 0) {
            float jv = by_max ? arr[j - 1].box.max_pt[axis] : arr[j - 1].box.min_pt[axis];
            float j_alt = by_max ? arr[j - 1].box.min_pt[axis] : arr[j - 1].box.max_pt[axis];
            if (jv < kv || (jv == kv && j_alt <= k_alt)) break;
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

fn Mbr range_mbr(Entry* arr, uint lo, uint hi) {
    Mbr m = arr[lo].box;
    for (uint i = lo + 1; i < hi; i++) {
        m = mbr_union(m, arr[i].box);
    }
    return m;
}

// Beckmann R*-Tree split on M+1 entries into `nid` and a newly allocated sibling `new_nid`.
fn uint split_node(RStarTree* t, uint nid, Entry extra) {
    t.split_count++;
    Entry[MAX_ENTRIES + 1] all;
    RStarNode* n = &t.nodes[nid];
    for (uint i = 0; i < MAX_ENTRIES; i++) {
        all[i] = n.entries[i];
    }
    all[MAX_ENTRIES] = extra;
    const uint TOTAL = MAX_ENTRIES + 1;

    uint best_axis = 0;
    float best_axis_margin = 1e35f;

    Entry[MAX_ENTRIES + 1] tmp;
    for (uint axis = 0; axis < 3; axis++) {
        float margin_sum = 0.0f;
        for (uint pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < TOTAL; i++) tmp[i] = all[i];
            sort_entries(&tmp[0], TOTAL, axis, pass == 1);
            for (uint k = MIN_ENTRIES; k <= TOTAL - MIN_ENTRIES; k++) {
                Mbr g1 = range_mbr(&tmp[0], 0, k);
                Mbr g2 = range_mbr(&tmp[0], k, TOTAL);
                margin_sum += mbr_margin(g1) + mbr_margin(g2);
            }
        }
        if (margin_sum < best_axis_margin) {
            best_axis_margin = margin_sum;
            best_axis = axis;
        }
    }

    uint best_pass = 0;
    uint best_k = MIN_ENTRIES;
    float best_overlap = 1e35f;
    float best_area = 1e35f;
    Entry[MAX_ENTRIES + 1] best_sorted;

    for (uint pass = 0; pass < 2; pass++) {
        for (uint i = 0; i < TOTAL; i++) tmp[i] = all[i];
        sort_entries(&tmp[0], TOTAL, best_axis, pass == 1);
        for (uint k = MIN_ENTRIES; k <= TOTAL - MIN_ENTRIES; k++) {
            Mbr g1 = range_mbr(&tmp[0], 0, k);
            Mbr g2 = range_mbr(&tmp[0], k, TOTAL);
            float ov = mbr_overlap(g1, g2);
            float ar = mbr_area(g1) + mbr_area(g2);
            if (ov < best_overlap || (ov == best_overlap && ar < best_area)) {
                best_overlap = ov;
                best_area = ar;
                best_pass = pass;
                best_k = k;
            }
        }
    }

    for (uint i = 0; i < TOTAL; i++) best_sorted[i] = all[i];
    sort_entries(&best_sorted[0], TOTAL, best_axis, best_pass == 1);

    n.count = best_k;
    for (uint i = 0; i < best_k; i++) {
        n.entries[i] = best_sorted[i];
    }

    uint sib = alloc_node(t, n.level);
    RStarNode* sn = &t.nodes[sib];
    sn.count = TOTAL - best_k;
    for (uint i = 0; i < sn.count; i++) {
        sn.entries[i] = best_sorted[best_k + i];
    }
    return sib;
}

fn uint choose_subtree(RStarTree* t, uint nid, Mbr box, uint target_level, uint* path, uint* path_idx, uint* path_len) {
    uint cur = nid;
    *path_len = 0;
    while (t.nodes[cur].level > target_level) {
        RStarNode* n = &t.nodes[cur];
        uint best_i = 0;
        if (n.level == target_level + 1) {
            // Minimize overlap enlargement, tie-break by area enlargement, then area.
            float best_ov_inc = 1e35f;
            float best_ar_inc = 1e35f;
            float best_ar = 1e35f;
            for (uint i = 0; i < n.count; i++) {
                Mbr orig = n.entries[i].box;
                Mbr enl = mbr_union(orig, box);
                float ov_before = 0.0f;
                float ov_after = 0.0f;
                for (uint j = 0; j < n.count; j++) {
                    if (j == i) continue;
                    ov_before += mbr_overlap(orig, n.entries[j].box);
                    ov_after += mbr_overlap(enl, n.entries[j].box);
                }
                float ov_inc = ov_after - ov_before;
                float orig_ar = mbr_area(orig);
                float ar_inc = mbr_area(enl) - orig_ar;
                if (ov_inc < best_ov_inc
                    || (ov_inc == best_ov_inc && (ar_inc < best_ar_inc
                        || (ar_inc == best_ar_inc && orig_ar < best_ar)))) {
                    best_ov_inc = ov_inc;
                    best_ar_inc = ar_inc;
                    best_ar = orig_ar;
                    best_i = i;
                }
            }
        } else {
            // Minimize area enlargement, tie-break by area.
            float best_ar_inc = 1e35f;
            float best_ar = 1e35f;
            for (uint i = 0; i < n.count; i++) {
                Mbr orig = n.entries[i].box;
                Mbr enl = mbr_union(orig, box);
                float orig_ar = mbr_area(orig);
                float ar_inc = mbr_area(enl) - orig_ar;
                if (ar_inc < best_ar_inc || (ar_inc == best_ar_inc && orig_ar < best_ar)) {
                    best_ar_inc = ar_inc;
                    best_ar = orig_ar;
                    best_i = i;
                }
            }
        }
        path[*path_len] = cur;
        path_idx[*path_len] = best_i;
        (*path_len)++;
        cur = n.entries[best_i].child_or_id;
    }
    return cur;
}

fn void update_path_mbrs(RStarTree* t, uint* path, uint* path_idx, uint path_len, uint cur_nid) {
    uint child = cur_nid;
    for (int p = (int)path_len - 1; p >= 0; p--) {
        uint parent = path[(uint)p];
        uint idx = path_idx[(uint)p];
        t.nodes[parent].entries[idx].box = node_mbr(t, child);
        child = parent;
    }
}

fn void insert_entry_at_level(RStarTree* t, Entry entry, uint target_level) {
    uint[MAX_DEPTH] path;
    uint[MAX_DEPTH] path_idx;
    uint path_len = 0;

    uint target = choose_subtree(t, t.root, entry.box, target_level, &path[0], &path_idx[0], &path_len);

    if (t.nodes[target].count < MAX_ENTRIES) {
        uint c = t.nodes[target].count;
        t.nodes[target].entries[c] = entry;
        t.nodes[target].count = c + 1;
        update_path_mbrs(t, &path[0], &path_idx[0], path_len, target);
        return;
    }

    // Overflow treatment: 30% forced reinsert if not root and not yet done at this level.
    if (target != t.root && target_level < MAX_DEPTH && !t.reinsert_done[target_level]) {
        t.reinsert_done[target_level] = true;
        t.reinsert_count++;

        Entry[MAX_ENTRIES + 1] all;
        float[MAX_ENTRIES + 1] dists;
        RStarNode* tn = &t.nodes[target];
        Mbr full_mbr = entry.box;
        for (uint i = 0; i < MAX_ENTRIES; i++) {
            all[i] = tn.entries[i];
            full_mbr = mbr_union(full_mbr, all[i].box);
        }
        all[MAX_ENTRIES] = entry;
        const uint TOTAL = MAX_ENTRIES + 1;

        for (uint i = 0; i < TOTAL; i++) {
            dists[i] = mbr_center_dist_sq(all[i].box, full_mbr);
        }
        // Sort descending by center distance so indices [0 .. REINSERT_P) are farthest
        for (uint i = 1; i < TOTAL; i++) {
            Entry ke = all[i];
            float kd = dists[i];
            uint j = i;
            while (j > 0 && dists[j - 1] < kd) {
                all[j] = all[j - 1];
                dists[j] = dists[j - 1];
                j--;
            }
            all[j] = ke;
            dists[j] = kd;
        }

        // Keep closest TOTAL - REINSERT_P entries in `target`
        uint keep = TOTAL - REINSERT_P;
        tn.count = keep;
        for (uint i = 0; i < keep; i++) {
            tn.entries[i] = all[REINSERT_P + i];
        }
        update_path_mbrs(t, &path[0], &path_idx[0], path_len, target);

        // Queue farthest REINSERT_P entries for reinsertion (closest-first: reverse of [0..REINSERT_P))
        for (int i = (int)REINSERT_P - 1; i >= 0; i--) {
            if (t.reinsert_top < 128) {
                t.reinsert_buf[t.reinsert_top] = all[(uint)i];
                t.reinsert_lvl[t.reinsert_top] = target_level;
                t.reinsert_top++;
            }
        }
        return;
    }

    // Split and propagate upward
    uint sib = split_node(t, target, entry);
    uint cur = target;
    uint cur_sib = sib;

    for (int p = (int)path_len - 1; p >= 0; p--) {
        uint parent = path[(uint)p];
        uint idx = path_idx[(uint)p];
        t.nodes[parent].entries[idx].box = node_mbr(t, cur);

        Entry sib_entry;
        sib_entry.box = node_mbr(t, cur_sib);
        sib_entry.child_or_id = cur_sib;

        if (t.nodes[parent].count < MAX_ENTRIES) {
            uint c = t.nodes[parent].count;
            t.nodes[parent].entries[c] = sib_entry;
            t.nodes[parent].count = c + 1;
            update_path_mbrs(t, &path[0], &path_idx[0], (uint)p, parent);
            return;
        }
        // Parent also overflows -> split upward
        cur_sib = split_node(t, parent, sib_entry);
        cur = parent;
    }

    // Root split -> allocate new root
    uint new_root = alloc_node(t, t.root_level + 1);
    t.nodes[new_root].entries[0].box = node_mbr(t, cur);
    t.nodes[new_root].entries[0].child_or_id = cur;
    t.nodes[new_root].entries[1].box = node_mbr(t, cur_sib);
    t.nodes[new_root].entries[1].child_or_id = cur_sib;
    t.nodes[new_root].count = 2;
    t.root = new_root;
    t.root_level++;
}

fn void insert_item(RStarTree* t, Mbr box, uint item_id) {
    for (uint i = 0; i < MAX_DEPTH; i++) {
        t.reinsert_done[i] = false;
    }
    t.reinsert_top = 0;

    Entry e;
    e.box = box;
    e.child_or_id = item_id;
    insert_entry_at_level(t, e, 0);

    while (t.reinsert_top > 0) {
        t.reinsert_top--;
        Entry re = t.reinsert_buf[t.reinsert_top];
        uint lvl = t.reinsert_lvl[t.reinsert_top];
        insert_entry_at_level(t, re, lvl);
    }
    t.item_count++;
}

struct OrphanNode {
    uint nid;
}

fn bool delete_rec(RStarTree* t, uint nid, uint item_id, Mbr box, uint* orphans, uint* orphan_cnt) {
    RStarNode* n = &t.nodes[nid];
    if (n.level == 0) {
        for (uint i = 0; i < n.count; i++) {
            if (n.entries[i].child_or_id == item_id) {
                n.entries[i] = n.entries[n.count - 1];
                n.count--;
                return true;
            }
        }
        return false;
    }

    for (uint i = 0; i < n.count; i++) {
        if (!mbr_intersects(n.entries[i].box, box)) continue;
        uint child = n.entries[i].child_or_id;
        if (delete_rec(t, child, item_id, box, orphans, orphan_cnt)) {
            if (t.nodes[child].count < MIN_ENTRIES) {
                // Remove child from parent and record orphan for reinsertion
                orphans[*orphan_cnt] = child;
                (*orphan_cnt)++;
                n.entries[i] = n.entries[n.count - 1];
                n.count--;
            } else {
                n.entries[i].box = node_mbr(t, child);
            }
            return true;
        }
    }
    return false;
}

fn bool delete_item(RStarTree* t, Mbr box, uint item_id) {
    uint[MAX_DEPTH] orphans;
    uint orphan_cnt = 0;
    if (!delete_rec(t, t.root, item_id, box, &orphans[0], &orphan_cnt)) {
        return false;
    }
    t.item_count--;

    for (uint k = 0; k < orphan_cnt; k++) {
        uint oid = orphans[k];
        uint lvl = t.nodes[oid].level;
        for (uint j = 0; j < t.nodes[oid].count; j++) {
            for (uint d = 0; d < MAX_DEPTH; d++) t.reinsert_done[d] = false;
            t.reinsert_top = 0;
            insert_entry_at_level(t, t.nodes[oid].entries[j], lvl);
            while (t.reinsert_top > 0) {
                t.reinsert_top--;
                Entry re = t.reinsert_buf[t.reinsert_top];
                uint rlvl = t.reinsert_lvl[t.reinsert_top];
                insert_entry_at_level(t, re, rlvl);
            }
        }
        free_node(t, oid);
    }

    // Shrink root if internal root has single child
    while (t.nodes[t.root].level > 0 && t.nodes[t.root].count == 1) {
        uint old_root = t.root;
        t.root = t.nodes[old_root].entries[0].child_or_id;
        t.root_level--;
        free_node(t, old_root);
    }
    return true;
}

fn void range_query_rec(RStarTree* t, uint nid, Mbr query, uint* out_ids, uint* out_cnt, uint max_out) {
    RStarNode* n = &t.nodes[nid];
    if (n.level == 0) {
        for (uint i = 0; i < n.count; i++) {
            if (mbr_intersects(n.entries[i].box, query)) {
                if (*out_cnt < max_out) {
                    out_ids[*out_cnt] = n.entries[i].child_or_id;
                }
                (*out_cnt)++;
            }
        }
        return;
    }
    for (uint i = 0; i < n.count; i++) {
        if (mbr_intersects(n.entries[i].box, query)) {
            range_query_rec(t, n.entries[i].child_or_id, query, out_ids, out_cnt, max_out);
        }
    }
}

fn uint range_query(RStarTree* t, Mbr query, uint* out_ids, uint max_out) {
    uint cnt = 0;
    range_query_rec(t, t.root, query, out_ids, &cnt, max_out);
    return cnt;
}

struct KnnCand {
    uint id_or_node;
    float dist_sq;
    bool is_item;
}

fn uint knn_query(RStarTree* t, Float4 pt, uint k, uint* out_ids, float* out_dists) {
    KnnCand[512] heap;
    uint hlen = 0;

    // Push root
    heap[hlen].id_or_node = t.root;
    heap[hlen].dist_sq = mbr_mindist_sq(node_mbr(t, t.root), pt);
    heap[hlen].is_item = false;
    hlen++;

    uint found = 0;
    while (hlen > 0 && found < k) {
        // Pop min dist_sq
        uint best = 0;
        for (uint i = 1; i < hlen; i++) {
            if (heap[i].dist_sq < heap[best].dist_sq
                || (heap[i].dist_sq == heap[best].dist_sq && heap[i].is_item && !heap[best].is_item)
                || (heap[i].dist_sq == heap[best].dist_sq && heap[i].is_item == heap[best].is_item
                    && heap[i].id_or_node < heap[best].id_or_node)) {
                best = i;
            }
        }
        KnnCand top = heap[best];
        heap[best] = heap[hlen - 1];
        hlen--;

        if (top.is_item) {
            out_ids[found] = top.id_or_node;
            out_dists[found] = top.dist_sq;
            found++;
        } else {
            RStarNode* n = &t.nodes[top.id_or_node];
            for (uint i = 0; i < n.count; i++) {
                if (hlen >= 512) break;
                heap[hlen].id_or_node = n.entries[i].child_or_id;
                heap[hlen].dist_sq = mbr_mindist_sq(n.entries[i].box, pt);
                heap[hlen].is_item = (n.level == 0);
                hlen++;
            }
        }
    }
    return found;
}

fn bool verify_rec(RStarTree* t, uint nid, uint expected_level, Mbr* out_mbr, uint* out_items) {
    if (nid >= MAX_NODES || !t.nodes[nid].in_use) return false;
    RStarNode* n = &t.nodes[nid];
    if (n.level != expected_level) return false;
    if (nid != t.root && (n.count < MIN_ENTRIES || n.count > MAX_ENTRIES)) return false;
    if (nid == t.root && n.level > 0 && n.count < 2) return false;

    Mbr agg = mbr_empty();
    if (n.level == 0) {
        for (uint i = 0; i < n.count; i++) {
            agg = mbr_union(agg, n.entries[i].box);
            (*out_items)++;
        }
    } else {
        for (uint i = 0; i < n.count; i++) {
            Mbr child_m;
            if (!verify_rec(t, n.entries[i].child_or_id, expected_level - 1, &child_m, out_items)) {
                return false;
            }
            if (!mbr_contains(n.entries[i].box, child_m)) return false;
            agg = mbr_union(agg, n.entries[i].box);
        }
    }
    *out_mbr = agg;
    return true;
}

fn bool verify_tree(RStarTree* t) {
    Mbr root_m;
    uint items = 0;
    if (!verify_rec(t, t.root, t.root_level, &root_m, &items)) return false;
    return items == t.item_count;
}
