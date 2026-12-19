#include "rc3d.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace rc3d {

void init_cascades(CascadeSystem* sys) {
    memset(sys, 0, sizeof(*sys));
    const int dims[NUM_CASCADES][3] = {
        {12, 8, 12},
        { 6, 4,  6},
        { 3, 2,  3},
        { 2, 2,  2}
    };
    const int dirs[NUM_CASCADES] = { 8, 32, 128, 512 };
    const float t_mins[NUM_CASCADES] = { 0.01f, 0.36f, 1.10f, 2.60f };
    const float t_maxs[NUM_CASCADES] = { 0.38f, 1.15f, 2.70f, 10.0f };

    Vec3 domain_min = v3(-2.15f, 0.15f, -2.15f);
    Vec3 domain_max = v3( 2.15f, 2.85f,  2.15f);
    Vec3 span = vsub(domain_max, domain_min);

    for (int c = 0; c < NUM_CASCADES; ++c) {
        CascadeLevel& lv = sys->levels[c];
        lv.nx = dims[c][0];
        lv.ny = dims[c][1];
        lv.nz = dims[c][2];
        lv.n_dirs = dirs[c];
        lv.t_min = t_mins[c];
        lv.t_max = t_maxs[c];
        lv.cell_size = v3(
            span.x / (float)(lv.nx > 1 ? lv.nx - 1 : 1),
            span.y / (float)(lv.ny > 1 ? lv.ny - 1 : 1),
            span.z / (float)(lv.nz > 1 ? lv.nz - 1 : 1)
        );
        lv.origin = domain_min;
        size_t count = (size_t)lv.nx * lv.ny * lv.nz * lv.n_dirs * 4;
        lv.intervals = (float*)glorp_malloc(count * sizeof(float));
        memset(lv.intervals, 0, count * sizeof(float));
    }

    const CascadeLevel& c0 = sys->levels[0];
    size_t n_probes0 = (size_t)c0.nx * c0.ny * c0.nz;
    sys->probe_irradiance = (Vec3*)glorp_malloc(n_probes0 * sizeof(Vec3));
    memset(sys->probe_irradiance, 0, n_probes0 * sizeof(Vec3));
}

// Hierarchical angular direction mapping:
// Level 0 has 8 octant base dirs; each subdivision splits a bin into 4 spherical sub-cells.
Vec3 cascade_dir(int level, int dir_idx) {
    // Extract top 3 bits for base octant (0..7)
    int shift = level * 2;
    int oct = (dir_idx >> shift) & 7;
    int sub = dir_idx & ((1 << shift) - 1);

    float sx = (oct & 1) ? 1.0f : -1.0f;
    float sy = (oct & 2) ? 1.0f : -1.0f;
    float sz = (oct & 4) ? 1.0f : -1.0f;

    // De-interleave sub-index bits into (u, v) in [0, 1]^2 inside the octant
    float u = 0.5f, v = 0.5f;
    if (level > 0) {
        int grid = 1 << level;
        int ix = 0, iy = 0;
        for (int b = 0; b < level; ++b) {
            ix |= ((sub >> (2 * b)) & 1) << b;
            iy |= ((sub >> (2 * b + 1)) & 1) << b;
        }
        u = ((float)ix + 0.5f) / (float)grid;
        v = ((float)iy + 0.5f) / (float)grid;
    }

    // Concentric octant-to-sphere mapping (always unit vector)
    float w = 1.0f - 0.82f * (u + v) * 0.5f;
    float dx = sx * (0.2f + 0.8f * u);
    float dy = sy * (0.2f + 0.8f * w);
    float dz = sz * (0.2f + 0.8f * v);
    return vnorm(v3(dx, dy, dz));
}

void trace_all_cascades(const Scene* scene, CascadeSystem* sys) {
    for (int c = 0; c < NUM_CASCADES; ++c) {
        CascadeLevel& lv = sys->levels[c];
        for (int iz = 0; iz < lv.nz; ++iz) {
            float pz = lv.origin.z + (float)iz * lv.cell_size.z;
            for (int iy = 0; iy < lv.ny; ++iy) {
                float py = lv.origin.y + (float)iy * lv.cell_size.y;
                for (int ix = 0; ix < lv.nx; ++ix) {
                    float px = lv.origin.x + (float)ix * lv.cell_size.x;
                    Vec3 p = v3(px, py, pz);
                    size_t probe_base = ((size_t)(iz * lv.ny + iy) * lv.nx + ix) * lv.n_dirs * 4;

                    for (int d = 0; d < lv.n_dirs; ++d) {
                        Vec3 dir = cascade_dir(c, d);
                        Ray ray = make_ray(p, dir);
                        HitInfo h = trace_scene(scene, ray, lv.t_min, lv.t_max, &sys->mesh_hits);
                        sys->rays_traced++;

                        size_t off = probe_base + (size_t)d * 4;
                        if (h.hit) {
                            // Hit surface: record emitted radiance (and subtle ambient bounce), beta = 0 (occluded)
                            Vec3 rad = h.emission;
                            if (rad.x == 0.0f && rad.y == 0.0f && rad.z == 0.0f) {
                                // Direct bounce approximation from ceiling light for multi-bounce energy
                                Vec3 to_l = vsub(v3(0.0f, 2.90f, 0.0f), h.pos);
                                float d2 = vdot(to_l, to_l);
                                Vec3 ldir = vscale(to_l, 1.0f / sqrtf(d2 + 1e-4f));
                                float ndl = clampf(vdot(h.normal, ldir), 0.0f, 1.0f);
                                rad = vmul(h.albedo, vscale(v3(1.8f, 1.6f, 1.4f), ndl / (d2 + 0.5f)));
                            }
                            lv.intervals[off + 0] = rad.x;
                            lv.intervals[off + 1] = rad.y;
                            lv.intervals[off + 2] = rad.z;
                            lv.intervals[off + 3] = 0.0f; // beta = 0 (opaque)
                        } else {
                            // Miss: zero radiance in this interval, beta = 1 (needs upper cascade!)
                            lv.intervals[off + 0] = 0.0f;
                            lv.intervals[off + 1] = 0.0f;
                            lv.intervals[off + 2] = 0.0f;
                            lv.intervals[off + 3] = 1.0f;
                        }
                    }
                }
            }
        }
    }
}

} // namespace rc3d
