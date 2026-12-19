#include "shading.hpp"
#include "glorp_shim.h"

namespace {

struct SurfaceHit {
    float t;
    Vec3 pos;
    Vec3 normal;
    Vec3 albedo;
    float roughness;
    float metallic;
    bool hit;
};

static inline void intersect_sphere(
    const Vec3& ro, const Vec3& rd,
    const Vec3& c, float r,
    const Vec3& albedo, float rough, float metal,
    SurfaceHit& best
) {
    Vec3 oc = ro - c;
    float b = dot(oc, rd);
    float cval = dot(oc, oc) - r * r;
    float disc = b * b - cval;
    if (disc <= 0.0f) return;
    float sq = sqrtf(disc);
    float t = -b - sq;
    if (t > 0.25f && t < best.t) {
        best.t = t;
        best.pos = ro + rd * t;
        best.normal = normalize(best.pos - c);
        best.albedo = albedo;
        best.roughness = rough;
        best.metallic = metal;
        best.hit = true;
    }
}

static inline void intersect_plane(
    const Vec3& ro, const Vec3& rd,
    const Vec3& p0, const Vec3& n,
    const Vec3& albedo, float rough, float metal,
    SurfaceHit& best
) {
    float denom = dot(rd, n);
    if (fabsf(denom) < 1e-5f) return;
    float t = dot(p0 - ro, n) / denom;
    if (t > 0.25f && t < best.t) {
        best.t = t;
        best.pos = ro + rd * t;
        best.normal = denom < 0.0f ? n : n * -1.0f;
        best.albedo = albedo;
        best.roughness = rough;
        best.metallic = metal;
        best.hit = true;
    }
}

static inline Vec3 eval_pbr_light(
    const Light& l,
    const Vec3& vpos,
    const Vec3& vn,
    const Vec3& vdir,
    const Vec3& albedo,
    float roughness,
    float metallic
) {
    Vec3 to_l = l.view_pos - vpos;
    float d2 = dot(to_l, to_l);
    float r2 = l.radius * l.radius;
    if (d2 >= r2) return Vec3(0.0f, 0.0f, 0.0f);

    float dist = sqrtf(fmaxf_safe(1e-6f, d2));
    Vec3 L = to_l * (1.0f / dist);
    float ndotl = fmaxf_safe(0.0f, dot(vn, L));
    if (ndotl <= 0.0f) return Vec3(0.0f, 0.0f, 0.0f);

    // Smooth windowed distance attenuation (Karis / Unreal)
    float ratio = d2 / r2;
    float win = clampf(1.0f - ratio * ratio, 0.0f, 1.0f);
    float atten = (win * win) / (d2 + 0.35f);

    if (l.type == LIGHT_SPOT) {
        float cos_theta = dot(L * -1.0f, l.view_dir);
        float spot_t = clampf((cos_theta - l.cos_outer) / fmaxf_safe(1e-4f, l.cos_inner - l.cos_outer), 0.0f, 1.0f);
        atten *= spot_t * spot_t;
        if (atten <= 0.0f) return Vec3(0.0f, 0.0f, 0.0f);
    }

    // Cook-Torrance GGX microfacet BRDF
    Vec3 H = normalize(L + vdir);
    float ndotv = fmaxf_safe(1e-4f, dot(vn, vdir));
    float ndoth = fmaxf_safe(0.0f, dot(vn, H));
    float vdoth = fmaxf_safe(0.0f, dot(vdir, H));

    float a = roughness * roughness;
    float a2 = a * a;
    float denom_d = (ndoth * ndoth) * (a2 - 1.0f) + 1.0f;
    float D = a2 / fmaxf_safe(1e-5f, (float)M_PI * denom_d * denom_d);

    float k = (roughness + 1.0f);
    k = (k * k) * 0.125f;
    float gv = ndotv / (ndotv * (1.0f - k) + k);
    float gl = ndotl / (ndotl * (1.0f - k) + k);
    float G = gv * gl;

    Vec3 f0 = Vec3(0.04f, 0.04f, 0.04f) * (1.0f - metallic) + albedo * metallic;
    float fres = powf(clampf(1.0f - vdoth, 0.0f, 1.0f), 5.0f);
    Vec3 F = f0 + (Vec3(1.0f, 1.0f, 1.0f) - f0) * fres;

    Vec3 spec = F * (D * G / fmaxf_safe(1e-4f, 4.0f * ndotv * ndotl));
    Vec3 kd = (Vec3(1.0f, 1.0f, 1.0f) - F) * (1.0f - metallic);
    Vec3 diff = albedo * kd * (1.0f / (float)M_PI);

    return (diff + spec) * l.color * (ndotl * atten);
}

} // namespace

