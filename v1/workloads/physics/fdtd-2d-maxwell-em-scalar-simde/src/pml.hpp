#pragma once
#include "yee_grid.hpp"

namespace fdtd {

void initCpmlCoeffs(PmlCoeffs& c, float dt, float dx);
void updatePmlH(YeeGrid* g);
void updatePmlE(YeeGrid* g);

} // namespace fdtd
