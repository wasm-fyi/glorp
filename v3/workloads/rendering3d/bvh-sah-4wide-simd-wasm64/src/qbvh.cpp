#include "qbvh.hpp"
#include "glorp_shim.h"

namespace {

struct BinNode {
    AABB bounds;
    uint32_t left;
    uint32_t right;
    uint32_t first;
    uint32_t count; // > 0 means leaf
};

struct PrimInfo {
    AABB bounds;
    Vec3 centroid;
};

constexpr int NUM_BINS = 12;

struct SahBin {
    AABB bounds;
    uint32_t count;
};

static inline void swap_u32(uint32_t& a, uint32_t& b) {
    uint32_t t = a; a = b; b = t;
}

uint32_t build_binary_recursive(
    BinNode* nodes,
    uint32_t& node_cnt,
    uint32_t* tri_indices,
    const PrimInfo* prims,
    uint32_t first,
    uint32_t count,
    uint32_t depth
) {
    uint32_t idx = node_cnt++;
    AABB bounds = AABB::empty();
    AABB cbounds = AABB::empty();
    for (uint32_t i = 0; i < count; i++) {
        uint32_t p = tri_indices[first + i];
        bounds.expand(prims[p].bounds);
        cbounds.expand(prims[p].centroid);
    }
    nodes[idx].bounds = bounds;
    nodes[idx].left = 0;
    nodes[idx].right = 0;
    nodes[idx].first = first;

    if (count <= 4) {
        nodes[idx].count = count;
        return idx;
    }

    float parent_area = bounds.surface_area();
    if (parent_area < 1e-10f || depth >= 56) {
        if (count <= 16) {
            nodes[idx].count = count;
            return idx;
        }
        uint32_t mid = count / 2;
        nodes[idx].count = 0;
        nodes[idx].left = build_binary_recursive(nodes, node_cnt, tri_indices, prims, first, mid, depth + 1);
        nodes[idx].right = build_binary_recursive(nodes, node_cnt, tri_indices, prims, first + mid, count - mid, depth + 1);
        return idx;
    }

    float best_cost = 1e30f;
    int best_axis = -1;
    int best_split = -1;

    for (int axis = 0; axis < 3; axis++) {
        float cmin = (axis == 0) ? cbounds.bmin.x : (axis == 1 ? cbounds.bmin.y : cbounds.bmin.z);
        float cmax = (axis == 0) ? cbounds.bmax.x : (axis == 1 ? cbounds.bmax.y : cbounds.bmax.z);
        float extent = cmax - cmin;
        if (extent < 1e-6f) continue;

        SahBin bins[NUM_BINS];
        for (int b = 0; b < NUM_BINS; b++) {
            bins[b].bounds = AABB::empty();
            bins[b].count = 0;
        }

        float scale = (float)NUM_BINS / extent;
        for (uint32_t i = 0; i < count; i++) {
            uint32_t p = tri_indices[first + i];
            float c = (axis == 0) ? prims[p].centroid.x : (axis == 1 ? prims[p].centroid.y : prims[p].centroid.z);
            int b = (int)((c - cmin) * scale);
            if (b < 0) b = 0;
            if (b >= NUM_BINS) b = NUM_BINS - 1;
            bins[b].count++;
            bins[b].bounds.expand(prims[p].bounds);
        }

        float left_area[NUM_BINS - 1];
        uint32_t left_count[NUM_BINS - 1];
        AABB acc_l = AABB::empty();
        uint32_t cnt_l = 0;
        for (int b = 0; b < NUM_BINS - 1; b++) {
            acc_l.expand(bins[b].bounds);
            cnt_l += bins[b].count;
            left_area[b] = acc_l.surface_area();
            left_count[b] = cnt_l;
        }

        AABB acc_r = AABB::empty();
        uint32_t cnt_r = 0;
        for (int b = NUM_BINS - 1; b >= 1; b--) {
            acc_r.expand(bins[b].bounds);
            cnt_r += bins[b].count;
            float r_area = acc_r.surface_area();
            uint32_t lc = left_count[b - 1];
            if (lc == 0 || cnt_r == 0) continue;
            float cost = 1.0f + (left_area[b - 1] * (float)lc + r_area * (float)cnt_r) / parent_area;
            if (cost < best_cost) {
                best_cost = cost;
                best_axis = axis;
                best_split = b;
            }
        }
    }

    if (best_axis < 0) {
        if (count <= 16) {
            nodes[idx].count = count;
            return idx;
        }
        uint32_t mid = count / 2;
        nodes[idx].count = 0;
        nodes[idx].left = build_binary_recursive(nodes, node_cnt, tri_indices, prims, first, mid, depth + 1);
        nodes[idx].right = build_binary_recursive(nodes, node_cnt, tri_indices, prims, first + mid, count - mid, depth + 1);
        return idx;
    }

    float cmin = (best_axis == 0) ? cbounds.bmin.x : (best_axis == 1 ? cbounds.bmin.y : cbounds.bmin.z);
    float cmax = (best_axis == 0) ? cbounds.bmax.x : (best_axis == 1 ? cbounds.bmax.y : cbounds.bmax.z);
    float scale = (float)NUM_BINS / (cmax - cmin);

    uint32_t i = first;
    uint32_t j = first + count;
    while (i < j) {
        uint32_t p = tri_indices[i];
        float c = (best_axis == 0) ? prims[p].centroid.x : (best_axis == 1 ? prims[p].centroid.y : prims[p].centroid.z);
        int b = (int)((c - cmin) * scale);
        if (b < 0) b = 0;
        if (b >= NUM_BINS) b = NUM_BINS - 1;
        if (b < best_split) {
            i++;
        } else {
            j--;
            swap_u32(tri_indices[i], tri_indices[j]);
        }
    }

    uint32_t left_cnt = i - first;
    if (left_cnt == 0 || left_cnt == count) {
        left_cnt = count / 2;
    }

    nodes[idx].count = 0;
    nodes[idx].left = build_binary_recursive(nodes, node_cnt, tri_indices, prims, first, left_cnt, depth + 1);
    nodes[idx].right = build_binary_recursive(nodes, node_cnt, tri_indices, prims, first + left_cnt, count - left_cnt, depth + 1);
    return idx;
}

static inline int32_t encode_leaf(uint32_t first, uint32_t count) {
    uint32_t enc = (first << 4) | ((count - 1) & 0xFu);
    return -((int32_t)enc + 2);
}

uint32_t flatten_to_qbvh(
    const BinNode* bin_nodes,
    QBVHNode* qnodes,
    uint32_t& qnode_cnt,
    uint32_t bin_idx
) {
    uint32_t qidx = qnode_cnt++;
    QBVHNode& qn = qnodes[qidx];

    uint32_t child_bin[4];
    int n_children = 0;

    const BinNode& root = bin_nodes[bin_idx];
    if (root.count > 0) {
        child_bin[n_children++] = bin_idx;
    } else {
        child_bin[n_children++] = root.left;
        child_bin[n_children++] = root.right;

        // Expand internal children with largest surface area up to 4-way fanout
        while (n_children < 4) {
            int best_slot = -1;
            float best_area = -1.0f;
            for (int k = 0; k < n_children; k++) {
                const BinNode& cn = bin_nodes[child_bin[k]];
                if (cn.count == 0) {
                    float a = cn.bounds.surface_area();
                    if (a > best_area) {
                        best_area = a;
                        best_slot = k;
                    }
                }
            }
            if (best_slot < 0) break;
            uint32_t expand_idx = child_bin[best_slot];
            child_bin[best_slot] = bin_nodes[expand_idx].left;
            child_bin[n_children++] = bin_nodes[expand_idx].right;
        }
    }

    for (int k = 0; k < 4; k++) {
        if (k < n_children) {
            const BinNode& cn = bin_nodes[child_bin[k]];
            qn.bminx[k] = cn.bounds.bmin.x;
            qn.bminy[k] = cn.bounds.bmin.y;
            qn.bminz[k] = cn.bounds.bmin.z;
            qn.bmaxx[k] = cn.bounds.bmax.x;
            qn.bmaxy[k] = cn.bounds.bmax.y;
            qn.bmaxz[k] = cn.bounds.bmax.z;
            if (cn.count > 0) {
                qn.children[k] = encode_leaf(cn.first, cn.count);
            } else {
                // Allocate child index recursively after filling current node
                qn.children[k] = (int32_t)child_bin[k]; // temporary bin index
            }
        } else {
            qn.bminx[k] = 1e30f;
            qn.bminy[k] = 1e30f;
            qn.bminz[k] = 1e30f;
            qn.bmaxx[k] = -1e30f;
            qn.bmaxy[k] = -1e30f;
            qn.bmaxz[k] = -1e30f;
            qn.children[k] = -1;
        }
    }

    // Recurse on internal slots
    for (int k = 0; k < n_children; k++) {
        if (qnodes[qidx].children[k] >= 0) {
            uint32_t b_child = (uint32_t)qnodes[qidx].children[k];
            uint32_t q_child = flatten_to_qbvh(bin_nodes, qnodes, qnode_cnt, b_child);
            qnodes[qidx].children[k] = (int32_t)q_child;
        }
    }

    return qidx;
}

float compute_binary_sah(const BinNode* nodes, uint32_t idx, float inv_root_area) {
    const BinNode& n = nodes[idx];
    float area = n.bounds.surface_area() * inv_root_area;
    if (n.count > 0) {
        return area * (float)n.count;
    }
    return area * 1.0f + compute_binary_sah(nodes, n.left, inv_root_area) + compute_binary_sah(nodes, n.right, inv_root_area);
}

float compute_quad_sah(const QBVHNode* qnodes, uint32_t idx, float root_area, float node_area) {
    const QBVHNode& q = qnodes[idx];
    float cost = (node_area / root_area) * 1.0f;
    for (int k = 0; k < 4; k++) {
        int32_t c = q.children[k];
        if (c == -1) continue;
        float dx = fmaxf_safe(0.0f, q.bmaxx[k] - q.bminx[k]);
        float dy = fmaxf_safe(0.0f, q.bmaxy[k] - q.bminy[k]);
        float dz = fmaxf_safe(0.0f, q.bmaxz[k] - q.bminz[k]);
        float carea = 2.0f * (dx * dy + dy * dz + dz * dx);
        if (c < -1) {
            uint32_t enc = (uint32_t)(-(c + 2));
            uint32_t cnt = (enc & 0xFu) + 1;
            cost += (carea / root_area) * (float)cnt;
        } else {
            cost += compute_quad_sah(qnodes, (uint32_t)c, root_area, carea);
        }
    }
    return cost;
}

} // namespace

