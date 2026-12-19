#include "bvh2_builder.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace bvh8 {

static constexpr uint32_t SAH_BINS = 16;
static constexpr uint32_t MAX_LEAF_PRIMS = 3; // CWBVH leaf target (up to 3 tris per leaf slot)

struct PrimInfo {
    AABB bounds;
    Vec3 centroid;
};

struct SahBin {
    AABB bounds;
    uint32_t count;
};

struct BuildCtx {
    const PrimInfo* prims;
    uint32_t* indices;
    BVH2Node* nodes;
    uint32_t node_count;
};

static uint32_t build_recursive(BuildCtx& ctx, uint32_t first, uint32_t count) {
    uint32_t node_idx = ctx.node_count++;
    BVH2Node& node = ctx.nodes[node_idx];

    AABB geom_bounds;
    AABB cent_bounds;
    geom_bounds.reset();
    cent_bounds.reset();
    for (uint32_t i = 0; i < count; ++i) {
        const PrimInfo& pi = ctx.prims[ctx.indices[first + i]];
        geom_bounds.grow(pi.bounds);
        cent_bounds.grow(pi.centroid);
    }
    node.bounds = geom_bounds;

    if (count <= MAX_LEAF_PRIMS) {
        node.left = 0;
        node.right = 0;
        node.first_prim = first;
        node.prim_count = count;
        return node_idx;
    }

    Vec3 cext = cent_bounds.extent();
    float parent_area = geom_bounds.half_area();
    if (parent_area < 1e-12f || (cext.x < 1e-7f && cext.y < 1e-7f && cext.z < 1e-7f)) {
        node.left = 0;
        node.right = 0;
        node.first_prim = first;
        node.prim_count = count;
        return node_idx;
    }

    float best_cost = 1e30f;
    int best_axis = -1;
    uint32_t best_split = 0;

    for (int axis = 0; axis < 3; ++axis) {
        float ext = cext[axis];
        if (ext < 1e-7f) continue;

        SahBin bins[SAH_BINS];
        for (uint32_t b = 0; b < SAH_BINS; ++b) {
            bins[b].bounds.reset();
            bins[b].count = 0;
        }

        float scale = (float)SAH_BINS / ext;
        float cmin = cent_bounds.lo[axis];
        for (uint32_t i = 0; i < count; ++i) {
            const PrimInfo& pi = ctx.prims[ctx.indices[first + i]];
            int b = (int)((pi.centroid[axis] - cmin) * scale);
            if (b < 0) b = 0;
            if (b >= (int)SAH_BINS) b = (int)SAH_BINS - 1;
            bins[b].count++;
            bins[b].bounds.grow(pi.bounds);
        }

        AABB left_box[SAH_BINS - 1];
        uint32_t left_cnt[SAH_BINS - 1];
        AABB acc;
        acc.reset();
        uint32_t cnt = 0;
        for (uint32_t b = 0; b < SAH_BINS - 1; ++b) {
            acc.grow(bins[b].bounds);
            cnt += bins[b].count;
            left_box[b] = acc;
            left_cnt[b] = cnt;
        }

        acc.reset();
        cnt = 0;
        for (int b = (int)SAH_BINS - 1; b >= 1; --b) {
            acc.grow(bins[b].bounds);
            cnt += bins[b].count;
            uint32_t lc = left_cnt[b - 1];
            uint32_t rc = cnt;
            if (lc == 0 || rc == 0) continue;
            float cost = left_box[b - 1].half_area() * (float)lc + acc.half_area() * (float)rc;
            if (cost < best_cost) {
                best_cost = cost;
                best_axis = axis;
                best_split = (uint32_t)b;
            }
        }
    }

    uint32_t mid = first + count / 2;
    if (best_axis >= 0) {
        float cmin = cent_bounds.lo[best_axis];
        float scale = (float)SAH_BINS / cext[best_axis];
        uint32_t i = first;
        uint32_t j = first + count - 1;
        while (i <= j) {
            int b = (int)((ctx.prims[ctx.indices[i]].centroid[best_axis] - cmin) * scale);
            if (b < 0) b = 0;
            if (b >= (int)SAH_BINS) b = (int)SAH_BINS - 1;
            if ((uint32_t)b < best_split) {
                i++;
            } else {
                uint32_t tmp = ctx.indices[i];
                ctx.indices[i] = ctx.indices[j];
                ctx.indices[j] = tmp;
                if (j == 0) break;
                j--;
            }
        }
        mid = i;
        if (mid == first || mid == first + count) {
            mid = first + count / 2;
        }
    }

    uint32_t left_idx = build_recursive(ctx, first, mid - first);
    uint32_t right_idx = build_recursive(ctx, mid, first + count - mid);
    ctx.nodes[node_idx].left = left_idx;
    ctx.nodes[node_idx].right = right_idx;
    ctx.nodes[node_idx].first_prim = 0;
    ctx.nodes[node_idx].prim_count = 0;
    return node_idx;
}

