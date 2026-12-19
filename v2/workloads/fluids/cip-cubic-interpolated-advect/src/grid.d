module grid;

import core.simd;

extern(C) @nogc nothrow:

enum uint N = 64;
enum uint CELLS = N * N;
enum float DX = 1.0f / cast(float)N;
enum float INV_DX = cast(float)N;
enum float PI_F = 3.14159265358979323846f;

struct CIPGrid {
    align(16) float[CELLS] f = 0.0f;
    align(16) float[CELLS] gx = 0.0f;
    align(16) float[CELLS] gy = 0.0f;
    align(16) float[CELLS] fNext = 0.0f;
    align(16) float[CELLS] gxNext = 0.0f;
    align(16) float[CELLS] gyNext = 0.0f;
    align(16) float[CELLS] u = 0.0f;
    align(16) float[CELLS] v = 0.0f;
}

float clampF(float x, float lo, float hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

float sinApprox(float x) {
    // Range reduction to [-pi, pi]
    enum float TWO_PI = 6.28318530717958647692f;
    enum float INV_TWO_PI = 1.0f / TWO_PI;
    float k = cast(int)(x * INV_TWO_PI + (x >= 0.0f ? 0.5f : -0.5f));
    x -= k * TWO_PI;
    if (x > 1.57079632679f) x = PI_F - x;
    else if (x < -1.57079632679f) x = -PI_F - x;
    float x2 = x * x;
    return x * (1.0f + x2 * (-0.166666667f + x2 * (0.0083333333f - 0.0001984127f * x2)));
}

float cosApprox(float x) {
    return sinApprox(x + 1.57079632679f);
}

float expNegApprox(float x) {
    // Accurate Padé/polynomial for x >= 0 -> exp(-x)
    if (x <= 0.0f) return 1.0f;
    if (x > 24.0f) return 0.0f;
    // exp(-x) = (1 - x/2n)^(2n) via 6 squarings (n=32, 64 steps)
    float s = 1.0f - x * (1.0f / 64.0f);
    if (s < 0.0f) s = 0.0f;
    s *= s; // ^2
    s *= s; // ^4
    s *= s; // ^8
    s *= s; // ^16
    s *= s; // ^32
    s *= s; // ^64
    return s;
}

/// Initializes a composite Zalesak slotted disk + sharp sub-cell Gaussian twin-peak profile
/// and computes exact initial analytical spatial derivatives gx = df/dx, gy = df/dy.
void initScalarProfile(CIPGrid* g) {
    for (uint j = 0; j < N; j++) {
        float y = (cast(float)j + 0.5f) * DX;
        for (uint i = 0; i < N; i++) {
            float x = (cast(float)i + 0.5f) * DX;
            uint idx = j * N + i;

            // 1. Smoothly regularized Zalesak slotted disk centered at (0.50, 0.72)
            float dx0 = x - 0.50f;
            float dy0 = y - 0.72f;
            float r2_0 = dx0 * dx0 + dy0 * dy0;
            float r0 = (r2_0 > 1e-12f) ? (r2_0 / 0.16f) : 0.0f; // squared normalized radius
            // Soft Heaviside profile: 1 / (1 + exp(k*(r^2 - R^2)))
            float disk = 0.0f;
            float diskGx = 0.0f;
            float diskGy = 0.0f;
            float arg = (r2_0 - 0.0225f) * 320.0f; // R = 0.15
            if (arg < 18.0f) {
                float e = arg <= 0.0f ? expNegApprox(-arg) : expNegApprox(arg);
                float sig = arg <= 0.0f ? (1.0f / (1.0f + e)) : (e / (1.0f + e));
                // Cut vertical slot: |x - 0.50| < 0.032 and y < 0.75
                bool inSlot = (dx0 > -0.032f && dx0 < 0.032f && y < 0.75f);
                if (!inSlot) {
                    disk = sig;
                    float dsig = -640.0f * sig * (1.0f - sig);
                    diskGx = dsig * dx0;
                    diskGy = dsig * dy0;
                }
            }

            // 2. Sharp narrow sub-cell Gaussian peak 1 at (0.30, 0.34)
            float dx1 = x - 0.30f;
            float dy1 = y - 0.34f;
            float g1 = expNegApprox((dx1 * dx1 + dy1 * dy1) * 180.0f);
            float g1Gx = -360.0f * dx1 * g1;
            float g1Gy = -360.0f * dy1 * g1;

            // 3. Sharp elliptical ridge peak 2 at (0.70, 0.36)
            float dx2 = x - 0.70f;
            float dy2 = y - 0.36f;
            float g2 = 0.85f * expNegApprox((dx2 * dx2 * 220.0f + dy2 * dy2 * 95.0f));
            float g2Gx = -440.0f * dx2 * g2;
            float g2Gy = -190.0f * dy2 * g2;

            g.f[idx] = disk + g1 + g2;
            g.gx[idx] = diskGx + g1Gx + g2Gx;
            g.gy[idx] = diskGy + g1Gy + g2Gy;
        }
    }
}

/// Sets either solid-body rotation or time-periodic Rider-Kothe vortex deformation flow.
void setVelocityField(CIPGrid* g, float timeCos, bool vortexMode) {
    if (!vortexMode) {
        // Solid-body rotation around (0.5, 0.5) with angular speed omega = 2*pi
        enum float OMEGA = 6.283185307179586f;
        for (uint j = 0; j < N; j++) {
            float y = (cast(float)j + 0.5f) * DX;
            float vyBase = -(y - 0.5f) * OMEGA;
            for (uint i = 0; i < N; i++) {
                float x = (cast(float)i + 0.5f) * DX;
                uint idx = j * N + i;
                g.u[idx] = vyBase;
                g.v[idx] = (x - 0.5f) * OMEGA;
            }
        }
    } else {
        // Rider-Kothe incompressible single-vortex shear flow
        for (uint j = 0; j < N; j++) {
            float y = (cast(float)j + 0.5f) * DX;
            float sy = sinApprox(PI_F * y);
            float s2y = sinApprox(2.0f * PI_F * y);
            for (uint i = 0; i < N; i++) {
                float x = (cast(float)i + 0.5f) * DX;
                float sx = sinApprox(PI_F * x);
                float s2x = sinApprox(2.0f * PI_F * x);
                uint idx = j * N + i;
                g.u[idx] = -sx * sx * s2y * timeCos;
                g.v[idx] = s2x * sy * sy * timeCos;
            }
        }
    }
}

struct GridDiagnostics {
    float mass;
    float peak;
    float energy;
    float gradEnergy;
}

/// Uses explicit 4-lane SIMD128 accumulation to measure mass, peak, L2 energy, and gradient energy.
GridDiagnostics computeDiagnosticsSIMD(const CIPGrid* g) {
    float4 vMass = [0.0f, 0.0f, 0.0f, 0.0f];
    float4 vEnergy = [0.0f, 0.0f, 0.0f, 0.0f];
    float4 vGrad = [0.0f, 0.0f, 0.0f, 0.0f];
    float peak = -1e9f;

    for (uint idx = 0; idx < CELLS; idx += 4) {
        float4 vf = *cast(const float4*)(&g.f[idx]);
        float4 vgx = *cast(const float4*)(&g.gx[idx]);
        float4 vgy = *cast(const float4*)(&g.gy[idx]);
        vMass += vf;
        vEnergy += vf * vf;
        vGrad += vgx * vgx + vgy * vgy;

        for (uint lane = 0; lane < 4; lane++) {
            float fv = g.f[idx + lane];
            if (fv > peak) peak = fv;
        }
    }

    float area = DX * DX;
    GridDiagnostics d;
    d.mass = (vMass[0] + vMass[1] + vMass[2] + vMass[3]) * area;
    d.energy = (vEnergy[0] + vEnergy[1] + vEnergy[2] + vEnergy[3]) * area;
    d.gradEnergy = (vGrad[0] + vGrad[1] + vGrad[2] + vGrad[3]) * area;
    d.peak = peak;
    return d;
}
