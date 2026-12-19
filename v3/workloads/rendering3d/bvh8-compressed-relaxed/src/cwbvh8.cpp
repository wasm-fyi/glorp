#include "cwbvh8.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace bvh8 {

static inline uint32_t float_to_bits(float f) {
    uint32_t u;
    memcpy(&u, &f, 4);
    return u;
}

static inline float exp_byte_to_scale(uint8_t e) {
    uint32_t bits = (uint32_t)e << 23;
    float f;
    memcpy(&f, &bits, 4);
    return f;
}

static uint8_t compute_quant_exp(float extent) {
    // We need 255 * 2^(e - 127) >= extent, so 2^(e - 127) >= extent / 255
    float step = extent * (1.0f / 255.0f);
    if (step <= 1e-18f) {
        return 100; // tiny non-zero scale 2^-27
    }
    uint32_t bits = float_to_bits(step);
    uint32_t exp_field = (bits >> 23) & 0xFFu;
    uint32_t mantissa = bits & 0x7FFFFFu;
    if (mantissa != 0 && exp_field < 254u) {
        exp_field += 1u; // ceil to next power of 2
    }
    if (exp_field < 20u) exp_field = 20u;
    if (exp_field > 240u) exp_field = 240u;
    return (uint8_t)exp_field;
}

static uint8_t quantize_lo(float v, float origin, float inv_scale) {
    float q = floorf((v - origin) * inv_scale);
    if (q <= 0.0f) return 0;
    if (q >= 255.0f) return 255;
    return (uint8_t)(int)q;
}

static uint8_t quantize_hi(float v, float origin, float inv_scale) {
    float q = ceilf((v - origin) * inv_scale);
    if (q <= 0.0f) return 0;
    if (q >= 255.0f) return 255;
    return (uint8_t)(int)q;
}

struct CollapseChild {
    uint32_t bvh2_node;
    bool is_leaf;
};

static void collect_children(const BVH2& bvh2, uint32_t node_idx, int slots,
                             CollapseChild* out_list, int* out_count) {
    const BVH2Node& node = bvh2.nodes[node_idx];
    uint8_t dec = bvh2.dp_decision[node_idx * 8 + (slots - 1)];

    if (node.prim_count > 0 || dec == 0) {
        out_list[(*out_count)++] = {node_idx, true};
        return;
    }
    if (slots == 1 || dec == 1) {
        out_list[(*out_count)++] = {node_idx, false};
        return;
    }

    int k = (int)dec - 10;
    if (k < 1) k = 1;
    if (k >= slots) k = slots - 1;
    collect_children(bvh2, node.left, k, out_list, out_count);
    collect_children(bvh2, node.right, slots - k, out_list, out_count);
}

static void gather_subtree_prims(const BVH2& bvh2, uint32_t node_idx,
                                 uint32_t* out_tris, uint32_t* out_cnt, uint32_t max_cnt) {
    const BVH2Node& node = bvh2.nodes[node_idx];
    if (node.prim_count > 0) {
        for (uint32_t i = 0; i < node.prim_count && *out_cnt < max_cnt; ++i) {
            out_tris[(*out_cnt)++] = bvh2.prim_indices[node.first_prim + i];
        }
        return;
    }
    gather_subtree_prims(bvh2, node.left, out_tris, out_cnt, max_cnt);
    gather_subtree_prims(bvh2, node.right, out_tris, out_cnt, max_cnt);
}

