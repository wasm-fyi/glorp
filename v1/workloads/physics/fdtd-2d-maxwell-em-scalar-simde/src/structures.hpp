#pragma once
#include "yee_grid.hpp"

namespace fdtd {

constexpr int N_ARC_DETECTORS = 16;

void buildPhotonicCrystalBend(YeeGrid* g);
void buildHornAntennaLens(YeeGrid* g);
void sampleArcPoynting(const YeeGrid* g, int cx, int cy, float radius, float* outFlux);
float rickerPulse(int step, float f0, float t0, float dt);

} // namespace fdtd
