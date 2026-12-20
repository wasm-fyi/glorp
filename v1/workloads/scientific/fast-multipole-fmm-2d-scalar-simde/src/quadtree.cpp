#include "quadtree.hpp"
#include "glorp_shim.h"
#include <string.h>
#include <math.h>

namespace fmm {

static constexpr double SQRT2 = 1.41421356237309504880;

void InteractionList::push(int32_t v) {
    if (count >= cap) {
        int32_t new_cap = (cap == 0) ? 16 : cap * 2;
        int32_t *next = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(new_cap) * sizeof(int32_t)));
        if (items && count > 0) {
            memcpy(next, items, static_cast<size_t>(count) * sizeof(int32_t));
        }
        items = next;
        cap = new_cap;
    }
    items[count++] = v;
}

static inline uint64_t split_by_1(uint32_t a) {
    uint64_t x = a;
    x = (x | (x << 16)) & 0x0000FFFF0000FFFFULL;
    x = (x | (x << 8))  & 0x00FF00FF00FF00FFULL;
    x = (x | (x << 4))  & 0x0F0F0F0F0F0F0F0FULL;
    x = (x | (x << 2))  & 0x3333333333333333ULL;
    x = (x | (x << 1))  & 0x5555555555555555ULL;
    return x;
}

uint64_t morton_encode_2d(double x, double y, double min_x, double min_y, double inv_span) {
    double nx = (x - min_x) * inv_span;
    double ny = (y - min_y) * inv_span;
    if (nx < 0.0) nx = 0.0;
    if (nx > 0.999999999) nx = 0.999999999;
    if (ny < 0.0) ny = 0.0;
    if (ny > 0.999999999) ny = 0.999999999;
    uint32_t ix = static_cast<uint32_t>(nx * 4294967295.0);
    uint32_t iy = static_cast<uint32_t>(ny * 4294967295.0);
    return split_by_1(ix) | (split_by_1(iy) << 1);
}

int32_t QuadTree::alloc_node(double cx, double cy, double hs, int32_t parent, int32_t level,
                             int32_t begin, int32_t count) {
    if (num_nodes >= max_nodes) {
        int32_t new_max = max_nodes * 2;
        QuadNode *next = static_cast<QuadNode *>(glorp_malloc(static_cast<size_t>(new_max) * sizeof(QuadNode)));
        memcpy(next, nodes, static_cast<size_t>(num_nodes) * sizeof(QuadNode));
        nodes = next;
        max_nodes = new_max;
    }
    int32_t idx = num_nodes++;
    QuadNode &nd = nodes[idx];
    nd.cx = cx;
    nd.cy = cy;
    nd.half_size = hs;
    nd.parent = parent;
    nd.children[0] = nd.children[1] = nd.children[2] = nd.children[3] = -1;
    nd.level = level;
    nd.p_begin = begin;
    nd.p_count = count;
    nd.is_leaf = true;
    memset(nd.M, 0, sizeof(nd.M));
    memset(nd.L, 0, sizeof(nd.L));
    nd.list1.init();
    nd.list2.init();
    nd.list3.init();
    nd.list4.init();
    if (level > max_level) max_level = level;
    return idx;
}

void QuadTree::subdivide(int32_t node_idx, Particle *particles, Particle *scratch) {
    int32_t p_begin = nodes[node_idx].p_begin;
    int32_t p_count = nodes[node_idx].p_count;
    int32_t level = nodes[node_idx].level;
    double cx = nodes[node_idx].cx;
    double cy = nodes[node_idx].cy;
    double hs = nodes[node_idx].half_size;

    if (p_count <= max_leaf_particles || level >= 11) {
        nodes[node_idx].is_leaf = true;
        return;
    }

    int32_t counts[4] = {0, 0, 0, 0};
    for (int32_t i = p_begin; i < p_begin + p_count; ++i) {
        int q = (particles[i].x >= cx ? 1 : 0) | (particles[i].y >= cy ? 2 : 0);
        counts[q]++;
    }

    // If all particles fall into a single quadrant at deep level, stop if box becomes tiny
    double child_hs = hs * 0.5;
    if (child_hs < 1e-12) {
        nodes[node_idx].is_leaf = true;
        return;
    }

    int32_t offsets[4];
    offsets[0] = p_begin;
    for (int q = 1; q < 4; ++q) {
        offsets[q] = offsets[q - 1] + counts[q - 1];
    }
    int32_t cursor[4] = {offsets[0], offsets[1], offsets[2], offsets[3]};

    for (int32_t i = p_begin; i < p_begin + p_count; ++i) {
        int q = (particles[i].x >= cx ? 1 : 0) | (particles[i].y >= cy ? 2 : 0);
        scratch[cursor[q]++] = particles[i];
    }
    memcpy(particles + p_begin, scratch + p_begin, static_cast<size_t>(p_count) * sizeof(Particle));

    nodes[node_idx].is_leaf = false;
    static constexpr double dx_sign[4] = {-1.0, 1.0, -1.0, 1.0};
    static constexpr double dy_sign[4] = {-1.0, -1.0, 1.0, 1.0};

    for (int q = 0; q < 4; ++q) {
        if (counts[q] > 0) {
            int32_t child_idx = alloc_node(
                cx + dx_sign[q] * child_hs,
                cy + dy_sign[q] * child_hs,
                child_hs,
                node_idx,
                level + 1,
                offsets[q],
                counts[q]
            );
            nodes[node_idx].children[q] = child_idx;
        }
    }

    // Recurse on children (re-fetch children IDs in case alloc_node reallocated nodes)
    int32_t ch[4];
    for (int q = 0; q < 4; ++q) ch[q] = nodes[node_idx].children[q];
    for (int q = 0; q < 4; ++q) {
        if (ch[q] >= 0) {
            subdivide(ch[q], particles, scratch);
        }
    }
}

