#include "gat.hpp"
#include <math.h>

static inline float hsum_f32x4(v128_t v) {
    float a0 = wasm_f32x4_extract_lane(v, 0);
    float a1 = wasm_f32x4_extract_lane(v, 1);
    float a2 = wasm_f32x4_extract_lane(v, 2);
    float a3 = wasm_f32x4_extract_lane(v, 3);
    return (a0 + a1) + (a2 + a3);
}

static void linear_project_nodes(int32_t num_nodes, int32_t in_dim, int32_t out_dim,
                                 const float *x, const float *w, const float *bias,
                                 float *out) {
    for (int32_t n = 0; n < num_nodes; n++) {
        const float *xn = &x[n * in_dim];
        float *on = &out[n * out_dim];
        for (int32_t o = 0; o < out_dim; o++) {
            const float *wo = &w[o * in_dim];
            v128_t acc = wasm_f32x4_splat(0.0f);
            int32_t k = 0;
            for (; k + 4 <= in_dim; k += 4) {
                v128_t vx = wasm_v128_load(&xn[k]);
                v128_t vw = wasm_v128_load(&wo[k]);
                acc = wasm_f32x4_relaxed_madd(vx, vw, acc);
            }
            float s = hsum_f32x4(acc);
            for (; k < in_dim; k++) {
                s += xn[k] * wo[k];
            }
            if (bias) s += bias[o];
            on[o] = s;
        }
    }
}

// Tail-recursive head-wise GATv2 attention aggregation across incoming neighbors
static void aggregate_head_tail(const GraphCSR *g, const GatV2Layer *layer,
                                const float *in_feats, GatWorkspace *ws,
                                int32_t node_i, int32_t head_h, bool apply_elu) {
    if (head_h >= layer->num_heads) {
        // Add residual projection on last step
        const float *xn = &in_feats[node_i * layer->in_dim];
        float *on = &ws->out_feats[node_i * layer->out_dim];
        for (int32_t o = 0; o < layer->out_dim; o++) {
            const float *wr = &layer->w_res[o * layer->in_dim];
            v128_t acc = wasm_f32x4_splat(0.0f);
            for (int32_t k = 0; k + 4 <= layer->in_dim; k += 4) {
                acc = wasm_f32x4_relaxed_madd(wasm_v128_load(&xn[k]),
                                              wasm_v128_load(&wr[k]), acc);
            }
            float val = on[o] + hsum_f32x4(acc);
            if (apply_elu && val < 0.0f) {
                val = expf(val) - 1.0f;
            }
            on[o] = val;
        }
        return;
    }

    const int32_t hd = layer->head_dim;
    const int32_t h_off = head_h * hd;
    const int32_t e_start = g->in_row_ptr[node_i];
    const int32_t e_end = g->in_row_ptr[node_i + 1];
    const float *zl_i = &ws->z_left[node_i * layer->out_dim + h_off];
    const float *a_h = &layer->attn_vec[h_off];
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_slope = wasm_f32x4_splat(layer->leaky_slope);

    float max_logit = -1e30f;
    for (int32_t e = e_start; e < e_end; e++) {
        int32_t src_j = g->in_src[e];
        const float *zr_j = &ws->z_right[src_j * layer->out_dim + h_off];
        v128_t dot_acc = wasm_f32x4_splat(0.0f);
        for (int32_t d = 0; d + 4 <= hd; d += 4) {
            v128_t sum_v = wasm_f32x4_add(wasm_v128_load(&zl_i[d]),
                                          wasm_v128_load(&zr_j[d]));
            v128_t neg_v = wasm_f32x4_mul(sum_v, v_slope);
            v128_t mask = wasm_f32x4_gt(sum_v, v_zero);
            v128_t act = wasm_i32x4_relaxed_laneselect(sum_v, neg_v, mask);
            dot_acc = wasm_f32x4_relaxed_madd(act, wasm_v128_load(&a_h[d]), dot_acc);
        }
        float logit = hsum_f32x4(dot_acc) + g->edge_bias[e];
        ws->edge_logits[e * layer->num_heads + head_h] = logit;
        if (logit > max_logit) max_logit = logit;
    }

    // Per-node incoming-edge softmax normalization
    float sum_exp = 0.0f;
    for (int32_t e = e_start; e < e_end; e++) {
        float w = expf(ws->edge_logits[e * layer->num_heads + head_h] - max_logit);
        ws->edge_alpha[e * layer->num_heads + head_h] = w;
        sum_exp += w;
    }
    float inv_sum = (sum_exp > 1e-12f) ? (1.0f / sum_exp) : 0.0f;
    for (int32_t e = e_start; e < e_end; e++) {
        ws->edge_alpha[e * layer->num_heads + head_h] *= inv_sum;
    }

    // Neighborhood feature aggregation: sum_j alpha_ij * Z_r[j, h, :]
    float *out_h = &ws->out_feats[node_i * layer->out_dim + h_off];
    for (int32_t d = 0; d + 4 <= hd; d += 4) {
        v128_t agg = wasm_f32x4_splat(0.0f);
        for (int32_t e = e_start; e < e_end; e++) {
            int32_t src_j = g->in_src[e];
            float alpha = ws->edge_alpha[e * layer->num_heads + head_h];
            v128_t va = wasm_f32x4_splat(alpha);
            v128_t vz = wasm_v128_load(&ws->z_right[src_j * layer->out_dim + h_off + d]);
            agg = wasm_f32x4_relaxed_madd(va, vz, agg);
        }
        wasm_v128_store(&out_h[d], agg);
    }

    __attribute__((musttail))
    return aggregate_head_tail(g, layer, in_feats, ws, node_i, head_h + 1, apply_elu);
}

void gatv2_forward(const GraphCSR *g, const GatV2Layer *layer,
                   const float *in_feats, GatWorkspace *ws, bool apply_elu) {
    linear_project_nodes(g->num_nodes, layer->in_dim, layer->out_dim,
                         in_feats, layer->w_left, layer->bias_proj, ws->z_left);
    linear_project_nodes(g->num_nodes, layer->in_dim, layer->out_dim,
                         in_feats, layer->w_right, nullptr, ws->z_right);

    for (int32_t i = 0; i < g->num_nodes; i++) {
        aggregate_head_tail(g, layer, in_feats, ws, i, 0, apply_elu);
    }
}
