#include "gat.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

extern "C" {

uint64_t benchmark(void) {
    glorp_heap_reset();
    gat_mm_reset();

    const int32_t num_nodes = 256;
    const int32_t in_dim = 64;
    const int32_t num_heads = 4;
    const int32_t head_dim = 16;
    const int32_t hidden_dim = num_heads * head_dim; // 64

    GraphCSR *g = build_sbm_ba_graph(num_nodes, in_dim, 0xA11CE5EED001ULL);
    GatV2Layer *l1 = init_gatv2_layer(in_dim, num_heads, head_dim, 0.2f, 0xB00B1E5111ULL);
    GatV2Layer *l2 = init_gatv2_layer(hidden_dim, num_heads, head_dim, 0.2f, 0xC0FFEE222ULL);
    GatWorkspace *ws = alloc_gat_workspace(num_nodes, g->num_edges, num_heads, head_dim);

    // Layer 1 GATv2 forward pass
    gatv2_forward(g, l1, g->node_feats, ws, true);

    // Checkpoint layer-1 embeddings into secondary Wasm memory ($emb_mem)
    float *l1_emb = (float *)glorp_malloc((size_t)num_nodes * (size_t)hidden_dim * sizeof(float));
    memcpy(l1_emb, ws->out_feats, (size_t)num_nodes * (size_t)hidden_dim * sizeof(float));
    for (int32_t i = 0; i < num_nodes; i++) {
        gat_mm_store_emb(i, &l1_emb[i * hidden_dim], hidden_dim * (int32_t)sizeof(float));
    }

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, (uint64_t)g->num_edges);
    digest = glorp_fnv1a64_u64(digest, gat_mm_checksum_and_hint(ws->edge_alpha, g->num_edges * num_heads));

    // Layer 2 GATv2 forward pass
    gatv2_forward(g, l2, l1_emb, ws, false);

    // Reload layer-1 checkpoint from secondary memory and fuse skip connection
    float *chk_buf = (float *)glorp_malloc((size_t)hidden_dim * sizeof(float));
    int64_t *quant_out = (int64_t *)glorp_malloc((size_t)num_nodes * (size_t)hidden_dim * sizeof(int64_t));
    float comm_pool[4 * 64] = {0.0f};

    for (int32_t i = 0; i < num_nodes; i++) {
        gat_mm_load_emb(i, chk_buf, hidden_dim * (int32_t)sizeof(float));
        int32_t comm = i & 3;
        for (int32_t d = 0; d < hidden_dim; d++) {
            float fused = ws->out_feats[i * hidden_dim + d] + 0.5f * chk_buf[d];
            comm_pool[comm * hidden_dim + d] += fused * (1.0f / (float)(num_nodes / 4));
            quant_out[i * hidden_dim + d] = (int64_t)(fused * 10000.0f);
        }
    }

    uint64_t h_emb = XXH64(quant_out, (size_t)num_nodes * (size_t)hidden_dim * sizeof(int64_t), 0x13572468ULL);
    digest = glorp_fnv1a64_u64(digest, h_emb);
    digest = glorp_fnv1a64_u64(digest, gat_mm_checksum_and_hint(ws->edge_alpha, g->num_edges * num_heads));

    for (int32_t c = 0; c < 4 * hidden_dim; c++) {
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(comm_pool[c] * 100000.0f));
    }

    return digest;
}

} // extern "C"
