module moe_layer;

import expert;
import math_mvp;
import router;
import tensor;

struct MoeLayer {
    double[expert::MAX_D_MODEL] rms_gamma;
    double[router::MAX_EXPERTS * expert::MAX_D_MODEL] w_router;
    expert::ExpertBank experts;
}

struct MoeWorkspace {
    double[router::MAX_TOKENS * expert::MAX_D_MODEL] norm_buf;
    double[router::MAX_TOKENS * expert::MAX_D_MODEL] moe_out;
    router::RouterResult rres;
    expert::DispatchScratch scratch;
}

fn void moe_layer_init(
    MoeLayer* layer,
    uint d_model,
    uint d_ff,
    uint num_experts,
    ulong* rng
) {
    for (uint d = 0; d < d_model; d++) {
        layer.rms_gamma[d] = 1.0;
    }
    double r_scale = 1.0 / math_mvp::sqrt_f64((double)d_model);
    double f_scale = 1.0 / math_mvp::sqrt_f64((double)d_model);
    double d_scale = 1.0 / math_mvp::sqrt_f64((double)d_ff);

    tensor::init_scaled_weights(&layer.w_router[0], num_experts * d_model, r_scale, rng);
    tensor::init_scaled_weights(&layer.experts.w_gate[0], num_experts * d_ff * d_model, f_scale, rng);
    tensor::init_scaled_weights(&layer.experts.w_up[0], num_experts * d_ff * d_model, f_scale, rng);
    tensor::init_scaled_weights(&layer.experts.w_down[0], num_experts * d_model * d_ff, d_scale, rng);
}

fn void moe_block_forward(
    MoeLayer* layer,
    MoeWorkspace* ws,
    double* x_in,
    double* x_out,
    uint num_tokens,
    uint d_model,
    uint d_ff,
    uint num_experts,
    uint capacity,
    double jitter_eps,
    ulong* rng
) {
    tensor::rmsnorm_batch(x_in, &layer.rms_gamma[0], &ws.norm_buf[0], num_tokens, d_model);

    router::router_forward_dispatch(
        &ws.norm_buf[0],
        &layer.w_router[0],
        num_tokens,
        d_model,
        num_experts,
        capacity,
        jitter_eps,
        rng,
        &ws.rres
    );

    expert::scatter_execute_gather(
        &ws.norm_buf[0],
        &ws.rres,
        &layer.experts,
        &ws.scratch,
        &ws.moe_out[0],
        num_tokens,
        d_model,
        d_ff,
        num_experts,
        capacity
    );

    // Residual connection: x_out = x_in + moe_out
    for (uint i = 0; i < num_tokens * d_model; i++) {
        x_out[i] = x_in[i] + ws.moe_out[i];
    }
}
