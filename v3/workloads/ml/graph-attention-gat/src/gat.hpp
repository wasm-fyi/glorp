#ifndef GAT_HPP
#define GAT_HPP

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

struct GraphCSR {
    int32_t num_nodes;
    int32_t num_edges;
    int32_t in_dim;
    int32_t *in_row_ptr;   // [num_nodes + 1]
    int32_t *in_src;       // [num_edges]
    float   *edge_bias;    // [num_edges]
    float   *node_feats;   // [num_nodes * in_dim]
};

struct GatV2Layer {
    int32_t in_dim;
    int32_t head_dim;
    int32_t num_heads;
    int32_t out_dim;       // num_heads * head_dim
    float   leaky_slope;
    float   *w_left;       // [out_dim * in_dim]
    float   *w_right;      // [out_dim * in_dim]
    float   *bias_proj;    // [out_dim]
    float   *attn_vec;     // [num_heads * head_dim]
    float   *w_res;        // [out_dim * in_dim]
};

struct GatWorkspace {
    float *z_left;         // [num_nodes * out_dim]
    float *z_right;        // [num_nodes * out_dim]
    float *edge_logits;    // [num_edges * num_heads]
    float *edge_alpha;     // [num_edges * num_heads]
    float *out_feats;      // [num_nodes * out_dim]
    float *head_acc;       // [head_dim]
};

extern "C" {
void gat_mm_reset(void);
void gat_mm_store_emb(int32_t node_idx, const float *src, int32_t nbytes);
void gat_mm_load_emb(int32_t node_idx, float *dst, int32_t nbytes);
uint64_t gat_mm_checksum_and_hint(const float *attn, int32_t n_edges_x_heads);
}

GraphCSR *build_sbm_ba_graph(int32_t num_nodes, int32_t in_dim, uint64_t seed);
GatV2Layer *init_gatv2_layer(int32_t in_dim, int32_t num_heads, int32_t head_dim,
                             float leaky_slope, uint64_t seed);
GatWorkspace *alloc_gat_workspace(int32_t num_nodes, int32_t num_edges,
                                  int32_t num_heads, int32_t head_dim);

void gatv2_forward(const GraphCSR *g, const GatV2Layer *layer,
                   const float *in_feats, GatWorkspace *ws, bool apply_elu);

#endif // GAT_HPP
