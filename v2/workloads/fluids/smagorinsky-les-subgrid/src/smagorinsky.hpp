#pragma once

#include "grid3d.hpp"

namespace les {

struct SgsSummary {
    float mean_strain;
    float max_nu_t;
    float mean_cs;
    float sgs_dissipation;
};

// Computes symmetric strain-rate tensor S_ij and Frobenius norm |S| = sqrt(2 S_ij S_ij) using SIMD128.
void compute_strain_tensor(
    const float *u, const float *v, const float *w,
    float *s11, float *s22, float *s33,
    float *s12, float *s13, float *s23,
    float *strain_norm,
    BcMode bc
);

// Static Smagorinsky-Lilly eddy viscosity: nu_t = (Cs * f_d * Delta)^2 * |S|
SgsSummary update_static_smagorinsky(LesGrid3D *g, float cs_const);

// Dynamic Germano-Lilly SGS closure computing local Cs^2 = <L_ij M_ij> / <M_ij M_ij> via test filtering
SgsSummary update_dynamic_germano_lilly(LesGrid3D *g);

} // namespace les
