#pragma once

#include "grid3d.hpp"
#include "smagorinsky.hpp"

namespace les {

struct FlowMetrics {
    float kinetic_energy;
    float enstrophy;
    float max_divergence;
    SgsSummary sgs;
};

FlowMetrics step_les_solver(LesGrid3D *g, float nu_mol, float dt, bool dynamic_cs, float cs_const);

} // namespace les
