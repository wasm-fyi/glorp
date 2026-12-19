#include "kdtree.hpp"
#include "glorp_shim.h"

extern "C" __attribute__((used)) float fminf(float a, float b) {
    return wasm_f32x4_extract_lane(wasm_f32x4_min(wasm_f32x4_splat(a), wasm_f32x4_splat(b)), 0);
}

extern "C" __attribute__((used)) float fmaxf(float a, float b) {
    return wasm_f32x4_extract_lane(wasm_f32x4_max(wasm_f32x4_splat(a), wasm_f32x4_splat(b)), 0);
}

namespace rrtstar {

static constexpr float kWeights[4] = {1.0f, 1.0f, 1.15f, 0.35f};

float state_dist2(const State4 &a, const State4 &b) {
    v128_t va = wasm_v128_load(a.q);
    v128_t vb = wasm_v128_load(b.q);
    v128_t vw = wasm_v128_load(kWeights);
    v128_t d = wasm_f32x4_sub(va, vb);
    v128_t acc = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(d, d), vw, wasm_f32x4_splat(0.0f));
    float out[4];
    wasm_v128_store(out, acc);
    return (out[0] + out[1]) + (out[2] + out[3]);
}

float state_dist(const State4 &a, const State4 &b) {
    return sqrtf(state_dist2(a, b));
}

void KdTree::init(int32_t cap) {
    capacity = cap;
    count = 0;
    pool = (KdNode *)glorp_malloc((size_t)cap * sizeof(KdNode));
}

void KdTree::insert(int32_t node_idx, const State4 &pos) {
    if (count >= capacity) return;
    int32_t id = count++;
    pool[id].node_idx = node_idx;
    pool[id].left = -1;
    pool[id].right = -1;
    pool[id].pos = pos;

    if (id == 0) {
        pool[id].split_dim = 0;
        return;
    }

    int32_t cur = 0;
    while (true) {
        int32_t dim = pool[cur].split_dim;
        bool go_left = (pos.q[dim] < pool[cur].pos.q[dim]);
        int32_t next = go_left ? pool[cur].left : pool[cur].right;
        if (next < 0) {
            pool[id].split_dim = (dim + 1) & 3;
            if (go_left) pool[cur].left = id;
            else pool[cur].right = id;
            break;
        }
        cur = next;
    }
}

int32_t KdTree::nearest(const State4 &query, float *best_d2_out) const {
    if (count == 0) return -1;
    int32_t stack[64];
    int32_t sp = 0;
    stack[sp++] = 0;

    int32_t best_node = pool[0].node_idx;
    float best_d2 = 1e30f;

    while (sp > 0) {
        int32_t cur = stack[--sp];
        const KdNode &kn = pool[cur];
        float d2 = state_dist2(query, kn.pos);
        if (d2 < best_d2) {
            best_d2 = d2;
            best_node = kn.node_idx;
        }

        int32_t dim = kn.split_dim;
        float diff = query.q[dim] - kn.pos.q[dim];
        float plane_d2 = diff * diff * kWeights[dim];

        int32_t first = (diff < 0.0f) ? kn.left : kn.right;
        int32_t second = (diff < 0.0f) ? kn.right : kn.left;

        /* Push farther branch first so closer branch pops first */
        if (second >= 0 && plane_d2 < best_d2 && sp < 62) {
            stack[sp++] = second;
        }
        if (first >= 0 && sp < 62) {
            stack[sp++] = first;
        }
    }

    if (best_d2_out) *best_d2_out = best_d2;
    return best_node;
}

int32_t KdTree::near_radius(const State4 &query, float radius, int32_t *out_idx, int32_t max_out) const {
    if (count == 0) return 0;
    float r2 = radius * radius;
    int32_t stack[64];
    int32_t sp = 0;
    stack[sp++] = 0;
    int32_t found = 0;

    while (sp > 0) {
        int32_t cur = stack[--sp];
        const KdNode &kn = pool[cur];
        float d2 = state_dist2(query, kn.pos);
        if (d2 <= r2) {
            if (found < max_out) out_idx[found++] = kn.node_idx;
        }

        int32_t dim = kn.split_dim;
        float diff = query.q[dim] - kn.pos.q[dim];
        float plane_d2 = diff * diff * kWeights[dim];

        int32_t first = (diff < 0.0f) ? kn.left : kn.right;
        int32_t second = (diff < 0.0f) ? kn.right : kn.left;

        if (second >= 0 && plane_d2 <= r2 && sp < 62) {
            stack[sp++] = second;
        }
        if (first >= 0 && sp < 62) {
            stack[sp++] = first;
        }
    }
    return found;
}

} // namespace rrtstar
