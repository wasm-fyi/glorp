module kernels;

import graph;
import math_ops;

extern(C) @nogc nothrow:

private const(float)* tensor_ptr_ro(const ComputeGraph* g, ubyte* arena, const(float)* weights,
                                    int tid, bool use_arena) {
    const TensorDesc* td = &g.tensors[tid];
    if (td.is_weight) {
        return weights + td.weight_offset;
    }
    uint off = use_arena ? td.arena_offset : td.naive_offset;
    return cast(const(float)*)(arena + off);
}

private float* tensor_ptr_rw(const ComputeGraph* g, ubyte* arena, int tid, bool use_arena) {
    const TensorDesc* td = &g.tensors[tid];
    uint off = use_arena ? td.arena_offset : td.naive_offset;
    return cast(float*)(arena + off);
}

private void run_conv2d(const(float)* x, const(float)* w, const(float)* b, float* y,
                        uint c_in, uint h_in, uint w_in,
                        uint c_out, uint h_out, uint w_out,
                        uint k_size, uint stride, uint pad, uint groups) {
    uint c_per_group_in = c_in / groups;
    uint c_per_group_out = c_out / groups;

    for (uint oc = 0; oc < c_out; oc++) {
        uint grp = oc / c_per_group_out;
        uint ic_start = grp * c_per_group_in;
        float bias = b !is null ? b[oc] : 0.0f;

        for (uint oy = 0; oy < h_out; oy++) {
            for (uint ox = 0; ox < w_out; ox++) {
                float acc = bias;
                for (uint ic_loc = 0; ic_loc < c_per_group_in; ic_loc++) {
                    uint ic = ic_start + ic_loc;
                    for (uint ky = 0; ky < k_size; ky++) {
                        int iy = cast(int)(oy * stride + ky) - cast(int)pad;
                        if (iy < 0 || iy >= cast(int)h_in) continue;
                        for (uint kx = 0; kx < k_size; kx++) {
                            int ix = cast(int)(ox * stride + kx) - cast(int)pad;
                            if (ix < 0 || ix >= cast(int)w_in) continue;
                            uint x_idx = (ic * h_in + cast(uint)iy) * w_in + cast(uint)ix;
                            uint w_idx = ((oc * c_per_group_in + ic_loc) * k_size + ky) * k_size + kx;
                            acc += x[x_idx] * w[w_idx];
                        }
                    }
                }
                y[(oc * h_out + oy) * w_out + ox] = acc;
            }
        }
    }
}

private void run_bn_silu(const(float)* x, const(float)* params, float* y, uint c, uint hw) {
    /* params layout per channel: [scale[C], bias[C]] pre-folded BN affine */
    const(float)* scale = params;
    const(float)* shift = params + c;
    for (uint ch = 0; ch < c; ch++) {
        float sc = scale[ch];
        float sh = shift[ch];
        uint base = ch * hw;
        for (uint i = 0; i < hw; i++) {
            float v = x[base + i] * sc + sh;
            y[base + i] = ml_siluf(v);
        }
    }
}

private void run_maxpool2x2(const(float)* x, float* y, uint c, uint h_in, uint w_in,
                            uint h_out, uint w_out) {
    for (uint ch = 0; ch < c; ch++) {
        for (uint oy = 0; oy < h_out; oy++) {
            for (uint ox = 0; ox < w_out; ox++) {
                uint iy = oy * 2u;
                uint ix = ox * 2u;
                float m0 = x[(ch * h_in + iy) * w_in + ix];
                float m1 = x[(ch * h_in + iy) * w_in + ix + 1u];
                float m2 = x[(ch * h_in + iy + 1u) * w_in + ix];
                float m3 = x[(ch * h_in + iy + 1u) * w_in + ix + 1u];
                float m01 = m0 > m1 ? m0 : m1;
                float m23 = m2 > m3 ? m2 : m3;
                y[(ch * h_out + oy) * w_out + ox] = m01 > m23 ? m01 : m23;
            }
        }
    }
}

private void run_residual_add(const(float)* a, const(float)* b, float* y, uint n) {
    for (uint i = 0; i < n; i++) y[i] = a[i] + b[i];
}

private void run_concat(const(float)* a, uint na, const(float)* b, uint nb, float* y) {
    for (uint i = 0; i < na; i++) y[i] = a[i];
    for (uint i = 0; i < nb; i++) y[na + i] = b[i];
}

private void run_global_avg_pool(const(float)* x, float* y, uint c, uint hw) {
    float inv = 1.0f / cast(float)hw;
    for (uint ch = 0; ch < c; ch++) {
        float sum = 0.0f;
        uint base = ch * hw;
        for (uint i = 0; i < hw; i++) sum += x[base + i];
        y[ch] = sum * inv;
    }
}

