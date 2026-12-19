#include "gs_types.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline float rng_f32(uint64_t *st) {
    uint32_t u = (uint32_t)(glorp_splitmix64(st) >> 40);
    return (float)u * (1.0f / 16777216.0f);
}

static void quat_from_normal(float nx, float ny, float nz,
                             float *qw, float *qx, float *qy, float *qz) {
    // Rotate +Z axis (0,0,1) to (nx,ny,nz)
    float len = sqrtf(nx * nx + ny * ny + nz * nz);
    if (len < 1e-8f) {
        *qw = 1.0f; *qx = 0.0f; *qy = 0.0f; *qz = 0.0f;
        return;
    }
    nx /= len; ny /= len; nz /= len;
    if (nz < -0.9999f) {
        *qw = 0.0f; *qx = 1.0f; *qy = 0.0f; *qz = 0.0f;
        return;
    }
    float w = 1.0f + nz;
    float x = -ny;
    float y = nx;
    float z = 0.0f;
    float inv = 1.0f / sqrtf(w * w + x * x + y * y);
    *qw = w * inv; *qx = x * inv; *qy = y * inv; *qz = z * inv;
}

static void fill_sh_material(Gaussian3D *g,
                             float br, float bg, float bb,
                             float spec_r, float spec_g, float spec_b,
                             float nx, float ny, float nz,
                             uint64_t *rng) {
    // Degree 0 DC coefficient: SH_C0 = 0.28209479177
    const float inv_c0 = 1.0f / 0.28209479177f;
    g->sh_r[0] = (br - 0.5f) * inv_c0;
    g->sh_g[0] = (bg - 0.5f) * inv_c0;
    g->sh_b[0] = (bb - 0.5f) * inv_c0;

    // Degree 1 directional shading lobe aligned with surface normal
    g->sh_r[1] = -0.30f * ny * spec_r;
    g->sh_r[2] =  0.35f * nz * spec_r;
    g->sh_r[3] = -0.30f * nx * spec_r;

    g->sh_g[1] = -0.30f * ny * spec_g;
    g->sh_g[2] =  0.35f * nz * spec_g;
    g->sh_g[3] = -0.30f * nx * spec_g;

    g->sh_b[1] = -0.30f * ny * spec_b;
    g->sh_b[2] =  0.35f * nz * spec_b;
    g->sh_b[3] = -0.30f * nx * spec_b;

    // Degree 2 & 3 anisotropic view-dependent micro-iridescence lobes
    for (uint32_t k = 4; k < GS_SH_COEFFS; ++k) {
        float amp = (k < 9) ? 0.16f : 0.09f;
        float s1 = (rng_f32(rng) * 2.0f - 1.0f) * amp;
        float s2 = (rng_f32(rng) * 2.0f - 1.0f) * amp;
        float s3 = (rng_f32(rng) * 2.0f - 1.0f) * amp;
        g->sh_r[k] = s1 * spec_r;
        g->sh_g[k] = s2 * spec_g;
        g->sh_b[k] = s3 * spec_b;
    }
}

