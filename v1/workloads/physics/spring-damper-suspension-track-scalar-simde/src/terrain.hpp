#pragma once

#include "math3d.hpp"

namespace sim {

struct TerrainSample {
    float height;
    Vec3 normal;
    float cohesion;      // Bekker-Wong soil cohesion proxy (Pa)
    float friction_mu;   // Track-soil friction coefficient
    float sinkage_k;     // Soil normal stiffness (N/m^3 proxy)
};

class ProvingGroundTerrain {
public:
    TerrainSample sample(float x, float z) const;
    float height_at(float x, float z) const;
};

} // namespace sim