void build_sah_bvh2(const Scene& scene, BVH2* out) {
    memset(out, 0, sizeof(BVH2));
    uint32_t n = scene.tri_count;
    out->prim_count = n;
    out->prim_indices = (uint32_t*)glorp_malloc(n * sizeof(uint32_t));
    out->nodes = (BVH2Node*)glorp_malloc((2 * n + 4) * sizeof(BVH2Node));

    PrimInfo* prims = (PrimInfo*)glorp_malloc(n * sizeof(PrimInfo));
    for (uint32_t i = 0; i < n; ++i) {
        out->prim_indices[i] = i;
        const Triangle& t = scene.tris[i];
        prims[i].bounds.reset();
        prims[i].bounds.grow(t.v0);
        prims[i].bounds.grow(t.v1);
        prims[i].bounds.grow(t.v2);
        prims[i].centroid = (t.v0 + t.v1 + t.v2) * (1.0f / 3.0f);
    }

    BuildCtx ctx{prims, out->prim_indices, out->nodes, 0};
    build_recursive(ctx, 0, n);
    out->node_count = ctx.node_count;
}

// Ylitie, Karras, Laine (HPG 2017) Section 2.2: Optimal 8-wide collapsing via DP
void compute_cwbvh_dp_costs(BVH2* bvh2) {
    uint32_t n = bvh2->node_count;
    bvh2->dp_cost = (float*)glorp_malloc(n * 8 * sizeof(float));
    bvh2->dp_decision = (uint8_t*)glorp_malloc(n * 8 * sizeof(uint8_t));

    // Traversal vs primitive intersection cost constants for 8-wide SIMD BVH
    const float c_node = 1.0f;
    const float c_prim = 0.35f;

    // Subtree primitive counts (bottom-up because nodes are built pre-order: children have index > parent)
    uint32_t* sub_prims = (uint32_t*)glorp_malloc(n * sizeof(uint32_t));

    for (int idx = (int)n - 1; idx >= 0; --idx) {
        const BVH2Node& node = bvh2->nodes[idx];
        float area = fmax_safe(node.bounds.half_area(), 1e-8f);
        float* C = &bvh2->dp_cost[idx * 8];
        uint8_t* D = &bvh2->dp_decision[idx * 8];

        if (node.prim_count > 0) {
            sub_prims[idx] = node.prim_count;
            float leaf_cost = area * (float)node.prim_count * c_prim;
            for (int i = 0; i < 8; ++i) {
                C[i] = leaf_cost;
                D[i] = 0; // leaf
            }
            continue;
        }

        uint32_t L = node.left;
        uint32_t R = node.right;
        sub_prims[idx] = sub_prims[L] + sub_prims[R];

        const float* CL = &bvh2->dp_cost[L * 8];
        const float* CR = &bvh2->dp_cost[R * 8];

        // First compute C_distribute(idx, i) for i = 2..8
        for (int i = 2; i <= 8; ++i) {
            float best = 1e30f;
            uint8_t best_k = 1;
            for (int k = 1; k < i; ++k) {
                float cand = CL[k - 1] + CR[(i - k) - 1];
                if (cand < best) {
                    best = cand;
                    best_k = (uint8_t)k;
                }
            }
            C[i - 1] = best;
            D[i - 1] = (uint8_t)(10u + best_k); // distribute k left, i-k right
        }

        // Now compute C(idx, 1): either make a leaf (if <= 3 prims) or emit an 8-wide internal node
        float internal_cost = area * c_node + C[7]; // C(idx, 8)
        float leaf_cost = (sub_prims[idx] <= MAX_LEAF_PRIMS)
            ? (area * (float)sub_prims[idx] * c_prim)
            : 1e30f;

        if (leaf_cost <= internal_cost) {
            C[0] = leaf_cost;
            D[0] = 0; // collapse into single leaf
        } else {
            C[0] = internal_cost;
            D[0] = 1; // emit BVH8 internal node
        }

        // Ensure monotonicity: distributing into i slots can never be worse than using fewer slots
        for (int i = 2; i <= 8; ++i) {
            if (C[i - 2] < C[i - 1]) {
                C[i - 1] = C[i - 2];
                D[i - 1] = D[i - 2];
            }
        }
    }
}

} // namespace bvh8
