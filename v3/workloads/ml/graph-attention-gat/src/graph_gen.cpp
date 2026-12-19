#include "gat.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline float rng_f32(uint64_t *rng, float scale) {
    uint64_t r = glorp_splitmix64(rng);
    float u = (float)((r >> 40) & 0xFFFFFFu) / 16777216.0f;
    return (u * 2.0f - 1.0f) * scale;
}

GraphCSR *build_sbm_ba_graph(int32_t num_nodes, int32_t in_dim, uint64_t seed) {
    uint64_t rng = seed;
    GraphCSR *g = (GraphCSR *)glorp_malloc(sizeof(GraphCSR));
    g->num_nodes = num_nodes;
    g->in_dim = in_dim;

    // 4 communities + preferential degree hubs + self-loops
    const int32_t max_in_deg = 12;
    int32_t *tmp_src = (int32_t *)glorp_malloc((size_t)num_nodes * (size_t)max_in_deg * sizeof(int32_t));
    int32_t *deg = (int32_t *)glorp_calloc((size_t)num_nodes, sizeof(int32_t));

    for (int32_t i = 0; i < num_nodes; i++) {
        int32_t d = 0;
        // Self-loop always first
        tmp_src[i * max_in_deg + d++] = i;
        int32_t comm_i = i & 3;
        int32_t target_deg = 5 + (int32_t)(glorp_splitmix64(&rng) % 6u); // 5..10 incoming neighbors

        for (int32_t k = 0; k < target_deg && d < max_in_deg; k++) {
            uint64_t r = glorp_splitmix64(&rng);
            int32_t j;
            if ((r & 7u) < 5u) {
                // Intra-community edge
                int32_t base = (int32_t)((r >> 8) % (uint64_t)(num_nodes / 4));
                j = base * 4 + comm_i;
            } else {
                // Cross-community bridge / hub preference
                int32_t hub = (int32_t)((r >> 16) % 24u) * (num_nodes / 24);
                j = ((r & 16u) != 0) ? hub : (int32_t)((r >> 24) % (uint64_t)num_nodes);
            }
            if (j < 0 || j >= num_nodes || j == i) continue;
            bool dup = false;
            for (int32_t p = 0; p < d; p++) {
                if (tmp_src[i * max_in_deg + p] == j) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                tmp_src[i * max_in_deg + d++] = j;
            }
        }
        deg[i] = d;
    }

    g->in_row_ptr = (int32_t *)glorp_malloc((size_t)(num_nodes + 1) * sizeof(int32_t));
    int32_t total_edges = 0;
    for (int32_t i = 0; i < num_nodes; i++) {
        g->in_row_ptr[i] = total_edges;
        total_edges += deg[i];
    }
    g->in_row_ptr[num_nodes] = total_edges;
    g->num_edges = total_edges;

    g->in_src = (int32_t *)glorp_malloc((size_t)total_edges * sizeof(int32_t));
    g->edge_bias = (float *)glorp_malloc((size_t)total_edges * sizeof(float));

    for (int32_t i = 0; i < num_nodes; i++) {
        int32_t start = g->in_row_ptr[i];
        int32_t d = deg[i];
        for (int32_t k = 0; k < d; k++) {
            int32_t j = tmp_src[i * max_in_deg + k];
            g->in_src[start + k] = j;
            float homophily = ((i & 3) == (j & 3)) ? 0.12f : -0.06f;
            g->edge_bias[start + k] = homophily + rng_f32(&rng, 0.08f);
        }
    }

    g->node_feats = (float *)glorp_malloc((size_t)num_nodes * (size_t)in_dim * sizeof(float));
    for (int32_t i = 0; i < num_nodes; i++) {
        int32_t comm = i & 3;
        for (int32_t f = 0; f < in_dim; f++) {
            float comm_sig = ((f & 3) == comm) ? 0.55f : -0.15f;
            float wave = 0.25f * sinf(0.17f * (float)(i + 1) + 0.31f * (float)(f + 1));
            g->node_feats[i * in_dim + f] = comm_sig + wave + rng_f32(&rng, 0.22f);
        }
    }

    glorp_free(tmp_src);
    glorp_free(deg);
    return g;
}

GatV2Layer *init_gatv2_layer(int32_t in_dim, int32_t num_heads, int32_t head_dim,
                             float leaky_slope, uint64_t seed) {
    uint64_t rng = seed;
    GatV2Layer *l = (GatV2Layer *)glorp_malloc(sizeof(GatV2Layer));
    l->in_dim = in_dim;
    l->num_heads = num_heads;
    l->head_dim = head_dim;
    l->out_dim = num_heads * head_dim;
    l->leaky_slope = leaky_slope;

    float gl_scale = sqrtf(2.0f / (float)(in_dim + l->out_dim));
    size_t w_sz = (size_t)l->out_dim * (size_t)in_dim;
    l->w_left = (float *)glorp_malloc(w_sz * sizeof(float));
    l->w_right = (float *)glorp_malloc(w_sz * sizeof(float));
    l->w_res = (float *)glorp_malloc(w_sz * sizeof(float));
    l->bias_proj = (float *)glorp_malloc((size_t)l->out_dim * sizeof(float));
    l->attn_vec = (float *)glorp_malloc((size_t)l->out_dim * sizeof(float));

    for (size_t i = 0; i < w_sz; i++) {
        l->w_left[i] = rng_f32(&rng, gl_scale);
        l->w_right[i] = rng_f32(&rng, gl_scale);
        l->w_res[i] = rng_f32(&rng, gl_scale * 0.5f);
    }
    for (int32_t i = 0; i < l->out_dim; i++) {
        l->bias_proj[i] = rng_f32(&rng, 0.05f);
        l->attn_vec[i] = rng_f32(&rng, 0.45f);
    }
    return l;
}

GatWorkspace *alloc_gat_workspace(int32_t num_nodes, int32_t num_edges,
                                  int32_t num_heads, int32_t head_dim) {
    int32_t out_dim = num_heads * head_dim;
    GatWorkspace *ws = (GatWorkspace *)glorp_malloc(sizeof(GatWorkspace));
    ws->z_left = (float *)glorp_malloc((size_t)num_nodes * (size_t)out_dim * sizeof(float));
    ws->z_right = (float *)glorp_malloc((size_t)num_nodes * (size_t)out_dim * sizeof(float));
    ws->edge_logits = (float *)glorp_malloc((size_t)num_edges * (size_t)num_heads * sizeof(float));
    ws->edge_alpha = (float *)glorp_malloc((size_t)num_edges * (size_t)num_heads * sizeof(float));
    ws->out_feats = (float *)glorp_malloc((size_t)num_nodes * (size_t)out_dim * sizeof(float));
    ws->head_acc = (float *)glorp_malloc((size_t)head_dim * sizeof(float));
    return ws;
}