// Assign up to 8 children into 8 octant slots to optimize ray-octant traversal order
static void assign_octant_slots(const BVH2& bvh2, const AABB& parent_box,
                                const CollapseChild* children, int child_count,
                                int slot_to_child[8]) {
    for (int s = 0; s < 8; ++s) slot_to_child[s] = -1;
    Vec3 pcent = parent_box.centroid();

    float cost[8][8];
    for (int c = 0; c < child_count; ++c) {
        Vec3 diff = bvh2.nodes[children[c].bvh2_node].bounds.centroid() - pcent;
        for (int s = 0; s < 8; ++s) {
            Vec3 oct_dir(
                (s & 1) ? -1.0f : 1.0f,
                (s & 2) ? -1.0f : 1.0f,
                (s & 4) ? -1.0f : 1.0f
            );
            // Higher alignment (diff in octant direction) => lower cost
            cost[c][s] = -dot(diff, oct_dir);
        }
    }

    // Greedy optimal assignment + 2-opt swap refinement (exact for small N <= 8)
    bool used_child[8] = {};
    bool used_slot[8] = {};
    for (int step = 0; step < child_count; ++step) {
        float best = 1e30f;
        int bc = -1, bs = -1;
        for (int c = 0; c < child_count; ++c) {
            if (used_child[c]) continue;
            for (int s = 0; s < 8; ++s) {
                if (used_slot[s]) continue;
                if (cost[c][s] < best) {
                    best = cost[c][s];
                    bc = c;
                    bs = s;
                }
            }
        }
        if (bc >= 0 && bs >= 0) {
            used_child[bc] = true;
            used_slot[bs] = true;
            slot_to_child[bs] = bc;
        }
    }

    // Pairwise 2-opt improvement passes
    for (int pass = 0; pass < 4; ++pass) {
        bool improved = false;
        for (int s1 = 0; s1 < 8; ++s1) {
            for (int s2 = s1 + 1; s2 < 8; ++s2) {
                int c1 = slot_to_child[s1];
                int c2 = slot_to_child[s2];
                if (c1 < 0 && c2 < 0) continue;
                float cur = (c1 >= 0 ? cost[c1][s1] : 0.0f) + (c2 >= 0 ? cost[c2][s2] : 0.0f);
                float swp = (c1 >= 0 ? cost[c1][s2] : 0.0f) + (c2 >= 0 ? cost[c2][s1] : 0.0f);
                if (swp + 1e-6f < cur) {
                    slot_to_child[s1] = c2;
                    slot_to_child[s2] = c1;
                    improved = true;
                }
            }
        }
        if (!improved) break;
    }
}

static uint32_t alloc_nodes(CWBVH8* out, uint32_t count) {
    if (out->node_count + count > out->node_cap) {
        while (out->node_count + count > out->node_cap) {
            out->node_cap = out->node_cap ? out->node_cap * 2 : 256;
        }
        out->nodes = (CompressedBVH8Node*)glorp_realloc(out->nodes, out->node_cap * sizeof(CompressedBVH8Node));
    }
    uint32_t base = out->node_count;
    out->node_count += count;
    memset(&out->nodes[base], 0, count * sizeof(CompressedBVH8Node));
    return base;
}

static uint32_t alloc_packets(CWBVH8* out, uint32_t count) {
    if (out->packet_count + count > out->packet_cap) {
        while (out->packet_count + count > out->packet_cap) {
            out->packet_cap = out->packet_cap ? out->packet_cap * 2 : 256;
        }
        out->packets = (TriPacket4*)glorp_realloc(out->packets, out->packet_cap * sizeof(TriPacket4));
    }
    uint32_t base = out->packet_count;
    out->packet_count += count;
    return base;
}

static void pack_tri_packet(const Scene& scene, const uint32_t* tris, uint32_t cnt, TriPacket4* dst) {
    dst->count = cnt;
    dst->pad[0] = dst->pad[1] = dst->pad[2] = 0;
    for (uint32_t i = 0; i < 4; ++i) {
        if (i < cnt) {
            const Triangle& t = scene.tris[tris[i]];
            dst->v0x[i] = t.v0.x; dst->v0y[i] = t.v0.y; dst->v0z[i] = t.v0.z;
            Vec3 e1 = t.v1 - t.v0;
            Vec3 e2 = t.v2 - t.v0;
            dst->e1x[i] = e1.x; dst->e1y[i] = e1.y; dst->e1z[i] = e1.z;
            dst->e2x[i] = e2.x; dst->e2y[i] = e2.y; dst->e2z[i] = e2.z;
            dst->tri_id[i] = tris[i];
        } else {
            // Degenerate zero-area triangle that never hits
            dst->v0x[i] = 0.0f; dst->v0y[i] = 0.0f; dst->v0z[i] = 0.0f;
            dst->e1x[i] = 0.0f; dst->e1y[i] = 0.0f; dst->e1z[i] = 0.0f;
            dst->e2x[i] = 0.0f; dst->e2y[i] = 0.0f; dst->e2z[i] = 0.0f;
            dst->tri_id[i] = 0xFFFFFFFFu;
        }
    }
}

