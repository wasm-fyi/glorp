module sh_irradiance;

import math3d;
import cubemap;

extern(C) @nogc nothrow:

// 2nd-order real Spherical Harmonics (L=0, 1, 2 -> 9 RGB coefficients)
struct SH2Coeffs {
    Vec3[9] c;
}

// Ramamoorthi & Hanrahan (2001) real SH basis normalization constants
private enum float SH_C0 = 0.28209479177f; // 1 / (2 * sqrt(pi))
private enum float SH_C1 = 0.48860251190f; // sqrt(3 / (4 * pi))
private enum float SH_C2_0 = 1.09254843059f; // sqrt(15 / (4 * pi))
private enum float SH_C2_1 = 0.31539156525f; // sqrt(5 / (16 * pi))
private enum float SH_C2_2 = 0.54627421529f; // sqrt(15 / (16 * pi))

// Pre-convolved clamped cosine lobe A_l constants:
// A0 = pi, A1 = 2*pi/3, A2 = pi/4
private enum float A0 = PI;
private enum float A1 = (2.0f * PI) / 3.0f;
private enum float A2 = PI * 0.25f;

void eval_sh_basis(Vec3 n, out float[9] y) {
    y[0] = SH_C0;
    y[1] = SH_C1 * n.y;
    y[2] = SH_C1 * n.z;
    y[3] = SH_C1 * n.x;
    y[4] = SH_C2_0 * n.x * n.y;
    y[5] = SH_C2_0 * n.y * n.z;
    y[6] = SH_C2_1 * (3.0f * n.z * n.z - 1.0f);
    y[7] = SH_C2_0 * n.x * n.z;
    y[8] = SH_C2_2 * (n.x * n.x - n.y * n.y);
}

// Exact solid angle of a cubemap texel centered at (u, v) in [-1, 1]^2 with width du=dv=2/N:
// area_element = 4 / ((1 + u^2 + v^2)^1.5) * (du/2) * (dv/2)
// Wait: for u, v in [-1, 1], Jacobian from (u, v) to unit sphere is (1 + u^2 + v^2)^(-3/2).
// So dOmega = du * dv / (1 + u^2 + v^2)^(3/2).
pragma(inline, true)
float texel_solid_angle(float u, float v, float du) {
    float r2 = 1.0f + u * u + v * v;
    float denom = r2 * sqrt_f(r2);
    return (du * du) / denom;
}

double project_cubemap_to_sh(const ref Cubemap cm, out SH2Coeffs sh) {
    double[27] acc;
    for (int i = 0; i < 27; i++) acc[i] = 0.0;

    float du = 2.0f / cast(float)FACE_SIZE;
    double total_omega = 0.0;

    for (int f = 0; f < FACE_COUNT; f++) {
        for (int iy = 0; iy < FACE_SIZE; iy++) {
            float v = (cast(float)iy + 0.5f) * du - 1.0f;
            for (int ix = 0; ix < FACE_SIZE; ix++) {
                float u = (cast(float)ix + 0.5f) * du - 1.0f;
                Vec3 dir = face_uv_to_dir(cast(ubyte)f, u, v);
                double dw = cast(double)texel_solid_angle(u, v, du);
                total_omega += dw;

                Vec3 rad = cm.texels[cast(size_t)f * FACE_TEXELS + cast(size_t)iy * FACE_SIZE + cast(size_t)ix];
                float[9] y;
                eval_sh_basis(dir, y);

                for (int k = 0; k < 9; k++) {
                    double wy = dw * cast(double)y[k];
                    acc[k * 3 + 0] += cast(double)rad.x * wy;
                    acc[k * 3 + 1] += cast(double)rad.y * wy;
                    acc[k * 3 + 2] += cast(double)rad.z * wy;
                }
            }
        }
    }

    for (int k = 0; k < 9; k++) {
        sh.c[k] = Vec3(cast(float)acc[k * 3 + 0], cast(float)acc[k * 3 + 1], cast(float)acc[k * 3 + 2]);
    }
    return total_omega;
}

Vec3 eval_sh_irradiance(const ref SH2Coeffs sh, Vec3 n) {
    float[9] y;
    eval_sh_basis(n, y);

    Vec3 e = v3_scale(sh.c[0], A0 * y[0]);
    for (int k = 1; k <= 3; k++) {
        e = v3_add(e, v3_scale(sh.c[k], A1 * y[k]));
    }
    for (int k = 4; k <= 8; k++) {
        e = v3_add(e, v3_scale(sh.c[k], A2 * y[k]));
    }
    return Vec3(
        e.x > 0.0f ? e.x : 0.0f,
        e.y > 0.0f ? e.y : 0.0f,
        e.z > 0.0f ? e.z : 0.0f
    );
}

// Reference brute-force diffuse irradiance integration over all cubemap texels for verification
Vec3 eval_cubemap_irradiance_ref(const ref Cubemap cm, Vec3 n) {
    double rx = 0.0, ry = 0.0, rz = 0.0;
    float du = 2.0f / cast(float)FACE_SIZE;
    for (int f = 0; f < FACE_COUNT; f++) {
        for (int iy = 0; iy < FACE_SIZE; iy++) {
            float v = (cast(float)iy + 0.5f) * du - 1.0f;
            for (int ix = 0; ix < FACE_SIZE; ix++) {
                float u = (cast(float)ix + 0.5f) * du - 1.0f;
                Vec3 dir = face_uv_to_dir(cast(ubyte)f, u, v);
                float ndotl = v3_dot(n, dir);
                if (ndotl > 0.0f) {
                    double w = cast(double)texel_solid_angle(u, v, du) * cast(double)ndotl;
                    Vec3 rad = cm.texels[cast(size_t)f * FACE_TEXELS + cast(size_t)iy * FACE_SIZE + cast(size_t)ix];
                    rx += cast(double)rad.x * w;
                    ry += cast(double)rad.y * w;
                    rz += cast(double)rad.z * w;
                }
            }
        }
    }
    return Vec3(cast(float)rx, cast(float)ry, cast(float)rz);
}