QBVH build_qbvh_sah(const Scene& scene) {
    uint32_t n = scene.tri_count;
    uint32_t* tri_indices = (uint32_t*)glorp_malloc(sizeof(uint32_t) * n);
    PrimInfo* prims = (PrimInfo*)glorp_malloc(sizeof(PrimInfo) * n);

    for (uint32_t i = 0; i < n; i++) {
        tri_indices[i] = i;
        const Triangle& t = scene.tris[i];
        AABB b = AABB::empty();
        b.expand(t.v0);
        b.expand(t.v0 + t.e1);
        b.expand(t.v0 + t.e2);
        prims[i].bounds = b;
        prims[i].centroid = (t.v0 + (t.v0 + t.e1) + (t.v0 + t.e2)) * (1.0f / 3.0f);
    }

    BinNode* bin_nodes = (BinNode*)glorp_malloc(sizeof(BinNode) * (2 * n + 4));
    uint32_t bin_cnt = 0;
    build_binary_recursive(bin_nodes, bin_cnt, tri_indices, prims, 0, n, 0);

    QBVHNode* qnodes = (QBVHNode*)glorp_malloc(sizeof(QBVHNode) * (bin_cnt + 4));
    uint32_t qnode_cnt = 0;
    flatten_to_qbvh(bin_nodes, qnodes, qnode_cnt, 0);

    float root_area = fmaxf_safe(1e-6f, bin_nodes[0].bounds.surface_area());
    float bin_sah = compute_binary_sah(bin_nodes, 0, 1.0f / root_area);
    float quad_sah = compute_quad_sah(qnodes, 0, root_area, root_area);

    glorp_free(bin_nodes);
    glorp_free(prims);

    return QBVH{qnodes, qnode_cnt, tri_indices, n, bin_sah, quad_sah};
}
