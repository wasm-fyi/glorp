module kan_layer;

import types;
import bspline;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    float rt_siluf(float x);
    float rt_dot_f32(const(float)* a, const(float)* b, size_t n);
    float rt_sqrtf(float x);
}

void initKanLayer(ref KanLayer layer, size_t in_dim, size_t out_dim, size_t g, ulong seed) {
    layer.in_dim = in_dim;
    layer.out_dim = out_dim;
    layer.grid_intervals = g;
    layer.num_basis = g + SPLINE_ORDER;
    layer.num_knots = g + 2 * SPLINE_ORDER + 1;

    for (size_t i = 0; i < in_dim; i++) {
        buildUniformExtendedKnots(&layer.knots[i * MAX_KNOTS], g, -1.5f, 1.5f);
    }

    ulong rng = seed;
    float nextRand(float s) {
        rng += 0x9E3779B97F4A7C15UL;
        ulong z = rng;
        z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
        z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
        z ^= (z >> 31);
        float u = cast(float)(z & 0xFFFFUL) / 65535.0f;
        return (u * 2.0f - 1.0f) * s;
    }

    float base_s = 1.0f / rt_sqrtf(cast(float)in_dim);
    float spline_s = 0.35f / rt_sqrtf(cast(float)(in_dim * layer.num_basis));

    for (size_t j = 0; j < out_dim; j++) {
        for (size_t i = 0; i < in_dim; i++) {
            size_t edge = j * MAX_DIM + i;
            layer.scale_base[edge] = base_s * (0.6f + 0.4f * nextRand(1.0f));
            layer.scale_spline[edge] = 0.75f + nextRand(0.25f);
            size_t c_base = (j * MAX_DIM + i) * MAX_BASIS;
            for (size_t m = 0; m < layer.num_basis; m++) {
                layer.coeff[c_base + m] = nextRand(spline_s);
            }
        }
    }
}

float kanForwardLayer(ref const(KanLayer) layer, const(float)* x_batch,
                      float* y_batch, size_t batch_size, float* basis_cache) {
    const size_t nb = layer.num_basis;

    // Precompute B-spline basis values for all (sample, input_dim)
    for (size_t b = 0; b < batch_size; b++) {
        for (size_t i = 0; i < layer.in_dim; i++) {
            float x = x_batch[b * layer.in_dim + i];
            float* dst = &basis_cache[(b * MAX_DIM + i) * MAX_BASIS];
            evalBsplineBasis(&layer.knots[i * MAX_KNOTS], layer.grid_intervals, x, dst);
        }
    }

    float reg_l1 = 0.0f;
    for (size_t b = 0; b < batch_size; b++) {
        const(float)* xb = &x_batch[b * layer.in_dim];
        float* yb = &y_batch[b * layer.out_dim];
        for (size_t j = 0; j < layer.out_dim; j++) {
            float acc = 0.0f;
            for (size_t i = 0; i < layer.in_dim; i++) {
                size_t edge = j * MAX_DIM + i;
                const(float)* bas = &basis_cache[(b * MAX_DIM + i) * MAX_BASIS];
                const(float)* c_ptr = &layer.coeff[edge * MAX_BASIS];

                float sp_val = rt_dot_f32(bas, c_ptr, nb);
                float base_val = rt_siluf(xb[i]);
                float phi = layer.scale_base[edge] * base_val + layer.scale_spline[edge] * sp_val;
                acc += phi;
                reg_l1 += (phi >= 0.0f) ? phi : -phi;
            }
            yb[j] = acc;
        }
    }
    return reg_l1 / cast(float)(batch_size * layer.out_dim);
}