private void run_gemm(const(float)* x, const(float)* w, const(float)* b, float* y,
                      uint k_in, uint n_out, ubyte apply_relu) {
    for (uint o = 0; o < n_out; o++) {
        float acc = b !is null ? b[o] : 0.0f;
        const(float)* w_row = w + o * k_in;
        for (uint i = 0; i < k_in; i++) {
            acc += x[i] * w_row[i];
        }
        if (apply_relu && acc < 0.0f) acc = 0.0f;
        y[o] = acc;
    }
}

private void run_layernorm(const(float)* x, const(float)* params, float* y, uint n) {
    float mean = 0.0f;
    for (uint i = 0; i < n; i++) mean += x[i];
    mean /= cast(float)n;

    float var = 0.0f;
    for (uint i = 0; i < n; i++) {
        float d = x[i] - mean;
        var += d * d;
    }
    var /= cast(float)n;
    float inv_std = 1.0f / ml_sqrtf(var + 1e-5f);

    const(float)* gamma = params;
    const(float)* beta = params + n;
    for (uint i = 0; i < n; i++) {
        y[i] = (x[i] - mean) * inv_std * gamma[i] + beta[i];
    }
}

private void run_softmax(const(float)* x, float* y, uint n) {
    float mx = x[0];
    for (uint i = 1; i < n; i++) {
        if (x[i] > mx) mx = x[i];
    }
    float sum = 0.0f;
    for (uint i = 0; i < n; i++) {
        float e = ml_expf(x[i] - mx);
        y[i] = e;
        sum += e;
    }
    float inv = 1.0f / sum;
    for (uint i = 0; i < n; i++) y[i] *= inv;
}

void execute_graph(const ComputeGraph* g, ubyte* arena, const(float)* weights, bool use_arena) {
    for (uint step = 0; step < g.topo_len; step++) {
        const OpNode* op = &g.ops[g.topo_order[step]];
        const TensorDesc* in0 = &g.tensors[op.inputs[0]];
        const TensorDesc* out_t = &g.tensors[op.output];
        const(float)* x0 = tensor_ptr_ro(g, arena, weights, op.inputs[0], use_arena);
        float* y = tensor_ptr_rw(g, arena, op.output, use_arena);

        final switch (op.kind) {
            case OpKind.CONV2D: {
                const(float)* w = tensor_ptr_ro(g, arena, weights, op.weight_tensor, use_arena);
                const(float)* b = op.bias_tensor >= 0
                    ? tensor_ptr_ro(g, arena, weights, op.bias_tensor, use_arena)
                    : null;
                run_conv2d(x0, w, b, y, in0.c, in0.h, in0.w,
                           out_t.c, out_t.h, out_t.w,
                           op.k_size, op.stride, op.pad, op.groups);
                break;
            }
            case OpKind.BATCH_NORM_SILU: {
                const(float)* params = tensor_ptr_ro(g, arena, weights, op.weight_tensor, use_arena);
                run_bn_silu(x0, params, y, in0.c, in0.h * in0.w);
                break;
            }
            case OpKind.MAX_POOL_2X2: {
                run_maxpool2x2(x0, y, in0.c, in0.h, in0.w, out_t.h, out_t.w);
                break;
            }
            case OpKind.RESIDUAL_ADD: {
                const(float)* x1 = tensor_ptr_ro(g, arena, weights, op.inputs[1], use_arena);
                run_residual_add(x0, x1, y, out_t.num_elems);
                break;
            }
            case OpKind.CHANNEL_CONCAT: {
                const TensorDesc* in1 = &g.tensors[op.inputs[1]];
                const(float)* x1 = tensor_ptr_ro(g, arena, weights, op.inputs[1], use_arena);
                run_concat(x0, in0.num_elems, x1, in1.num_elems, y);
                break;
            }
            case OpKind.GLOBAL_AVG_POOL: {
                run_global_avg_pool(x0, y, in0.c, in0.h * in0.w);
                break;
            }
            case OpKind.GEMM: {
                const(float)* w = tensor_ptr_ro(g, arena, weights, op.weight_tensor, use_arena);
                const(float)* b = op.bias_tensor >= 0
                    ? tensor_ptr_ro(g, arena, weights, op.bias_tensor, use_arena)
                    : null;
                run_gemm(x0, w, b, y, in0.num_elems, out_t.num_elems, op.apply_relu);
                break;
            }
            case OpKind.LAYERNORM: {
                const(float)* params = tensor_ptr_ro(g, arena, weights, op.weight_tensor, use_arena);
                run_layernorm(x0, params, y, out_t.num_elems);
                break;
            }
            case OpKind.SOFTMAX: {
                run_softmax(x0, y, out_t.num_elems);
                break;
            }
        }
    }
}
