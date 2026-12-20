module hnsw;

import heap;

extern fn float hnsw_l2_sq_simd(float* a, float* b, uint dim);
extern fn void hnsw_l2_batch4_simd(float* q, float* v0, float* v1, float* v2, float* v3, uint dim, float* out4);
extern fn void hnsw_normalize_simd(float* v, uint dim);

const uint VEC_DIM      = 64;
const uint MAX_NODES    = 1024;
const uint MAX_LAYERS   = 6;
const uint HNSW_M       = 16;
const uint HNSW_M_MAX0  = 32;
const uint EF_CONSTRUCT = 64;

struct HnswIndex {
    float[MAX_NODES * VEC_DIM] vectors;
    char[MAX_NODES] levels;
    uint[MAX_NODES * HNSW_M_MAX0] l0_links;
    char[MAX_NODES] l0_cnt;
    uint[MAX_NODES * MAX_LAYERS * HNSW_M] hi_links;
    char[MAX_NODES * MAX_LAYERS] hi_cnt;

    uint[MAX_NODES] visited_tags;
    uint visit_stamp;

    uint count;
    int enter_point;
    int max_level;
    ulong dist_evals;

    heap::MinHeap cand_heap;
    heap::MaxHeap res_heap;
}

fn void HnswIndex.reset(HnswIndex* idx) {
    idx.count = 0;
    idx.enter_point = -1;
    idx.max_level = -1;
    idx.visit_stamp = 1;
    idx.dist_evals = 0;
    for (uint i = 0; i < MAX_NODES; i++) {
        idx.visited_tags[i] = 0;
        idx.l0_cnt[i] = 0;
        idx.levels[i] = 0;
    }
    for (uint i = 0; i < MAX_NODES * MAX_LAYERS; i++) {
        idx.hi_cnt[i] = 0;
    }
}

fn float* HnswIndex.vec_ptr(HnswIndex* idx, uint id) {
    return &idx.vectors[(usz)id * (usz)VEC_DIM];
}

fn float HnswIndex.dist_to_vec(HnswIndex* idx, float* q, uint id) {
    idx.dist_evals++;
    return hnsw_l2_sq_simd(q, idx.vec_ptr(id), VEC_DIM);
}

fn uint* HnswIndex.get_links_mut(HnswIndex* idx, uint id, uint layer, char** out_cnt) {
    if (layer == 0) {
        *out_cnt = &idx.l0_cnt[id];
        return &idx.l0_links[(usz)id * (usz)HNSW_M_MAX0];
    }
    usz slot = (usz)id * (usz)MAX_LAYERS + (usz)layer;
    *out_cnt = &idx.hi_cnt[slot];
    return &idx.hi_links[slot * (usz)HNSW_M];
}

// Compute exponential level using leading zero bits of PRNG (approximates floor(-ln(u) * mL))
fn char assign_node_level(uint rng_val) {
    // Each 4-bit nibble == 0 happens with p = 1/16 ~ 1/e^(2.77) ~ 1/M (with M=16)!
    uint lvl = 0;
    uint x = rng_val;
    while (lvl + 1 < MAX_LAYERS && (x & 0xF) == 0) {
        lvl++;
        x >>= 4;
    }
    return (char)lvl;
}

fn uint HnswIndex.next_stamp(HnswIndex* idx) {
    idx.visit_stamp++;
    if (idx.visit_stamp == 0) {
        for (uint i = 0; i < MAX_NODES; i++) {
            idx.visited_tags[i] = 0;
        }
        idx.visit_stamp = 1;
    }
    return idx.visit_stamp;
}

// Greedy single-element search at upper layers
fn uint HnswIndex.greedy_search_layer(HnswIndex* idx, float* q, uint ep, uint layer, float* out_dist) {
    uint cur = ep;
    float cur_d = idx.dist_to_vec(q, cur);
    while (true) {
        bool improved = false;
        char* cnt_p = null;
        uint* links = idx.get_links_mut(cur, layer, &cnt_p);
        uint cnt = (uint)(*cnt_p);

        uint i = 0;
        float[4] batch_d;
        for (; i + 4 <= cnt; i += 4) {
            uint n0 = links[i];
            uint n1 = links[i + 1];
            uint n2 = links[i + 2];
            uint n3 = links[i + 3];
            idx.dist_evals += 4;
            hnsw_l2_batch4_simd(
                q,
                idx.vec_ptr(n0),
                idx.vec_ptr(n1),
                idx.vec_ptr(n2),
                idx.vec_ptr(n3),
                VEC_DIM,
                &batch_d[0]
            );
            for (uint b = 0; b < 4; b++) {
                if (batch_d[b] < cur_d) {
                    cur_d = batch_d[b];
                    cur = links[i + b];
                    improved = true;
                }
            }
        }
        for (; i < cnt; i++) {
            uint nb = links[i];
            float d = idx.dist_to_vec(q, nb);
            if (d < cur_d) {
                cur_d = d;
                cur = nb;
                improved = true;
            }
        }
        if (!improved) break;
    }
    *out_dist = cur_d;
    return cur;
}