ShadeOutput render_clustered_forward(
    const Camera& cam,
    const ClusterGrid& grid,
    const Light* lights,
    uint32_t width,
    uint32_t height
) {
    uint8_t* rgb = (uint8_t*)glorp_malloc(width * height * 3);

    uint32_t shaded_pixels = 0;
    uint64_t light_evals = 0;
    double total_lum = 0.0;

    struct SphereObj { Vec3 c; float r; Vec3 col; float rough; float metal; };
    const SphereObj spheres[8] = {
        {Vec3(-2.2f, 1.1f, -5.0f), 1.1f, Vec3(0.86f, 0.30f, 0.25f), 0.22f, 0.85f},
        {Vec3( 2.4f, 1.3f, -7.5f), 1.3f, Vec3(0.28f, 0.72f, 0.88f), 0.18f, 0.90f},
        {Vec3( 0.0f, 0.9f, -11.0f), 0.9f, Vec3(0.92f, 0.82f, 0.36f), 0.30f, 0.95f},
        {Vec3(-3.4f, 1.5f, -15.5f), 1.5f, Vec3(0.68f, 0.68f, 0.74f), 0.45f, 0.20f},
        {Vec3( 3.1f, 1.4f, -21.0f), 1.4f, Vec3(0.32f, 0.82f, 0.46f), 0.35f, 0.15f},
        {Vec3(-1.2f, 1.6f, -28.0f), 1.6f, Vec3(0.84f, 0.44f, 0.78f), 0.25f, 0.80f},
        {Vec3( 1.8f, 1.2f, -36.0f), 1.2f, Vec3(0.75f, 0.75f, 0.75f), 0.50f, 0.10f},
        {Vec3( 0.0f, 2.0f, -48.0f), 2.0f, Vec3(0.90f, 0.65f, 0.35f), 0.20f, 0.90f},
    };

    for (uint32_t py = 0; py < height; py++) {
        // Note: cluster Y=0 is bottom (-1 NDC), pixel py=0 is top (+1 NDC)
        float ndc_y = 1.0f - 2.0f * ((float)py + 0.5f) / (float)height;
        uint32_t cy = (uint32_t)(((ndc_y * 0.5f + 0.5f)) * (float)CLUSTER_Y);
        if (cy >= CLUSTER_Y) cy = CLUSTER_Y - 1;

        for (uint32_t px = 0; px < width; px++) {
            float ndc_x = 2.0f * ((float)px + 0.5f) / (float)width - 1.0f;
            uint32_t cx = (px * CLUSTER_X) / width;
            if (cx >= CLUSTER_X) cx = CLUSTER_X - 1;

            Vec3 rd = normalize(
                cam.forward +
                cam.right * (ndc_x * cam.aspect * cam.tan_half_fov) +
                cam.up * (ndc_y * cam.tan_half_fov)
            );

            SurfaceHit hit;
            hit.t = cam.far_z;
            hit.hit = false;

            // Corridor floor, ceiling, left/right walls
            intersect_plane(cam.pos, rd, Vec3(0.0f, 0.0f, 0.0f), Vec3(0.0f, 1.0f, 0.0f), Vec3(0.55f, 0.56f, 0.58f), 0.62f, 0.05f, hit);
            intersect_plane(cam.pos, rd, Vec3(0.0f, 8.5f, 0.0f), Vec3(0.0f, -1.0f, 0.0f), Vec3(0.42f, 0.44f, 0.48f), 0.80f, 0.0f, hit);
            intersect_plane(cam.pos, rd, Vec3(-8.5f, 0.0f, 0.0f), Vec3(1.0f, 0.0f, 0.0f), Vec3(0.62f, 0.42f, 0.38f), 0.70f, 0.0f, hit);
            intersect_plane(cam.pos, rd, Vec3( 8.5f, 0.0f, 0.0f), Vec3(-1.0f, 0.0f, 0.0f), Vec3(0.38f, 0.52f, 0.65f), 0.70f, 0.0f, hit);

            for (int s = 0; s < 8; s++) {
                intersect_sphere(cam.pos, rd, spheres[s].c, spheres[s].r, spheres[s].col, spheres[s].rough, spheres[s].metal, hit);
            }

            Vec3 col(0.02f, 0.03f, 0.05f);
            if (hit.hit) {
                shaded_pixels++;
                Vec3 vpos = cam.world_to_view(hit.pos);
                Vec3 vn = cam.dir_world_to_view(hit.normal);
                Vec3 vdir = normalize(vpos * -1.0f);

                float depth_pos = fmaxf_safe(grid.z_near, -vpos.z);
                int cz_i = (int)((float)log((double)depth_pos) * grid.slice_scale + grid.slice_bias);
                uint32_t cz = (uint32_t)(cz_i < 0 ? 0 : (cz_i >= (int)CLUSTER_Z ? (int)CLUSTER_Z - 1 : cz_i));

                uint32_t cid = (cz * CLUSTER_Y + cy) * CLUSTER_X + cx;
                ClusterSpan span = grid.spans[cid];

                // Subtle ambient + clustered Forward+ light loop
                col = hit.albedo * Vec3(0.03f, 0.035f, 0.045f);
                for (uint32_t k = 0; k < span.count; k++) {
                    uint16_t lid = grid.light_indices[span.offset + k];
                    light_evals++;
                    col = col + eval_pbr_light(lights[lid], vpos, vn, vdir, hit.albedo, hit.roughness, hit.metallic);
                }
            }

            total_lum += (double)(col.x + col.y + col.z);

            auto encode = [](float v) -> uint8_t {
                float x = v / (1.0f + v);
                float g = powf(clampf(x, 0.0f, 1.0f), 1.0f / 2.2f);
                int q = (int)(g * 255.0f + 0.5f);
                return (uint8_t)(q < 0 ? 0 : (q > 255 ? 255 : q));
            };
            uint32_t off = (py * width + px) * 3;
            rgb[off + 0] = encode(col.x);
            rgb[off + 1] = encode(col.y);
            rgb[off + 2] = encode(col.z);
        }
    }

    return ShadeOutput{rgb, width, height, shaded_pixels, light_evals, total_lum};
}