void gs_generate_scene(Gaussian3D *out, uint32_t count) {
    uint64_t rng = 0x3D65597A1107F00DULL;
    const float two_pi = 6.28318530718f;
    uint32_t idx = 0;

    // 1. Twisted crystalline torus (35% of splats): tangent-aligned anisotropic surfels
    uint32_t torus_n = (count * 35u) / 100u;
    for (uint32_t i = 0; i < torus_n && idx < count; ++i, ++idx) {
        float u = rng_f32(&rng) * two_pi;
        float v = rng_f32(&rng) * two_pi;
        float R = 1.45f;
        float r = 0.46f + 0.08f * sinf(3.0f * u + 2.0f * v);
        float cu = cosf(u), su = sinf(u);
        float cv = cosf(v), sv = sinf(v);

        float px = (R + r * cv) * cu;
        float py = r * sv + 0.45f;
        float pz = (R + r * cv) * su;

        float nx = cv * cu;
        float ny = sv;
        float nz = cv * su;

        float nval = stb_perlin_noise3_seed(px * 1.4f, py * 1.4f, pz * 1.4f, 0, 0, 0, 17);
        Gaussian3D *g = &out[idx];
        g->px = px + nx * nval * 0.05f;
        g->py = py + ny * nval * 0.05f;
        g->pz = pz + nz * nval * 0.05f;
        g->sx = 0.075f + 0.035f * rng_f32(&rng);
        g->sy = 0.055f + 0.025f * rng_f32(&rng);
        g->sz = 0.018f + 0.008f * rng_f32(&rng); // flattened along normal
        quat_from_normal(nx, ny, nz, &g->qw, &g->qx, &g->qy, &g->qz);
        g->opacity = 0.72f + 0.24f * rng_f32(&rng);

        float br = 0.72f + 0.22f * sinf(u * 2.0f + nval * 2.0f);
        float bg = 0.42f + 0.30f * cosf(v + nval * 1.8f);
        float bb = 0.25f + 0.40f * (0.5f + 0.5f * nval);
        fill_sh_material(g, br, bg, bb, 0.85f, 0.70f, 0.45f, nx, ny, nz, &rng);
    }

    // 2. Perlin-displaced volumetric glowing nebula core (25% of splats)
    uint32_t neb_n = (count * 25u) / 100u;
    for (uint32_t i = 0; i < neb_n && idx < count; ++i, ++idx) {
        float cos_t = 1.0f - 2.0f * rng_f32(&rng);
        float sin_t = sqrtf(cos_t * cos_t < 1.0f ? 1.0f - cos_t * cos_t : 0.0f);
        float phi = rng_f32(&rng) * two_pi;
        float rad = 0.22f + 0.78f * powf(rng_f32(&rng), 0.65f);
        float dx = sin_t * cosf(phi);
        float dy = cos_t;
        float dz = sin_t * sinf(phi);

        float px = dx * rad * 1.15f;
        float py = dy * rad * 0.85f + 0.55f;
        float pz = dz * rad * 1.15f;
        float fbm = stb_perlin_noise3_seed(px * 2.2f, py * 2.2f, pz * 2.2f, 0, 0, 0, 42)
                  + 0.5f * stb_perlin_noise3_seed(px * 4.4f, py * 4.4f, pz * 4.4f, 0, 0, 0, 91);

        Gaussian3D *g = &out[idx];
        g->px = px + 0.16f * fbm * dx;
        g->py = py + 0.16f * fbm * dy;
        g->pz = pz + 0.16f * fbm * dz;
        g->sx = 0.09f + 0.08f * rng_f32(&rng);
        g->sy = 0.06f + 0.06f * rng_f32(&rng);
        g->sz = 0.05f + 0.04f * rng_f32(&rng);
        quat_from_normal(dx, dy, dz, &g->qw, &g->qx, &g->qy, &g->qz);
        g->opacity = 0.24f + 0.34f * (0.5f + 0.5f * fbm);

        float br = 0.20f + 0.45f * (0.5f + 0.5f * fbm);
        float bg = 0.52f + 0.35f * (1.0f - rad * 0.5f);
        float bb = 0.85f + 0.12f * sinf(phi * 2.0f);
        fill_sh_material(g, br, bg, bb, 0.40f, 0.75f, 0.95f, dx, dy, dz, &rng);
    }

    // 3. Three orbiting iridescent spheres (20% of splats)
    uint32_t sph_n = (count * 20u) / 100u;
    const float sc[3][3] = {
        {-2.15f, 0.35f, -0.85f},
        { 2.25f, 0.42f, -0.65f},
        { 0.10f, 1.55f, -1.65f}
    };
    const float scol[3][3] = {
        {0.18f, 0.78f, 0.55f},
        {0.86f, 0.28f, 0.52f},
        {0.32f, 0.56f, 0.94f}
    };
    for (uint32_t i = 0; i < sph_n && idx < count; ++i, ++idx) {
        uint32_t s = i % 3u;
        float u = rng_f32(&rng);
        float v = rng_f32(&rng);
        float cos_t = 1.0f - 2.0f * u;
        float sin_t = sqrtf(cos_t * cos_t < 1.0f ? 1.0f - cos_t * cos_t : 0.0f);
        float phi = v * two_pi;
        float nx = sin_t * cosf(phi);
        float ny = cos_t;
        float nz = sin_t * sinf(phi);
        float rad = 0.56f;

        Gaussian3D *g = &out[idx];
        g->px = sc[s][0] + nx * rad;
        g->py = sc[s][1] + ny * rad;
        g->pz = sc[s][2] + nz * rad;
        g->sx = 0.068f;
        g->sy = 0.068f;
        g->sz = 0.016f;
        quat_from_normal(nx, ny, nz, &g->qw, &g->qx, &g->qy, &g->qz);
        g->opacity = 0.84f + 0.14f * rng_f32(&rng);
        fill_sh_material(g, scol[s][0], scol[s][1], scol[s][2],
                         0.90f, 0.85f, 0.90f, nx, ny, nz, &rng);
    }

    // 4. Procedural Perlin terrain plaza floor (remaining splats)
    while (idx < count) {
        float x = (rng_f32(&rng) * 2.0f - 1.0f) * 4.2f;
        float z = (rng_f32(&rng) * 2.0f - 1.0f) * 4.2f;
        float n = stb_perlin_noise3_seed(x * 0.75f, 0.0f, z * 0.75f, 0, 0, 0, 7);
        float y = -0.88f + 0.14f * n;

        Gaussian3D *g = &out[idx];
        g->px = x;
        g->py = y;
        g->pz = z;
        g->sx = 0.16f + 0.06f * rng_f32(&rng);
        g->sy = 0.16f + 0.06f * rng_f32(&rng);
        g->sz = 0.024f;
        quat_from_normal(0.0f, 1.0f, 0.0f, &g->qw, &g->qx, &g->qy, &g->qz);
        g->opacity = 0.88f;

        int check = (((int)floorf(x * 1.1f) + (int)floorf(z * 1.1f)) & 1);
        float tone = check ? 0.42f : 0.62f;
        float br = tone + 0.10f * n;
        float bg = tone * 0.96f + 0.08f * n;
        float bb = tone * 0.92f + 0.05f * n;
        fill_sh_material(g, br, bg, bb, 0.25f, 0.25f, 0.25f, 0.0f, 1.0f, 0.0f, &rng);
        idx++;
    }
}
