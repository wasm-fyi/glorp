#pragma once
#include "jxl_types.hpp"

namespace jxl {

// Computes per-8x8-block psychovisual adaptive quantization field from XYB image
void compute_adaptive_quant_field(const Image3F& xyb, float distance, Plane<float>& quant_field);

// Selects mixed VarDCT block sizes (32x32, 16x16, 16x8, 8x16, 8x8) based on
// local texture energy, edge anisotropy, and quantization field uniformity.
void select_ac_strategies(const Image3F& xyb, const Plane<float>& quant_field, AcStrategyGrid& grid);

} // namespace jxl
