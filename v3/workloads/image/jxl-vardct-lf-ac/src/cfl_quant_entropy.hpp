#pragma once
#include "jxl_types.hpp"

namespace jxl {

// Estimates per-64x64-tile Chroma-from-Luma (CfL) linear predictors (Y->X, Y->B)
void estimate_cfl_map(const Image3F& coeff_planes, CflMap& cfl);

// Subtracts (forward) or adds (inverse) CfL prediction on X and B AC coefficients
void apply_cfl_prediction(Image3F& coeff_planes, const CflMap& cfl, bool inverse);

// Quantizes AC coefficients with frequency-dependent psychovisual matrices + adaptive quant_field,
// scans natural/zig-zag order to produce hybrid-uint AC tokens & ANS entropy estimate,
// then dequantizes in-place for faithful decoder reconstruction.
void quantize_tokenize_dequantize_ac(Image3F& coeff_planes,
                                     const AcStrategyGrid& grid,
                                     const Plane<float>& quant_field,
                                     float distance,
                                     EncodeStats& stats);

} // namespace jxl
