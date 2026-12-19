#include "rc3d.hpp"

namespace rc3d {

static inline v128_t load_interval(const CascadeLevel& lv, int ix, int iy, int iz, int d) {
    size_t idx = (((size_t)(iz * lv.ny + iy) * lv.nx + ix) * lv.n_dirs + d) * 4;
    return wasm_v128_load(&lv.intervals[idx]);
}

// Trilinearly sample 4 child angular bins from upper cascade `up` at world pos `p`
static inline v128_t sample_upper_probe_4dirs(const CascadeLevel& up, Vec3 p, int base_dir) {
    float fx = clampf((p.x - up.origin.x) / up.cell_size.x, 0.0f, (float)(up.nx - 1) - 1e-4f);
    float fy = clampf((p.y - up.origin.y) / up.cell_size.y, 0.0f, (float)(up.ny - 1) - 1e-4f);
    float fz = clampf((p.z - up.origin.z) / up.cell_size.z, 0.0f, (float)(up.nz - 1) - 1e-4f);

    int x0 = (int)floorf(fx); int x1 = x0 + 1 < up.nx ? x0 + 1 : x0;
    int y0 = (int)floorf(fy); int y1 = y0 + 1 < up.ny ? y0 + 1 : y0;
    int z0 = (int)floorf(fz); int z1 = z0 + 1 < up.nz ? z0 + 1 : z0;

    float tx = fx - (float)x0;
    float ty = fy - (float)y0;
    float tz = fz - (float)z0;

    v128_t acc = wasm_f32x4_splat(0.0f);
    const int xs[2] = {x0, x1};
    const int ys[2] = {y0, y1};
    const int zs[2] = {z0, z1};
    const float wxs[2] = {1.0f - tx, tx};
    const float wys[2] = {1.0f - ty, ty};
    const float wzs[2] = {1.0f - tz, tz};

    for (int kz = 0; kz < 2; ++kz) {
        for (int ky = 0; ky < 2; ++ky) {
            float wyz = wys[ky] * wzs[kz];
            for (int kx = 0; kx < 2; ++kx) {
                float w = wxs[kx] * wyz * 0.25f; // average 4 angular child bins
                v128_t vw = wasm_f32x4_splat(w);
                v128_t s0 = load_interval(up, xs[kx], ys[ky], zs[kz], base_dir + 0);
                v128_t s1 = load_interval(up, xs[kx], ys[ky], zs[kz], base_dir + 1);
                v128_t s2 = load_interval(up, xs[kx], ys[ky], zs[kz], base_dir + 2);
                v128_t s3 = load_interval(up, xs[kx], ys[ky], zs[kz], base_dir + 3);
                v128_t sum4 = wasm_f32x4_add(wasm_f32x4_add(s0, s1), wasm_f32x4_add(s2, s3));
                acc = wasm_f32x4_relaxed_madd(sum4, vw, acc);
            }
        }
    }
    return acc;
}

void merge_cascades_top_down(CascadeSystem* sys) {
    // Merge from cascade C-2 down to 0
    for (int c = NUM_CASCADES - 2; c >= 0; --c) {
        CascadeLevel& cur = sys->levels[c];
        const CascadeLevel& up = sys->levels[c + 1];

        for (int iz = 0; iz < cur.nz; ++iz) {
            float pz = cur.origin.z + (float)iz * cur.cell_size.z;
            for (int iy = 0; iy < cur.ny; ++iy) {
                float py = cur.origin.y + (float)iy * cur.cell_size.y;
                for (int ix = 0; ix < cur.nx; ++ix) {
                    float px = cur.origin.x + (float)ix * cur.cell_size.x;
                    Vec3 p = v3(px, py, pz);
                    size_t probe_base = ((size_t)(iz * cur.ny + iy) * cur.nx + ix) * cur.n_dirs * 4;

                    for (int d = 0; d < cur.n_dirs; ++d) {
                        size_t off = probe_base + (size_t)d * 4;
                        v128_t near_v = wasm_v128_load(&cur.intervals[off]);
                        float beta = cur.intervals[off + 3];
                        if (beta > 0.0f) {
                            v128_t far_v = sample_upper_probe_4dirs(up, p, d * 4);
                            v128_t vbeta = wasm_f32x4_splat(beta);
                            v128_t merged = wasm_f32x4_relaxed_madd(far_v, vbeta, near_v);
                            wasm_v128_store(&cur.intervals[off], merged);
                            sys->merges_done++;
                        }
                    }
                }
            }
        }
    }

    // Collapse cascade 0 angular bins into diffuse probe irradiance
    const CascadeLevel& c0 = sys->levels[0];
    float inv_dirs = 1.0f / (float)c0.n_dirs;
    for (int iz = 0; iz < c0.nz; ++iz) {
        for (int iy = 0; iy < c0.ny; ++iy) {
            for (int ix = 0; ix < c0.nx; ++ix) {
                size_t p_idx = (size_t)(iz * c0.ny + iy) * c0.nx + ix;
                Vec3 sum = v3(0, 0, 0);
                for (int d = 0; d < c0.n_dirs; ++d) {
                    size_t off = (p_idx * c0.n_dirs + d) * 4;
                    sum.x += c0.intervals[off + 0];
                    sum.y += c0.intervals[off + 1];
                    sum.z += c0.intervals[off + 2];
                }
                sys->probe_irradiance[p_idx] = vscale(sum, inv_dirs);
            }
        }
    }
}

Vec3 sample_cascade0_irradiance(const CascadeSystem* sys, Vec3 world_pos, Vec3 normal) {
    const CascadeLevel& c0 = sys->levels[0];
    Vec3 p = vadd(world_pos, vscale(normal, 0.14f));
    float fx = clampf((p.x - c0.origin.x) / c0.cell_size.x, 0.0f, (float)(c0.nx - 1) - 1e-4f);
    float fy = clampf((p.y - c0.origin.y) / c0.cell_size.y, 0.0f, (float)(c0.ny - 1) - 1e-4f);
    float fz = clampf((p.z - c0.origin.z) / c0.cell_size.z, 0.0f, (float)(c0.nz - 1) - 1e-4f);

    int x0 = (int)floorf(fx); int x1 = x0 + 1 < c0.nx ? x0 + 1 : x0;
    int y0 = (int)floorf(fy); int y1 = y0 + 1 < c0.ny ? y0 + 1 : y0;
    int z0 = (int)floorf(fz); int z1 = z0 + 1 < c0.nz ? z0 + 1 : z0;

    float tx = fx - (float)x0;
    float ty = fy - (float)y0;
    float tz = fz - (float)z0;

    // Cosine-weighted angular probe gather with trilinear spatial interpolation
    Vec3 dir_Cache[8];
    float dir_w[8];
    float w_norm = 0.0f;
    for (int d = 0; d < 8; ++d) {
        Vec3 dv = cascade_dir(0, d);
        float cw = clampf(vdot(normal, dv) * 0.5f + 0.5f, 0.05f, 1.0f);
        dir_w[d] = cw;
        w_norm += cw;
        (void)dir_Cache;
    }
    float inv_wn = 1.0f / w_norm;

    Vec3 irrad = v3(0, 0, 0);
    const int xs[2] = {x0, x1};
    const int ys[2] = {y0, y1};
    const int zs[2] = {z0, z1};
    const float wxs[2] = {1.0f - tx, tx};
    const float wys[2] = {1.0f - ty, ty};
    const float wzs[2] = {1.0f - tz, tz};

    for (int kz = 0; kz < 2; ++kz) {
        for (int ky = 0; ky < 2; ++ky) {
            float wyz = wys[ky] * wzs[kz];
            for (int kx = 0; kx < 2; ++kx) {
                float w = wxs[kx] * wyz;
                size_t p_idx = (size_t)(zs[kz] * c0.ny + ys[ky]) * c0.nx + xs[kx];
                Vec3 probe_c = v3(0, 0, 0);
                for (int d = 0; d < 8; ++d) {
                    size_t off = (p_idx * 8 + d) * 4;
                    float dw = dir_w[d] * inv_wn;
                    probe_c.x += c0.intervals[off + 0] * dw;
                    probe_c.y += c0.intervals[off + 1] * dw;
                    probe_c.z += c0.intervals[off + 2] * dw;
                }
                irrad = vadd(irrad, vscale(probe_c, w));
            }
        }
    }
    return irrad;
}

static inline uint8_t to_srgb_u8(float x) {
    if (x <= 0.0f) return 0;
    float num = x * (2.51f * x + 0.03f);
    float den = x * (2.43f * x + 0.59f) + 0.14f;
    float y = clampf(num / den, 0.0f, 1.0f);
    y = sqrtf(y);
    int iv = (int)(y * 255.0f + 0.5f);
    if (iv < 0) iv = 0;
    if (iv > 255) iv = 255;
    return (uint8_t)iv;
}

void render_final_view(const Scene* scene, const CascadeSystem* sys, int w, int h, uint8_t* rgba_out, uint64_t* out_primary_hits) {
    Vec3 eye = v3(0.0f, 1.48f, 3.60f);
    Vec3 target = v3(0.0f, 1.15f, -0.8f);
    Vec3 forward = vnorm(vsub(target, eye));
    Vec3 right = vnorm(vcross(forward, v3(0, 1, 0)));
    Vec3 up = vnorm(vcross(right, forward));
    float aspect = (float)w / (float)h;
    float fov_scale = 0.72f;

    uint64_t hits = 0;
    for (int py = 0; py < h; ++py) {
        float ndc_y = 1.0f - 2.0f * ((float)py + 0.5f) / (float)h;
        for (int px = 0; px < w; ++px) {
            float ndc_x = (2.0f * ((float)px + 0.5f) / (float)w - 1.0f) * aspect;
            Vec3 dir = vnorm(vadd(forward, vadd(vscale(right, ndc_x * fov_scale), vscale(up, ndc_y * fov_scale))));
            Ray r = make_ray(eye, dir);
            HitInfo hi = trace_scene(scene, r, 1e-3f, 30.0f, nullptr);

            Vec3 col = v3(0.04f, 0.06f, 0.10f);
            if (hi.hit) {
                hits++;
                if (hi.emission.x > 0.0f || hi.emission.y > 0.0f || hi.emission.z > 0.0f) {
                    col = hi.emission;
                } else {
                    Vec3 gi = sample_cascade0_irradiance(sys, hi.pos, hi.normal);
                    col = vmul(hi.albedo, gi);
                }
            }

            size_t off = (size_t)(py * w + px) * 4;
            rgba_out[off + 0] = to_srgb_u8(col.x);
            rgba_out[off + 1] = to_srgb_u8(col.y);
            rgba_out[off + 2] = to_srgb_u8(col.z);
            rgba_out[off + 3] = 255;
        }
    }
    *out_primary_hits = hits;
}

} // namespace rc3d
