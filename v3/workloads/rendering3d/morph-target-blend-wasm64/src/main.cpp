#include "blendshape.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    FaceMesh mesh{};
    CsrBlendshapes csr{};
    build_facial_base_mesh(&mesh);
    build_csr_blendshapes(&mesh, &csr);

    // 4 keyframe expression vectors (neutral-ish smile, surprise, blink+cheek, phoneme)
    static constexpr float kKeyframes[4][16] = {
        {0.15f, 0.15f, 0.00f, 0.00f, 0.00f, 0.00f, 0.55f, 0.55f, 0.90f, 0.90f, 0.35f, 0.15f, 0.00f, 0.10f, 0.10f, 0.00f},
        {0.85f, 0.85f, 0.00f, 0.00f, 0.00f, 0.00f, 0.10f, 0.10f, 0.10f, 0.10f, 0.25f, 0.92f, 0.45f, 0.00f, 0.00f, 0.00f},
        {0.00f, 0.00f, 0.45f, 0.45f, 0.95f, 0.95f, 0.70f, 0.70f, 0.20f, 0.20f, 0.00f, 0.05f, 0.10f, 0.65f, 0.65f, 0.30f},
        {0.30f, 0.10f, 0.20f, 0.00f, 0.10f, 0.80f, 0.35f, 0.25f, 0.75f, 0.25f, 0.50f, 0.48f, 0.65f, 0.20f, 0.05f, 0.15f},
    };

    uint64_t acc = XXH64(csr.row_offsets, (csr.num_targets + 1) * sizeof(uint32_t), 0x4D4F5250ULL);
    acc ^= XXH64(csr.vert_indices, csr.nnz * sizeof(uint32_t), acc);

    float weights[16]{};
    constexpr uint32_t FRAMES = 12;
    for (uint32_t f = 0; f < FRAMES; f++) {
        uint32_t k0 = (f / 3) & 3;
        uint32_t k1 = (k0 + 1) & 3;
        float t = static_cast<float>(f % 3) / 3.0f;
        for (uint32_t j = 0; j < 16; j++) {
            weights[j] = kKeyframes[k0][j] * (1.0f - t) + kKeyframes[k1][j] * t;
        }
        evaluate_blendshapes(&mesh, &csr, weights);
        uint64_t topo = compute_mesh_topology_metrics(&mesh);
        acc = XXH64(mesh.out_pos, mesh.vert_count * sizeof(Vec3), acc ^ topo);
        acc = XXH64(mesh.out_norm, mesh.vert_count * sizeof(Vec3), acc);
    }

    return acc;
}
