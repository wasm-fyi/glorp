module main;

import arena_planner;
import graph;
import kernels;
import math_ops;

extern(C) @nogc nothrow:

enum uint WEIGHT_POOL_FLOATS = 32768;
enum uint ARENA_POOL_BYTES = 262144;

private __gshared ComputeGraph g_graph;
private __gshared float[WEIGHT_POOL_FLOATS] g_weights;
private __gshared ubyte[ARENA_POOL_BYTES] g_arena;
private __gshared ubyte[ARENA_POOL_BYTES] g_naive;
private __gshared uint g_weight_cursor = 0;

private int add_weight(uint count, ulong* rng, float scale, bool positive_bias_half = false) {
    int tid = graph_add_tensor(&g_graph, count, 1, 1, 0, 0, 1);
    if (tid < 0) return -1;
    g_graph.tensors[tid].weight_offset = g_weight_cursor;
    for (uint i = 0; i < count; i++) {
        float v = next_signed_f32(rng, scale);
        if (positive_bias_half && i < (count / 2u)) {
            v = 0.75f + 0.5f * ml_fabsf(v);
        }
        g_weights[g_weight_cursor++] = v;
    }
    return tid;
}

private void build_cnn_mlp_dag(ulong* rng, int* out_input_tid, int* out_output_tid) {
    graph_init(&g_graph);
    g_weight_cursor = 0;

    /* Tensors */
    int t_in       = graph_add_tensor(&g_graph, 4, 16, 16, 1, 0, 0);
    int t_stem_c   = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_stem_bn  = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);

    int t_a_dw     = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_a_pw     = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_a_bn     = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_a_pool   = graph_add_tensor(&g_graph, 12, 8, 8, 0, 0, 0);

    int t_b_pw     = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_b_bn1    = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_b_c3     = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_b_bn2    = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_res      = graph_add_tensor(&g_graph, 12, 16, 16, 0, 0, 0);
    int t_res_pool = graph_add_tensor(&g_graph, 12, 8, 8, 0, 0, 0);

    int t_cat      = graph_add_tensor(&g_graph, 24, 8, 8, 0, 0, 0);
    int t_f_c3     = graph_add_tensor(&g_graph, 24, 8, 8, 0, 0, 0);
    int t_f_bn     = graph_add_tensor(&g_graph, 24, 8, 8, 0, 0, 0);
    int t_f_pool   = graph_add_tensor(&g_graph, 24, 4, 4, 0, 0, 0);
    int t_f_pw     = graph_add_tensor(&g_graph, 32, 4, 4, 0, 0, 0);
    int t_f_pw_bn  = graph_add_tensor(&g_graph, 32, 4, 4, 0, 0, 0);
    int t_gap      = graph_add_tensor(&g_graph, 32, 1, 1, 0, 0, 0);

    int t_fc1      = graph_add_tensor(&g_graph, 48, 1, 1, 0, 0, 0);
    int t_ln       = graph_add_tensor(&g_graph, 48, 1, 1, 0, 0, 0);
    int t_logits   = graph_add_tensor(&g_graph, 16, 1, 1, 0, 0, 0);
    int t_probs    = graph_add_tensor(&g_graph, 16, 1, 1, 0, 1, 0);

    /* Weights */
    int w_stem = add_weight(12 * 4 * 3 * 3, rng, 0.20f);
    int b_stem = add_weight(12, rng, 0.05f);
    int p_stem = add_weight(24, rng, 0.15f, true);

    int w_adw  = add_weight(12 * 1 * 3 * 3, rng, 0.22f);
    int w_apw  = add_weight(12 * 12, rng, 0.18f);
    int p_abn  = add_weight(24, rng, 0.15f, true);

    int w_bpw  = add_weight(12 * 12, rng, 0.18f);
    int p_bbn1 = add_weight(24, rng, 0.15f, true);
    int w_bc3  = add_weight(12 * 12 * 3 * 3, rng, 0.12f);
    int p_bbn2 = add_weight(24, rng, 0.15f, true);

    int w_fc3  = add_weight(24 * 24 * 3 * 3, rng, 0.09f);
    int p_fbn  = add_weight(48, rng, 0.15f, true);
    int w_fpw  = add_weight(32 * 24, rng, 0.14f);
    int p_fpwb = add_weight(64, rng, 0.15f, true);

    int w_fc1  = add_weight(48 * 32, rng, 0.18f);
    int b_fc1  = add_weight(48, rng, 0.05f);
    int p_ln   = add_weight(96, rng, 0.15f, true);
    int w_fc2  = add_weight(16 * 48, rng, 0.18f);
    int b_fc2  = add_weight(16, rng, 0.05f);

    /* Deliberately insert downstream ops out-of-order to test Kahn's topological sort */
    graph_add_op(&g_graph, OpKind.SOFTMAX, t_logits, -1, 1, t_probs, -1, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.GEMM, t_ln, -1, 1, t_logits, w_fc2, b_fc2, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.LAYERNORM, t_fc1, -1, 1, t_ln, p_ln, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.GEMM, t_gap, -1, 1, t_fc1, w_fc1, b_fc1, 0, 0, 0, 1, 1);

    graph_add_op(&g_graph, OpKind.GLOBAL_AVG_POOL, t_f_pw_bn, -1, 1, t_gap, -1, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.BATCH_NORM_SILU, t_f_pw, -1, 1, t_f_pw_bn, p_fpwb, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_f_pool, -1, 1, t_f_pw, w_fpw, -1, 1, 1, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.MAX_POOL_2X2, t_f_bn, -1, 1, t_f_pool, -1, -1, 2, 2, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.BATCH_NORM_SILU, t_f_c3, -1, 1, t_f_bn, p_fbn, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_cat, -1, 1, t_f_c3, w_fc3, -1, 3, 1, 1, 1, 0);
    graph_add_op(&g_graph, OpKind.CHANNEL_CONCAT, t_a_pool, t_res_pool, 2, t_cat, -1, -1, 0, 0, 0, 1, 0);

    /* Branch B + residual */
    graph_add_op(&g_graph, OpKind.MAX_POOL_2X2, t_res, -1, 1, t_res_pool, -1, -1, 2, 2, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.RESIDUAL_ADD, t_stem_bn, t_b_bn2, 2, t_res, -1, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.BATCH_NORM_SILU, t_b_c3, -1, 1, t_b_bn2, p_bbn2, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_b_bn1, -1, 1, t_b_c3, w_bc3, -1, 3, 1, 1, 1, 0);
    graph_add_op(&g_graph, OpKind.BATCH_NORM_SILU, t_b_pw, -1, 1, t_b_bn1, p_bbn1, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_stem_bn, -1, 1, t_b_pw, w_bpw, -1, 1, 1, 0, 1, 0);

    /* Branch A */
    graph_add_op(&g_graph, OpKind.MAX_POOL_2X2, t_a_bn, -1, 1, t_a_pool, -1, -1, 2, 2, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.BATCH_NORM_SILU, t_a_pw, -1, 1, t_a_bn, p_abn, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_a_dw, -1, 1, t_a_pw, w_apw, -1, 1, 1, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_stem_bn, -1, 1, t_a_dw, w_adw, -1, 3, 1, 1, 12, 0);

    /* Stem */
    graph_add_op(&g_graph, OpKind.BATCH_NORM_SILU, t_stem_c, -1, 1, t_stem_bn, p_stem, -1, 0, 0, 0, 1, 0);
    graph_add_op(&g_graph, OpKind.CONV2D, t_in, -1, 1, t_stem_c, w_stem, b_stem, 3, 1, 1, 1, 0);

    *out_input_tid = t_in;
    *out_output_tid = t_probs;
}