void QuadTree::build(Particle *particles, int32_t n, int32_t leaf_cap, int32_t depth_cap) {
    (void)depth_cap;
    max_leaf_particles = leaf_cap;
    num_nodes = 0;
    max_nodes = 512;
    max_level = 0;
    num_leaves = 0;
    total_list1 = total_list2 = total_list3 = total_list4 = 0;

    nodes = static_cast<QuadNode *>(glorp_malloc(static_cast<size_t>(max_nodes) * sizeof(QuadNode)));
    Particle *scratch = static_cast<Particle *>(glorp_malloc(static_cast<size_t>(n) * sizeof(Particle)));

    // Compute square bounding box with small safety margin
    double min_x = particles[0].x, max_x = particles[0].x;
    double min_y = particles[0].y, max_y = particles[0].y;
    for (int32_t i = 1; i < n; ++i) {
        if (particles[i].x < min_x) min_x = particles[i].x;
        if (particles[i].x > max_x) max_x = particles[i].x;
        if (particles[i].y < min_y) min_y = particles[i].y;
        if (particles[i].y > max_y) max_y = particles[i].y;
    }
    double span_x = max_x - min_x;
    double span_y = max_y - min_y;
    double span = (span_x > span_y ? span_x : span_y) * 1.02 + 1e-6;
    double cx = 0.5 * (min_x + max_x);
    double cy = 0.5 * (min_y + max_y);
    double hs = 0.5 * span;
    double inv_span = 1.0 / span;

    for (int32_t i = 0; i < n; ++i) {
        particles[i].morton = morton_encode_2d(particles[i].x, particles[i].y, cx - hs, cy - hs, inv_span);
    }

    alloc_node(cx, cy, hs, -1, 0, 0, n);
    subdivide(0, particles, scratch);

    // Organize nodes by level for cache-friendly upward/downward sweeps
    for (int l = 0; l < 16; ++l) {
        level_counts[l] = 0;
        level_offsets[l] = 0;
    }
    for (int32_t i = 0; i < num_nodes; ++i) {
        level_counts[nodes[i].level]++;
        if (nodes[i].is_leaf) num_leaves++;
    }
    int32_t running = 0;
    for (int l = 0; l <= max_level; ++l) {
        level_offsets[l] = running;
        running += level_counts[l];
    }
    level_nodes = static_cast<int32_t *>(glorp_malloc(static_cast<size_t>(num_nodes) * sizeof(int32_t)));
    int32_t fill_pos[16];
    for (int l = 0; l <= max_level; ++l) fill_pos[l] = level_offsets[l];
    for (int32_t i = 0; i < num_nodes; ++i) {
        level_nodes[fill_pos[nodes[i].level]++] = i;
    }
}

void QuadTree::classify_pair(int32_t target_idx, int32_t source_idx) {
    QuadNode &A = nodes[target_idx];
    QuadNode &B = nodes[source_idx];

    if (target_idx == source_idx) {
        if (A.is_leaf) {
            A.list1.push(source_idx);
            total_list1++;
            return;
        }
        for (int i = 0; i < 4; ++i) {
            int32_t ci = A.children[i];
            if (ci < 0) continue;
            for (int j = 0; j < 4; ++j) {
                int32_t cj = A.children[j];
                if (cj < 0) continue;
                classify_pair(ci, cj);
            }
        }
        return;
    }

    double dx = A.cx - B.cx;
    double dy = A.cy - B.cy;
    double dist = sqrt(dx * dx + dy * dy);
    double rA = SQRT2 * A.half_size;
    double rB = SQRT2 * B.half_size;

    // Admissibility check for M2L (List 2):
    // Both expansions converge rapidly when (rA + rB) <= 0.72 * dist
    // (For same-level non-adjacent boxes, dist >= 4*hs and rA+rB = 2*sqrt(2)*hs = 0.7071*dist.)
    if (rA + rB <= 0.72 * dist) {
        A.list2.push(source_idx);
        total_list2++;
        return;
    }

    // Both leaves and not well-separated -> direct near-field P2P (List 1)
    if (A.is_leaf && B.is_leaf) {
        A.list1.push(source_idx);
        total_list1++;
        return;
    }

    // Target is leaf, source is internal
    if (A.is_leaf) {
        // Check M2P admissibility (List 3): source B is well-separated from all points in leaf A
        if (dist > rA + rB && rB <= 0.55 * (dist - rA)) {
            A.list3.push(source_idx);
            total_list3++;
            return;
        }
        for (int j = 0; j < 4; ++j) {
            int32_t cj = B.children[j];
            if (cj >= 0) classify_pair(target_idx, cj);
        }
        return;
    }

    // Source is leaf, target is internal
    if (B.is_leaf) {
        // Check P2L admissibility (List 4): leaf B is well-separated from local box A
        if (dist > rA + rB && rA <= 0.55 * (dist - rB)) {
            A.list4.push(source_idx);
            total_list4++;
            return;
        }
        for (int i = 0; i < 4; ++i) {
            int32_t ci = A.children[i];
            if (ci >= 0) classify_pair(ci, source_idx);
        }
        return;
    }

    // Both internal: subdivide the larger box to keep levels balanced
    if (A.half_size >= B.half_size) {
        for (int i = 0; i < 4; ++i) {
            int32_t ci = A.children[i];
            if (ci >= 0) classify_pair(ci, source_idx);
        }
    } else {
        for (int j = 0; j < 4; ++j) {
            int32_t cj = B.children[j];
            if (cj >= 0) classify_pair(target_idx, cj);
        }
    }
}

void QuadTree::build_interaction_lists() {
    classify_pair(0, 0);
}

} // namespace fmm