// Beam search on `layer` returning up to `ef` closest items sorted ascending in `out_sorted`
fn uint HnswIndex.search_layer(HnswIndex* idx, float* q, uint ep, uint ef, uint layer, heap::DistNode* out_sorted) {
    uint stamp = idx.next_stamp();
    idx.cand_heap.clear();
    idx.res_heap.clear();

    float ep_d = idx.dist_to_vec(q, ep);
    idx.visited_tags[ep] = stamp;
    idx.cand_heap.push(ep, ep_d);
    idx.res_heap.push(ep, ep_d);

    while (idx.cand_heap.len > 0) {
        heap::DistNode c = idx.cand_heap.pop();
        float worst = idx.res_heap.peek_dist();
        if (c.dist > worst && idx.res_heap.len >= ef) {
            break;
        }

        char* cnt_p = null;
        uint* links = idx.get_links_mut(c.id, layer, &cnt_p);
        uint cnt = (uint)(*cnt_p);

        uint[32] unvis;
        uint n_unvis = 0;
        for (uint i = 0; i < cnt; i++) {
            uint nb = links[i];
            if (idx.visited_tags[nb] != stamp) {
                idx.visited_tags[nb] = stamp;
                if (n_unvis < 32) {
                    unvis[n_unvis++] = nb;
                }
            }
        }

        uint j = 0;
        float[4] bd;
        for (; j + 4 <= n_unvis; j += 4) {
            idx.dist_evals += 4;
            hnsw_l2_batch4_simd(
                q,
                idx.vec_ptr(unvis[j]),
                idx.vec_ptr(unvis[j + 1]),
                idx.vec_ptr(unvis[j + 2]),
                idx.vec_ptr(unvis[j + 3]),
                VEC_DIM,
                &bd[0]
            );
            for (uint b = 0; b < 4; b++) {
                float d = bd[b];
                if (idx.res_heap.len < ef || d < idx.res_heap.peek_dist()) {
                    idx.cand_heap.push(unvis[j + b], d);
                    idx.res_heap.push(unvis[j + b], d);
                    if (idx.res_heap.len > ef) {
                        idx.res_heap.pop();
                    }
                }
            }
        }
        for (; j < n_unvis; j++) {
            float d = idx.dist_to_vec(q, unvis[j]);
            if (idx.res_heap.len < ef || d < idx.res_heap.peek_dist()) {
                idx.cand_heap.push(unvis[j], d);
                idx.res_heap.push(unvis[j], d);
                if (idx.res_heap.len > ef) {
                    idx.res_heap.pop();
                }
            }
        }
    }

    uint n_res = (uint)idx.res_heap.len;
    for (int k = (int)n_res - 1; k >= 0; k--) {
        out_sorted[k] = idx.res_heap.pop();
    }
    return n_res;
}

// Malkov & Yashunin Algorithm 4: Diversity-preserving neighbor selection with keepPrunedConnections
fn uint HnswIndex.select_neighbors_heuristic(
    HnswIndex* idx,
    heap::DistNode* sorted_cands,
    uint n_cand,
    uint m_cap,
    uint* out_selected
) {
    heap::DistNode[64] pruned;
    uint n_pruned = 0;
    uint n_sel = 0;

    for (uint i = 0; i < n_cand && n_sel < m_cap; i++) {
        heap::DistNode e = sorted_cands[i];
        float* e_vec = idx.vec_ptr(e.id);
        bool good = true;
        for (uint j = 0; j < n_sel; j++) {
            float d_er = idx.dist_to_vec(e_vec, out_selected[j]);
            if (d_er < e.dist) {
                good = false;
                break;
            }
        }
        if (good) {
            out_selected[n_sel++] = e.id;
        } else if (n_pruned < 64) {
            pruned[n_pruned++] = e;
        }
    }

    // keepPrunedConnections = true
    for (uint i = 0; i < n_pruned && n_sel < m_cap; i++) {
        out_selected[n_sel++] = pruned[i].id;
    }
    return n_sel;
}

