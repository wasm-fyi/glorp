module kdtree;

const uint MAX_POINTS = 768;
const uint MAX_DIMS = 4;
const uint MAX_NODES = 512;
const uint LEAF_SIZE = 12;

struct KdNode {
    uint start;
    uint end;
    int left;
    int right;
    uint split_dim;
    float split_val;
    float[MAX_DIMS] bbox_min;
    float[MAX_DIMS] bbox_max;
}

struct KdTree {
    uint n_points;
    uint dims;
    uint n_nodes;
    uint[MAX_POINTS] indices;
    KdNode[MAX_NODES] nodes;
}

fn float coord_at(float* pts, uint dims, uint pt_idx, uint d) @inline {
    return pts[pt_idx * dims + d];
}

fn void swap_idx(uint* indices, uint a, uint b) @inline {
    uint tmp = indices[a];
    indices[a] = indices[b];
    indices[b] = tmp;
}

/// Partitions indices[left..right] around the k-th element along dimension `dim`
/// using Hoare-style quickselect with median-of-three pivot.
fn void nth_element(KdTree* tree, float* pts, uint left, uint right, uint k, uint dim) {
    uint l = left;
    uint r = right;
    while (l < r) {
        uint mid = l + ((r - l) >> 1);
        float vl = coord_at(pts, tree.dims, tree.indices[l], dim);
        float vm = coord_at(pts, tree.dims, tree.indices[mid], dim);
        float vr = coord_at(pts, tree.dims, tree.indices[r], dim);
        if (vm < vl) { swap_idx(&tree.indices, l, mid); float t = vl; vl = vm; vm = t; }
        if (vr < vl) { swap_idx(&tree.indices, l, r); vr = vl; }
        if (vr < vm) { swap_idx(&tree.indices, mid, r); vm = vr; }
        float pivot = vm;
        swap_idx(&tree.indices, mid, r);

        uint store = l;
        for (uint i = l; i < r; i++) {
            if (coord_at(pts, tree.dims, tree.indices[i], dim) < pivot) {
                swap_idx(&tree.indices, store, i);
                store++;
            }
        }
        swap_idx(&tree.indices, store, r);

        if (store == k) return;
        if (k < store) {
            if (store == 0) return;
            r = store - 1;
        } else {
            l = store + 1;
        }
    }
}

fn int build_node(KdTree* tree, float* pts, uint start, uint end) {
    if (tree.n_nodes >= MAX_NODES) return -1;
    int node_id = (int)tree.n_nodes;
    tree.n_nodes++;

    KdNode* node = &tree.nodes[node_id];
    node.start = start;
    node.end = end;
    node.left = -1;
    node.right = -1;
    node.split_dim = 0;
    node.split_val = 0.0f;

    uint d_cnt = tree.dims;
    uint first_pt = tree.indices[start];
    for (uint d = 0; d < d_cnt; d++) {
        float v = coord_at(pts, d_cnt, first_pt, d);
        node.bbox_min[d] = v;
        node.bbox_max[d] = v;
    }
    for (uint i = start + 1; i < end; i++) {
        uint p = tree.indices[i];
        for (uint d = 0; d < d_cnt; d++) {
            float v = coord_at(pts, d_cnt, p, d);
            if (v < node.bbox_min[d]) node.bbox_min[d] = v;
            if (v > node.bbox_max[d]) node.bbox_max[d] = v;
        }
    }

    uint count = end - start;
    if (count <= LEAF_SIZE || tree.n_nodes + 2 >= MAX_NODES) {
        return node_id;
    }

    // Choose split dimension with widest bounding-box spread
    uint best_dim = 0;
    float best_span = node.bbox_max[0] - node.bbox_min[0];
    for (uint d = 1; d < d_cnt; d++) {
        float span = node.bbox_max[d] - node.bbox_min[d];
        if (span > best_span) {
            best_span = span;
            best_dim = d;
        }
    }
    if (best_span <= 1e-12f) {
        return node_id;
    }

    uint mid = start + count / 2;
    nth_element(tree, pts, start, end - 1, mid, best_dim);
    node.split_dim = best_dim;
    node.split_val = coord_at(pts, d_cnt, tree.indices[mid], best_dim);

    node.left = build_node(tree, pts, start, mid);
    node.right = build_node(tree, pts, mid, end);
    return node_id;
}

fn void kdtree_build(KdTree* tree, float* pts, uint n_points, uint dims) {
    tree.n_points = n_points;
    tree.dims = dims;
    tree.n_nodes = 0;
    for (uint i = 0; i < n_points; i++) {
        tree.indices[i] = i;
    }
    build_node(tree, pts, 0, n_points);
}

fn float box_dist_sq(KdNode* node, float* q, uint dims) @inline {
    float s = 0.0f;
    for (uint d = 0; d < dims; d++) {
        float v = q[d];
        if (v < node.bbox_min[d]) {
            float diff = node.bbox_min[d] - v;
            s += diff * diff;
        } else if (v > node.bbox_max[d]) {
            float diff = v - node.bbox_max[d];
            s += diff * diff;
        }
    }
    return s;
}

fn float point_dist_sq(float* a, float* b, uint dims) @inline {
    float s = 0.0f;
    for (uint d = 0; d < dims; d++) {
        float diff = a[d] - b[d];
        s += diff * diff;
    }
    return s;
}

/// Iterative branch-and-bound KD-tree range query collecting all indices within eps_sq.
fn uint kdtree_query_radius(KdTree* tree, float* pts, uint query_idx, float eps_sq, uint* out_buf, uint max_out) {
    if (tree.n_nodes == 0) return 0;
    float* q = &pts[query_idx * tree.dims];
    uint dims = tree.dims;

    int[64] stack;
    uint sp = 0;
    stack[sp++] = 0;

    uint count = 0;
    while (sp > 0) {
        int nid = stack[--sp];
        KdNode* node = &tree.nodes[nid];
        if (box_dist_sq(node, q, dims) > eps_sq) continue;

        if (node.left < 0 && node.right < 0) {
            for (uint i = node.start; i < node.end; i++) {
                uint pid = tree.indices[i];
                if (point_dist_sq(&pts[pid * dims], q, dims) <= eps_sq) {
                    if (count < max_out) {
                        out_buf[count++] = pid;
                    }
                }
            }
        } else {
            // Visit closer child last (so it pops first)
            float diff = q[node.split_dim] - node.split_val;
            if (diff <= 0.0f) {
                if (node.right >= 0) stack[sp++] = node.right;
                if (node.left >= 0) stack[sp++] = node.left;
            } else {
                if (node.left >= 0) stack[sp++] = node.left;
                if (node.right >= 0) stack[sp++] = node.right;
            }
        }
    }
    return count;
}
