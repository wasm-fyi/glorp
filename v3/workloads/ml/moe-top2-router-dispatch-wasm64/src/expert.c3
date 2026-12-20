module expert;

import math_mvp;
import router;

const uint MAX_D_MODEL = 32;
const uint MAX_D_FF = 48;

struct ExpertBank {
    double[router::MAX_EXPERTS * MAX_D_FF * MAX_D_MODEL] w_gate;
    double[router::MAX_EXPERTS * MAX_D_FF * MAX_D_MODEL] w_up;
    double[router::MAX_EXPERTS * MAX_D_MODEL * MAX_D_FF] w_down;
}

struct DispatchScratch {
    double[router::MAX_EXPERTS * router::MAX_CAP * MAX_D_MODEL] in_buf;
    double[router::MAX_EXPERTS * router::MAX_CAP * MAX_D_MODEL] out_buf;
    double[MAX_D_FF] gate_vec;
    double[MAX_D_FF] up_vec;
}

fn void run_swiglu_token(
    double* x,
    double* wg,
    double* wu,
    double* wd,
    double* gate_tmp,
    double* up_tmp,
    double* y_out,
    uint d_model,
    uint d_ff
) {
    // gate_tmp = x * W_gate^T, up_tmp = x * W_up^T, hidden = silu(gate) * up
    for (uint h = 0; h < d_ff; h++) {
        double* rg = wg + h * d_model;
        double* ru = wu + h * d_model;
        double sg = 0.0;
        double su = 0.0;
        for (uint d = 0; d < d_model; d++) {
            double xv = x[d];
            sg += xv * rg[d];
            su += xv * ru[d];
        }
        gate_tmp[h] = math_mvp::silu_f64(sg) * su;
    }

    // y_out = hidden * W_down^T
    for (uint d = 0; d < d_model; d++) {
        double* rd = wd + d * d_ff;
        double acc = 0.0;
        for (uint h = 0; h < d_ff; h++) {
            acc += gate_tmp[h] * rd[h];
        }
        y_out[d] = acc;
    }
}

fn void scatter_execute_gather(
    double* x_norm,
    router::RouterResult* rres,
    ExpertBank* bank,
    DispatchScratch* scratch,
    double* y_out,
    uint num_tokens,
    uint d_model,
    uint d_ff,
    uint num_experts,
    uint capacity
) {
    // Zero output accumulator
    for (uint i = 0; i < num_tokens * d_model; i++) {
        y_out[i] = 0.0;
    }

    uint wg_stride = d_ff * d_model;
    uint wd_stride = d_model * d_ff;

    // 1. Scatter tokens into expert-contiguous dispatch buffers
    for (uint e = 0; e < num_experts; e++) {
        uint cnt = rres.bucket_count[e];
        for (uint slot = 0; slot < cnt; slot++) {
            uint tok = rres.bucket_token[e * capacity + slot];
            double* src = x_norm + tok * d_model;
            double* dst = &scratch.in_buf[(e * capacity + slot) * d_model];
            for (uint d = 0; d < d_model; d++) {
                dst[d] = src[d];
            }
        }
    }

    // 2. Execute each expert's SwiGLU FFN over its active token bucket
    for (uint e = 0; e < num_experts; e++) {
        uint cnt = rres.bucket_count[e];
        double* wg = &bank.w_gate[e * wg_stride];
        double* wu = &bank.w_up[e * wg_stride];
        double* wd = &bank.w_down[e * wd_stride];
        for (uint slot = 0; slot < cnt; slot++) {
            double* xin = &scratch.in_buf[(e * capacity + slot) * d_model];
            double* yout = &scratch.out_buf[(e * capacity + slot) * d_model];
            run_swiglu_token(xin, wg, wu, wd, &scratch.gate_vec[0], &scratch.up_vec[0], yout, d_model, d_ff);
        }
    }

    // 3. Gather & weighted merge back to token output tensor
    for (uint e = 0; e < num_experts; e++) {
        uint cnt = rres.bucket_count[e];
        for (uint slot = 0; slot < cnt; slot++) {
            uint tok = rres.bucket_token[e * capacity + slot];
            double w = rres.bucket_weight[e * capacity + slot];
            double* src = &scratch.out_buf[(e * capacity + slot) * d_model];
            double* dst = y_out + tok * d_model;
            for (uint d = 0; d < d_model; d++) {
                dst[d] += w * src[d];
            }
        }
    }
}