fn void HnswIndex.insert_vector(HnswIndex* idx, float* vec, uint rng_val) {
    uint id = idx.count;
    if (id >= MAX_NODES) return;
    idx.count++;

    float* dst = idx.vec_ptr(id);
    for (uint d = 0; d < VEC_DIM; d++) {
        dst[d] = vec[d];
    }

    char lvl = assign_node_level(rng_val);
    idx.levels[id] = lvl;

    if (idx.enter_point < 0) {
        idx.enter_point = (int)id;
        idx.max_level = (int)lvl;
        return;
    }

    uint cur_obj = (uint)idx.enter_point;
    float cur_dist = 0.0f;
    for (int l = idx.max_level; l > (int)lvl; l--) {
        cur_obj = idx.greedy_search_layer(dst, cur_obj, (uint)l, &cur_dist);
    }

    heap::DistNode[EF_CONSTRUCT + 8] cands;
    uint[HNSW_M_MAX0] selected;
    heap::DistNode[HNSW_M_MAX0 + 4] nb_cands;

    int top_l = idx.max_level < (int)lvl ? idx.max_level : (int)lvl;
    for (int l = top_l; l >= 0; l--) {
        uint ul = (uint)l;
        uint n_cand = idx.search_layer(dst, cur_obj, EF_CONSTRUCT, ul, &cands[0]);
        uint m_cap = (ul == 0) ? HNSW_M_MAX0 : HNSW_M;
        uint n_sel = idx.select_neighbors_heuristic(&cands[0], n_cand, m_cap, &selected[0]);

        char* cnt_p = null;
        uint* my_links = idx.get_links_mut(id, ul, &cnt_p);
        for (uint k = 0; k < n_sel; k++) {
            my_links[k] = selected[k];
        }
        *cnt_p = (char)n_sel;

        // Add reverse connections, pruning neighbor lists if degree > m_cap
        for (uint k = 0; k < n_sel; k++) {
            uint nb = selected[k];
            char* nb_cnt_p = null;
            uint* nb_links = idx.get_links_mut(nb, ul, &nb_cnt_p);
            uint nb_cnt = (uint)(*nb_cnt_p);
            if (nb_cnt < m_cap) {
                nb_links[nb_cnt] = id;
                *nb_cnt_p = (char)(nb_cnt + 1);
            } else {
                // Sort all nb_cnt + 1 candidates by distance to nb and run heuristic
                float* nb_vec = idx.vec_ptr(nb);
                for (uint r = 0; r < nb_cnt; r++) {
                    uint rid = nb_links[r];
                    nb_cands[r] = { rid, idx.dist_to_vec(nb_vec, rid) };
                }
                nb_cands[nb_cnt] = { id, idx.dist_to_vec(nb_vec, id) };
                uint total_c = nb_cnt + 1;
                // Insertion sort small list (<= 33)
                for (uint a = 1; a < total_c; a++) {
                    heap::DistNode key = nb_cands[a];
                    int b = (int)a - 1;
                    while (b >= 0 && nb_cands[b].dist > key.dist) {
                        nb_cands[b + 1] = nb_cands[b];
                        b--;
                    }
                    nb_cands[b + 1] = key;
                }
                uint new_cnt = idx.select_neighbors_heuristic(&nb_cands[0], total_c, m_cap, nb_links);
                *nb_cnt_p = (char)new_cnt;
            }
        }

        if (n_cand > 0) {
            cur_obj = cands[0].id;
        }
    }

    if ((int)lvl > idx.max_level) {
        idx.max_level = (int)lvl;
        idx.enter_point = (int)id;
    }
}

fn uint HnswIndex.search_knn(HnswIndex* idx, float* q, uint k, uint ef, heap::DistNode* out_k) {
    if (idx.enter_point < 0 || idx.count == 0) return 0;
    uint cur_obj = (uint)idx.enter_point;
    float cur_dist = 0.0f;
    for (int l = idx.max_level; l >= 1; l--) {
        cur_obj = idx.greedy_search_layer(q, cur_obj, (uint)l, &cur_dist);
    }
    uint actual_ef = ef > k ? ef : k;
    if (actual_ef > 256) actual_ef = 256;
    heap::DistNode[256] results;
    uint n_res = idx.search_layer(q, cur_obj, actual_ef, 0, &results[0]);
    uint ret = n_res < k ? n_res : k;
    for (uint i = 0; i < ret; i++) {
        out_k[i] = results[i];
    }
    return ret;
}
