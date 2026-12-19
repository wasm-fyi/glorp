module math_simd;

import types;

alias Vec4f = float[<4>];

fn float abs_f32(float x) @inline {
    return x < 0.0 ? -x : x;
}

fn float clamp_f32(float x, float lo, float hi) @inline {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn int floor_i32(float x) @inline {
    int i = (int)x;
    return (x < (float)i) ? (i - 1) : i;
}

union FloatBits {
    float f;
    uint u;
}

fn float sqrt_f32(float x) @inline {
    if (x <= 0.0f) return 0.0f;
    // Fast IEEE-754 initial estimate + 4 Newton-Raphson iterations (exact to <1 ULP)
    FloatBits fb;
    fb.f = x;
    fb.u = (fb.u >> 1) + 0x1FC00000;
    float y = fb.f;
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    y = 0.5f * (y + x / y);
    return y;
}

fn uint xorshift32(uint* state) @inline {
    uint s = *state;
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    *state = s;
    return s;
}

fn float rand_unit(uint* state) @inline {
    return (float)(xorshift32(state) & 0xFFFF) * (1.0 / 65536.0);
}

fn ulong fnv1a64_u64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong fnv1a64_f32(ulong h, float f) @inline {
    int q = (int)(clamp_f32(f, -100000.0, 100000.0) * 1024.0);
    return fnv1a64_u64(h, (ulong)(uint)q);
}

// --------------------------------------------------------------------------
// SIMD128 (float[<4>]) MAC Grid & PCG Vector Kernels
// --------------------------------------------------------------------------

// dst[i] = a[i] - b[i] using 4-wide SIMD128 vectors (len must be divisible by 4)
fn void simd_sub(float* dst, float* a, float* b, uint len) {
    Vec4f* vd = (Vec4f*)dst;
    Vec4f* va = (Vec4f*)a;
    Vec4f* vb = (Vec4f*)b;
    uint n4 = len >> 2;
    for (uint i = 0; i < n4; i++) {
        vd[i] = va[i] - vb[i];
    }
}

// y[i] += alpha * x[i] using SIMD128
fn void simd_axpy(float* y, float* x, float alpha, uint len) {
    Vec4f* vy = (Vec4f*)y;
    Vec4f* vx = (Vec4f*)x;
    Vec4f va = { alpha, alpha, alpha, alpha };
    uint n4 = len >> 2;
    for (uint i = 0; i < n4; i++) {
        vy[i] = vy[i] + va * vx[i];
    }
}

// d[i] = z[i] + beta * d[i] using SIMD128
fn void simd_xpby(float* d, float* z, float beta, uint len) {
    Vec4f* vd = (Vec4f*)d;
    Vec4f* vz = (Vec4f*)z;
    Vec4f vb = { beta, beta, beta, beta };
    uint n4 = len >> 2;
    for (uint i = 0; i < n4; i++) {
        vd[i] = vz[i] + vb * vd[i];
    }
}

// z[i] = inv_diag[i] * r[i] (Jacobi preconditioner) using SIMD128
fn void simd_mul(float* dst, float* a, float* b, uint len) {
    Vec4f* vd = (Vec4f*)dst;
    Vec4f* va = (Vec4f*)a;
    Vec4f* vb = (Vec4f*)b;
    uint n4 = len >> 2;
    for (uint i = 0; i < n4; i++) {
        vd[i] = va[i] * vb[i];
    }
}

// Dot product sum_i a[i] * b[i] using SIMD128 horizontal reduction
fn float simd_dot(float* a, float* b, uint len) {
    Vec4f* va = (Vec4f*)a;
    Vec4f* vb = (Vec4f*)b;
    Vec4f acc0 = { 0.0, 0.0, 0.0, 0.0 };
    Vec4f acc1 = { 0.0, 0.0, 0.0, 0.0 };
    uint n4 = len >> 2;
    uint i = 0;
    while (i + 1 < n4) {
        acc0 = acc0 + va[i] * vb[i];
        acc1 = acc1 + va[i + 1] * vb[i + 1];
        i += 2;
    }
    if (i < n4) {
        acc0 = acc0 + va[i] * vb[i];
    }
    Vec4f s = acc0 + acc1;
    return (s[0] + s[1]) + (s[2] + s[3]);
}

// Apply constant acceleration delta (e.g. gravity * dt) across a MAC velocity array using SIMD128
fn void simd_add_scalar(float* dst, float delta, uint len) {
    Vec4f* vd = (Vec4f*)dst;
    Vec4f vdel = { delta, delta, delta, delta };
    uint n4 = len >> 2;
    for (uint i = 0; i < n4; i++) {
        vd[i] = vd[i] + vdel;
    }
}