static void emit_cwbvh8_node(const Scene& scene, const BVH2& bvh2, CWBVH8* out,
                             uint32_t dst_idx, uint32_t bvh2_idx, uint32_t depth) {
    if (depth > out->stats.max_depth) out->stats.max_depth = depth;

    const BVH2Node& root = bvh2.nodes[bvh2_idx];
    CollapseChild children[8];
    int child_count = 0;

    if (root.prim_count > 0 || bvh2.dp_decision[bvh2_idx * 8] == 0) {
        children[child_count++] = {bvh2_idx, true};
    } else {
        collect_children(bvh2, bvh2_idx, 8, children, &child_count);
    }

    int slot_to_child[8];
    assign_octant_slots(bvh2, root.bounds, children, child_count, slot_to_child);

    // Count internal vs leaf children to allocate contiguous child blocks
    uint32_t internal_cnt = 0;
    uint32_t leaf_cnt = 0;
    for (int s = 0; s < 8; ++s) {
        int c = slot_to_child[s];
        if (c < 0) continue;
        if (children[c].is_leaf) leaf_cnt++;
        else internal_cnt++;
    }

    uint32_t child_base = internal_cnt ? alloc_nodes(out, internal_cnt) : 0;
    uint32_t tri_base = leaf_cnt ? alloc_packets(out, leaf_cnt) : 0;

    // Quantization origin and exponents for this node
    Vec3 p = root.bounds.lo;
    Vec3 ext = root.bounds.extent();
    uint8_t ex = compute_quant_exp(ext.x);
    uint8_t ey = compute_quant_exp(ext.y);
    uint8_t ez = compute_quant_exp(ext.z);
    float inv_sx = 1.0f / exp_byte_to_scale(ex);
    float inv_sy = 1.0f / exp_byte_to_scale(ey);
    float inv_sz = 1.0f / exp_byte_to_scale(ez);

    // Populate node fields (note: re-index out->nodes[dst_idx] after alloc_nodes!)
    CompressedBVH8Node& dst = out->nodes[dst_idx];
    dst.px = p.x; dst.py = p.y; dst.pz = p.z;
    dst.ex = ex;  dst.ey = ey;  dst.ez = ez;
    dst.imask = 0;
    dst.child_base = child_base;
    dst.tri_base = tri_base;

    uint32_t int_ofs = 0;
    uint32_t pkt_ofs = 0;

    // Defer recursion until after populating `dst` because recursion may realloc `out->nodes`
    uint32_t rec_dst[8];
    uint32_t rec_src[8];
    int rec_cnt = 0;

    for (int s = 0; s < 8; ++s) {
        int c = slot_to_child[s];
        if (c < 0) {
            dst.meta[s] = 0;
            // Inverted empty quantized bounds so ray slab test always rejects
            dst.qlox[s] = 255; dst.qloy[s] = 255; dst.qloz[s] = 255;
            dst.qhix[s] = 0;   dst.qhiy[s] = 0;   dst.qhiz[s] = 0;
            continue;
        }

        out->stats.occupied_slots++;
        const BVH2Node& cb = bvh2.nodes[children[c].bvh2_node];
        dst.qlox[s] = quantize_lo(cb.bounds.lo.x, p.x, inv_sx);
        dst.qloy[s] = quantize_lo(cb.bounds.lo.y, p.y, inv_sy);
        dst.qloz[s] = quantize_lo(cb.bounds.lo.z, p.z, inv_sz);
        dst.qhix[s] = quantize_hi(cb.bounds.hi.x, p.x, inv_sx);
        dst.qhiy[s] = quantize_hi(cb.bounds.hi.y, p.y, inv_sy);
        dst.qhiz[s] = quantize_hi(cb.bounds.hi.z, p.z, inv_sz);

        if (children[c].is_leaf) {
            uint32_t leaf_tris[4];
            uint32_t lcnt = 0;
            gather_subtree_prims(bvh2, children[c].bvh2_node, leaf_tris, &lcnt, 4);
            pack_tri_packet(scene, leaf_tris, lcnt, &out->packets[tri_base + pkt_ofs]);
            out->stats.total_leaf_tris += lcnt;
            dst.meta[s] = (uint8_t)(0x40u | pkt_ofs);
            pkt_ofs++;
        } else {
            dst.imask |= (uint8_t)(1u << s);
            dst.meta[s] = (uint8_t)(0x80u | int_ofs);
            rec_dst[rec_cnt] = child_base + int_ofs;
            rec_src[rec_cnt] = children[c].bvh2_node;
            rec_cnt++;
            int_ofs++;
        }
    }

    for (int i = 0; i < rec_cnt; ++i) {
        emit_cwbvh8_node(scene, bvh2, out, rec_dst[i], rec_src[i], depth + 1);
    }
}

void build_cwbvh8(const Scene& scene, const BVH2& bvh2, CWBVH8* out) {
    memset(out, 0, sizeof(CWBVH8));
    uint32_t root_idx = alloc_nodes(out, 1);
    emit_cwbvh8_node(scene, bvh2, out, root_idx, 0, 1);

    out->stats.node_count = out->node_count;
    out->stats.leaf_packet_count = out->packet_count;
    out->stats.avg_branching = out->node_count > 0
        ? (float)out->stats.occupied_slots / (float)out->node_count
        : 0.0f;
    out->stats.compressed_bytes = out->node_count * (uint32_t)sizeof(CompressedBVH8Node);
}

} // namespace bvh8