ulong benchmark() {
    ulong rng = 0x9E3779B97F4A7C15UL;
    int in_tid = -1, out_tid = -1;
    build_cnn_mlp_dag(&rng, &in_tid, &out_tid);

    if (!topological_sort(&g_graph)) {
        return 0xDEAD0001UL;
    }

    uint arena_bytes = 0, naive_bytes = 0;
    if (!plan_arena_offsets(&g_graph, &arena_bytes, &naive_bytes)) {
        return 0xDEAD0002UL;
    }
    if (arena_bytes > ARENA_POOL_BYTES || naive_bytes > ARENA_POOL_BYTES) {
        return 0xDEAD0003UL;
    }
    if (!verify_arena_plan(&g_graph)) {
        return 0xDEAD0004UL;
    }
    /* Interval coloring must achieve substantial memory compression over naive layout */
    if (!(arena_bytes * 2u < naive_bytes)) {
        return 0xDEAD0005UL;
    }

    ulong h = 14695981039346656037UL;
    h = fnv1a64_u32(h, g_graph.topo_len);
    h = fnv1a64_u32(h, arena_bytes);
    h = fnv1a64_u32(h, naive_bytes);
    for (uint i = 0; i < g_graph.topo_len; i++) {
        h = fnv1a64_u32(h, g_graph.topo_order[i]);
    }
    for (uint t = 0; t < g_graph.num_tensors; t++) {
        if (!g_graph.tensors[t].is_weight) {
            h = fnv1a64_u32(h, g_graph.tensors[t].arena_offset);
        }
    }

    uint in_elems = g_graph.tensors[in_tid].num_elems;
    uint out_elems = g_graph.tensors[out_tid].num_elems;
    uint in_arena_off = g_graph.tensors[in_tid].arena_offset;
    uint in_naive_off = g_graph.tensors[in_tid].naive_offset;
    uint out_arena_off = g_graph.tensors[out_tid].arena_offset;
    uint out_naive_off = g_graph.tensors[out_tid].naive_offset;

    /* Run 4 inference frames and cross-check interval-colored arena vs naive layout */
    for (uint frame = 0; frame < 4; frame++) {
        memset(&g_arena[0], 0, arena_bytes);
        memset(&g_naive[0], 0, naive_bytes);

        float* dst_a = cast(float*)(&g_arena[in_arena_off]);
        float* dst_n = cast(float*)(&g_naive[in_naive_off]);
        for (uint i = 0; i < in_elems; i++) {
            float v = next_signed_f32(&rng, 1.0f);
            dst_a[i] = v;
            dst_n[i] = v;
        }

        execute_graph(&g_graph, &g_arena[0], &g_weights[0], true);
        execute_graph(&g_graph, &g_naive[0], &g_weights[0], false);

        const(float)* out_a = cast(const(float)*)(&g_arena[out_arena_off]);
        const(float)* out_n = cast(const(float)*)(&g_naive[out_naive_off]);
        float prob_sum = 0.0f;
        for (uint i = 0; i < out_elems; i++) {
            if (ml_fabsf(out_a[i] - out_n[i]) > 1e-6f) {
                return 0xDEAD0006UL;
            }
            prob_sum += out_a[i];
            h = fnv1a64_f32(h, out_a[i]);
        }
        if (ml_fabsf(prob_sum - 1.0f) > 1e-4f) {
            return 0xDEAD0007UL;
        }
    }

    return h;
}
