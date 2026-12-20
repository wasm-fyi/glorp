#include "terrain.hpp"

namespace sim {

float ProvingGroundTerrain::height_at(float x, float z) const {
    float h = 0.0f;

    // 1. Flat staging pad x < 4.0
    if (x > 4.0f && x <= 14.0f) {
        // Washboard bumps (0.14m amplitude, 2.2m wavelength)
        float u = (x - 4.0f) / 10.0f;
        float env = clampf(u * 4.0f, 0.0f, 1.0f) * clampf((1.0f - u) * 4.0f, 0.0f, 1.0f);
        h += env * 0.14f * sinf((x - 4.0f) * 2.85f);
    }

    // 2. Asymmetric alternating moguls (x in [14, 24]) to exercise left/right torsion twist
    if (x > 14.0f && x <= 24.0f) {
        float u = (x - 14.0f) / 10.0f;
        float env = clampf(u * 4.0f, 0.0f, 1.0f) * clampf((1.0f - u) * 4.0f, 0.0f, 1.0f);
        float side = (z >= 0.0f) ? 1.0f : -1.0f;
        h += env * 0.22f * sinf((x - 14.0f) * 1.9f + side * 1.35f) * clampf(fabsf(z) * 0.8f, 0.35f, 1.0f);
    }

    // 3. Trench depression around x = 26.5
    if (x > 24.5f && x < 28.5f) {
        float d = (x - 26.5f) * 0.7f;
        h -= 0.34f * expf(-d * d * 2.5f);
    }

    // 4. Climbing ramp + plateau (x > 29.0)
    if (x > 29.0f) {
        float dx = clampf(x - 29.0f, 0.0f, 8.0f);
        h += dx * 0.24f; // ~13.5 deg grade
        // Subtle lateral cross-camber on ramp
        h += 0.04f * z * clampf(dx / 8.0f, 0.0f, 1.0f);
    }

    return h;
}

TerrainSample ProvingGroundTerrain::sample(float x, float z) const {
    const float eps = 0.06f;
    float h = height_at(x, z);
    float hx = height_at(x + eps, z) - height_at(x - eps, z);
    float hz = height_at(x, z + eps) - height_at(x, z - eps);
    Vec3 n = normalize(v3(-hx / (2.0f * eps), 1.0f, -hz / (2.0f * eps)));

    // Muddy low friction inside trench, firm gravel elsewhere
    float in_trench = (x > 25.0f && x < 28.0f) ? 1.0f : 0.0f;
    TerrainSample out;
    out.height = h;
    out.normal = n;
    out.cohesion = in_trench > 0.5f ? 3200.0f : 5800.0f;
    out.friction_mu = in_trench > 0.5f ? 0.62f : 0.88f;
    out.sinkage_k = in_trench > 0.5f ? 1.2e6f : 2.8e6f;
    return out;
}

} // namespace sim
