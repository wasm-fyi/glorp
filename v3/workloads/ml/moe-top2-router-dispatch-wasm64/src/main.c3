module main;

import expert;
import math_mvp;
import mem;
import moe_layer;
import router;

// Static BSS state so zero host imports and 100% idempotent across benchmark() calls
MoeLayer g_layer0;
MoeLayer g_layer1;
MoeWorkspace g_ws;
double[router::MAX_TOKENS * expert::MAX_D_MODEL] g_buf_a;
double[router::MAX_TOKENS * expert::MAX_D_MODEL] g_buf_b;
double[router::MAX_TOKENS * expert::MAX_D_MODEL] g_buf_c;

fn bool verify_moe_kat() {
    // 1. Uniform routing test: 8 tokens, 4 experts, zero router weights => P_e = 0.25, aux_loss == 1.0
    const uint T = 8;
    const uint D = 4;
    const uint E = 4;
    const uint CAP = 4;
    double[T * D] x;
    double[E * D] wg;
    for (uint i = 0; i < T * D; i++) x[i] = 0.5;
    for (uint i = 0; i < E * D; i++) wg[i] = 0.0;

    ulong rng = 1;
    router::router_forward_dispatch(&x[0], &wg[0], T, D, E, CAP, 0.0, &rng, &g_ws.rres);

    for (uint t = 0; t < T; t++) {
        for (uint e = 0; e < E; e++) {
            if (math_mvp::abs_f64(g_ws.rres.probs[t * E + e] - 0.25) > 1.0e-12) return false;
        }
        // Renormalized Top-2 weights must sum to 1.0
        double wsum = g_ws.rres.top_weight[t * 2] + g_ws.rres.top_weight[t * 2 + 1];
        if (math_mvp::abs_f64(wsum - 1.0) > 1.0e-12) return false;
    }
    if (math_mvp::abs_f64(g_ws.rres.aux_loss - 1.0) > 1.0e-12) return false;

    // 2. Capacity overflow dropping test: skew all 8 tokens strongly toward expert 0 (top-1=0, top-2=1)
    //    with capacity = 5 => expert 0 accepts 5 and drops 3!
    for (uint i = 0; i < T * D; i++) x[i] = 1.0;
    for (uint d = 0; d < D; d++) {
        wg[0 * D + d] = 4.0;
        wg[1 * D + d] = 2.0;
        wg[2 * D + d] = -3.0;
        wg[3 * D + d] = -3.0;
    }
    router::router_forward_dispatch(&x[0], &wg[0], T, D, E, 5, 0.0, &rng, &g_ws.rres);
    if (g_ws.rres.bucket_count[0] != 5 || g_ws.rres.bucket_overflow[0] != 3) return false;
    if (g_ws.rres.bucket_count[1] != 5 || g_ws.rres.bucket_overflow[1] != 3) return false;
    if (g_ws.rres.dropped_dispatches != 6 || g_ws.rres.accepted_dispatches != 10) return false;

    // 3. Direct SwiGLU scatter-execute-gather agreement test on 4 tokens, 4 experts, D=4, D_ff=4
    ulong kat_rng = 0xCA70_0001;
    moe_layer::moe_layer_init(&g_layer0, 4, 4, 4, &kat_rng);
    for (uint t = 0; t < 4; t++) {
        for (uint d = 0; d < 4; d++) {
            g_buf_a[t * 4 + d] = mem::rand_signed(&kat_rng);
        }
    }
    router::router_forward_dispatch(&g_buf_a[0], &g_layer0.w_router[0], 4, 4, 4, 4, 0.0, &kat_rng, &g_ws.rres);
    expert::scatter_execute_gather(&g_buf_a[0], &g_ws.rres, &g_layer0.experts, &g_ws.scratch, &g_buf_b[0], 4, 4, 4, 4, 4);

    // Reference direct SwiGLU computation per token from top-2 indices/weights
    for (uint t = 0; t < 4; t++) {
        double[4] ref_y = { 0.0, 0.0, 0.0, 0.0 };
        for (uint kr = 0; kr < 2; kr++) {
            uint e = g_ws.rres.top_expert[t * 2 + kr];
            double w = g_ws.rres.top_weight[t * 2 + kr];
            double[4] tmp_out;
            expert::run_swiglu_token(
                &g_buf_a[t * 4],
                &g_layer0.experts.w_gate[e * 16],
                &g_layer0.experts.w_up[e * 16],
                &g_layer0.experts.w_down[e * 16],
                &g_ws.scratch.gate_vec[0],
                &g_ws.scratch.up_vec[0],
                &tmp_out[0],
                4,
                4
            );
            for (uint d = 0; d < 4; d++) {
                ref_y[d] += w * tmp_out[d];
            }
        }
        for (uint d = 0; d < 4; d++) {
            if (math_mvp::abs_f64(g_buf_b[t * 4 + d] - ref_y[d]) > 1.0e-12) return false;
        }
    }

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_moe_kat()) {
        return 0xDEAD0013;
    }

    const uint T = 64;
    const uint D = 32;
    const uint D_FF = 48;
    const uint E = 8;
    const uint CAP = 20; // capacity_factor = 1.25 * (2 * 64 / 8) = 20

    ulong init_rng = 0x30E7_0920_2026_0001;
    moe_layer::moe_layer_init(&g_layer0, D, D_FF, E, &init_rng);
    moe_layer::moe_layer_init(&g_layer1, D, D_FF, E, &init_rng);

    ulong checksum = 14695981039346656037;
    ulong route_rng = 0x4007_E420_CAFE_BABE;

    // Process 3 token batches through the 2-layer Sparse MoE Transformer block
    for (uint batch = 0; batch < 3; batch++) {
        for (uint t = 0; t < T; t++) {
            double phase = (double)(batch * T + t) * 0.19;
            for (uint d = 0; d < D; d++) {
                g_buf_a[t * D + d] = math_mvp::sin_f64(phase + (double)d * 0.31) +
                                     0.5 * math_mvp::cos_f64(phase * 1.7 - (double)d * 0.23);
            }
        }

        // Layer 0
        moe_layer::moe_block_forward(&g_layer0, &g_ws, &g_buf_a[0], &g_buf_b[0], T, D, D_FF, E, CAP, 0.02, &route_rng);
        checksum = mem::fnv1a64_f64(checksum, g_ws.rres.aux_loss);
        checksum = mem::fnv1a64_f64(checksum, g_ws.rres.z_loss);
        checksum = mem::fnv1a64_u32(checksum, g_ws.rres.accepted_dispatches);
        checksum = mem::fnv1a64_u32(checksum, g_ws.rres.dropped_dispatches);
        for (uint e = 0; e < E; e++) {
            checksum = mem::fnv1a64_u32(checksum, g_ws.rres.bucket_count[e]);
            checksum = mem::fnv1a64_u32(checksum, g_ws.rres.bucket_overflow[e]);
        }

        // Layer 1
        moe_layer::moe_block_forward(&g_layer1, &g_ws, &g_buf_b[0], &g_buf_c[0], T, D, D_FF, E, CAP, 0.02, &route_rng);
        checksum = mem::fnv1a64_f64(checksum, g_ws.rres.aux_loss);
        checksum = mem::fnv1a64_f64(checksum, g_ws.rres.z_loss);
        checksum = mem::fnv1a64_u32(checksum, g_ws.rres.accepted_dispatches);
        checksum = mem::fnv1a64_u32(checksum, g_ws.rres.dropped_dispatches);
        for (uint e = 0; e < E; e++) {
            checksum = mem::fnv1a64_u32(checksum, g_ws.rres.bucket_count[e]);
            checksum = mem::fnv1a64_u32(checksum, g_ws.rres.bucket_overflow[e]);
        }

        // Hash final MoE stack token outputs
        for (uint i = 0; i < T * D; i++) {
            checksum = mem::fnv1a64_f64(checksum, g_buf_c[i]);
        }
    }

    return checksum;
}
