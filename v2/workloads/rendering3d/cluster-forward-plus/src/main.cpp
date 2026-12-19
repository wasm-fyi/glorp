#include "shading.hpp"
#include "glorp_shim.h"

namespace {

struct ProbeResult {
    bool ok;
    uint64_t digest;
};

using ProbeFn = ProbeResult(*)(const ClusterGrid&, const ShadeOutput&, uint32_t);

ProbeResult probe_cull_efficiency(const ClusterGrid& grid, const ShadeOutput& out, uint32_t light_count) {
    (void)out;
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, grid.total_binned_refs);
    h = glorp_fnv1a64_u64(h, grid.non_empty_clusters);
    h = glorp_fnv1a64_u64(h, grid.max_cluster_lights);

    for (uint32_t cid = 0; cid < NUM_CLUSTERS; cid += 17) {
        h = glorp_fnv1a64_u64(h, grid.spans[cid].count);
    }

    // Average lights per cluster should be far smaller than total 288 lights
    uint64_t max_possible_refs = (uint64_t)NUM_CLUSTERS * (uint64_t)light_count;
    bool ok = grid.non_empty_clusters > 400 &&
              grid.non_empty_clusters < NUM_CLUSTERS &&
              grid.total_binned_refs > 2000 &&
              grid.total_binned_refs * 4 < max_possible_refs &&
              grid.max_cluster_lights > 4;
    return ProbeResult{ok, h};
}

ProbeResult probe_forward_shading(const ClusterGrid& grid, const ShadeOutput& out, uint32_t light_count) {
    (void)grid;
    uint64_t h = 0xCBF29CE484222325ULL;
    h = glorp_fnv1a64_u64(h, out.shaded_pixels);
    h = glorp_fnv1a64_u64(h, out.light_evals);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(out.total_luminance * 100.0));

    // Exercise sign-extension + saturating float-to-int
    int8_t s_tag = (int8_t)((int32_t)(out.shaded_pixels % 251u) - 125);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(int32_t)s_tag);

    uint64_t brute_evals = (uint64_t)out.shaded_pixels * (uint64_t)light_count;
    bool ok = out.shaded_pixels > 6000 &&
              out.light_evals > 10000 &&
              out.light_evals * 4 < brute_evals &&
              out.total_luminance > 500.0;
    return ProbeResult{ok, h};
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Camera cam;
    cam.pos = Vec3(0.0f, 2.4f, 1.8f);
    cam.forward = normalize(Vec3(0.0f, -0.05f, -1.0f));
    cam.right = normalize(cross(cam.forward, Vec3(0.0f, 1.0f, 0.0f)));
    cam.up = cross(cam.right, cam.forward);
    cam.near_z = 0.25f;
    cam.far_z = 80.0f;
    cam.tan_half_fov = (float)tan(0.5 * 60.0 * M_PI / 180.0);
    cam.aspect = 2.0f;

    uint32_t light_count = 0;
    Light* lights = generate_scene_lights(cam, light_count);
    ClusterGrid grid = build_and_cull_clusters(cam, lights, light_count);
    ShadeOutput out = render_clustered_forward(cam, grid, lights, 128, 64);

    ProbeFn probes[2] = {probe_cull_efficiency, probe_forward_shading};
    uint64_t acc = glorp_fnv1a64_init();
    for (int i = 0; i < 2; i++) {
        ProbeResult pr = probes[i](grid, out, light_count);
        if (!pr.ok) {
            return 0xDEAD0001ULL + (uint64_t)i;
        }
        acc = glorp_fnv1a64_u64(acc, pr.digest);
    }

    acc = glorp_fnv1a64_bytes(acc, out.rgb, out.width * out.height * 3);
    acc = glorp_fnv1a64_bytes(acc, grid.light_indices, grid.total_binned_refs * sizeof(uint16_t));
    return acc;
}
