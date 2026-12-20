module rk4_solver;

import core.simd : float4;
import spectral_ops;

extern (C) @nogc nothrow:

struct Rk4Workspace {
    KissCpx[N2] w_hat;
    KissCpx[N2] w_stage;
    KissCpx[N2] k1;
    KissCpx[N2] k2;
    KissCpx[N2] k3;
    KissCpx[N2] k4;
    float[N2] w_phys;
}

// SIMD128 linear vector stage update: dst = a + scale * b over N2 complex numbers (2*N2 floats)
private void vecAddScaled(KissCpx* dst, const(KissCpx)* a, const(KissCpx)* b, float scale) {
    float4* pd = cast(float4*) dst;
    const(float4)* pa = cast(const(float4)*) a;
    const(float4)* pb = cast(const(float4)*) b;
    float4 vs = scale;
    enum uint NV = (N2 * 2) / 4;
    for (uint i = 0; i < NV; i++) {
        pd[i] = pa[i] + vs * pb[i];
    }
}

void rk4Step(
    SpectralContext* ctx,
    Rk4Workspace* ws,
    float dt,
    float nu4,
    float ekman
) {
    // Stage 1: k1 = RHS(w)
    computeVorticityRhs(ctx, ws.w_hat.ptr, ws.k1.ptr, nu4, ekman);

    // Stage 2: k2 = RHS(w + 0.5*dt*k1)
    vecAddScaled(ws.w_stage.ptr, ws.w_hat.ptr, ws.k1.ptr, 0.5f * dt);
    computeVorticityRhs(ctx, ws.w_stage.ptr, ws.k2.ptr, nu4, ekman);

    // Stage 3: k3 = RHS(w + 0.5*dt*k2)
    vecAddScaled(ws.w_stage.ptr, ws.w_hat.ptr, ws.k2.ptr, 0.5f * dt);
    computeVorticityRhs(ctx, ws.w_stage.ptr, ws.k3.ptr, nu4, ekman);

    // Stage 4: k4 = RHS(w + dt*k3)
    vecAddScaled(ws.w_stage.ptr, ws.w_hat.ptr, ws.k3.ptr, dt);
    computeVorticityRhs(ctx, ws.w_stage.ptr, ws.k4.ptr, nu4, ekman);

    // Combine: w_hat += (dt / 6) * (k1 + 2*k2 + 2*k3 + k4) using SIMD128
    float4* pw = cast(float4*) ws.w_hat.ptr;
    const(float4)* pk1 = cast(const(float4)*) ws.k1.ptr;
    const(float4)* pk2 = cast(const(float4)*) ws.k2.ptr;
    const(float4)* pk3 = cast(const(float4)*) ws.k3.ptr;
    const(float4)* pk4 = cast(const(float4)*) ws.k4.ptr;
    float dt6 = dt * (1.0f / 6.0f);
    float4 vdt6 = dt6;
    float4 v2 = 2.0f;
    enum uint NV = (N2 * 2) / 4;
    for (uint i = 0; i < NV; i++) {
        pw[i] = pw[i] + vdt6 * (pk1[i] + v2 * pk2[i] + v2 * pk3[i] + pk4[i]);
    }
}

// Seeds a broadband McWilliams (1984) 2D turbulent vorticity spectrum peaked around k0
void initMcWilliamsTurbulence(SpectralContext* ctx, Rk4Workspace* ws, float k0, float amp, ulong seed) {
    ulong rng = seed;
    for (uint i = 0; i < N2; i++) {
        ws.w_hat[i] = KissCpx(0.0f, 0.0f);
    }

    // Populate physical field with random Fourier modes then transform for exact Hermitian symmetry
    for (uint y = 0; y < N; y++) {
        float kyy = ctx.ky[y];
        for (uint x = 0; x < N; x++) {
            uint idx = y * N + x;
            float kxx = ctx.kx[x];
            float kk = ctx.k2[idx];
            if (kk <= 0.0f || ctx.dealias_mask[idx] == 0) continue;

            float k = cast(float) d_sqrt(cast(double) kk);
            // McWilliams energy-peak spectral shape: E(k) ~ k^4 / (k^2 + k0^2)^3 -> |w(k)| ~ sqrt(k * E(k))
            float ratio = k / k0;
            float mag = amp * (ratio * ratio) / ((1.0f + ratio * ratio) * (1.0f + ratio * ratio));

            rng ^= rng >> 12;
            rng ^= rng << 25;
            rng ^= rng >> 27;
            ulong r = rng * 0x2545F4914F6CDD1DUL;
            double phase = (cast(double)(r & 0xFFFF) / 65536.0) * 6.28318530718;

            ws.w_stage[idx] = KissCpx(mag * cast(float) cos(phase) * N2, mag * cast(float) sin(phase) * N2);
        }
    }
    // Project to real physical space and re-transform so Hermitian symmetry is exact
    fft2dInverse(ctx, ws.w_stage.ptr, ctx.cpx_tmp.ptr);
    for (uint i = 0; i < N2; i++) {
        ws.w_phys[i] = ctx.cpx_tmp[i].r;
        ctx.cpx_tmp[i] = KissCpx(ws.w_phys[i], 0.0f);
    }
    fft2dForward(ctx, ctx.cpx_tmp.ptr, ws.w_hat.ptr);
    applyDealiasMask(ctx, ws.w_hat.ptr);
}

// Seeds a periodic double-shear jet (Kelvin-Helmholtz vortex roll-up benchmark)
void initDoubleShearLayer(SpectralContext* ctx, Rk4Workspace* ws) {
    enum double TAU = 6.28318530718;
    for (uint y = 0; y < N; y++) {
        double py = (cast(double) y / cast(double) N) * TAU;
        // Two thin counter-rotating shear sheets perturbed by sin(2x)
        double dy1 = (py - 1.5707963) * 5.0;
        double dy2 = (py - 4.7123889) * 5.0;
        double sheet = 14.0 * exp(-dy1 * dy1) - 14.0 * exp(-dy2 * dy2);
        for (uint x = 0; x < N; x++) {
            double px = (cast(double) x / cast(double) N) * TAU;
            double pert = 1.6 * sin(2.0 * px) + 0.7 * cos(3.0 * px + 0.4);
            ws.w_phys[y * N + x] = cast(float) (sheet + pert);
            ctx.cpx_tmp[y * N + x] = KissCpx(ws.w_phys[y * N + x], 0.0f);
        }
    }
    fft2dForward(ctx, ctx.cpx_tmp.ptr, ws.w_hat.ptr);
    applyDealiasMask(ctx, ws.w_hat.ptr);
}
