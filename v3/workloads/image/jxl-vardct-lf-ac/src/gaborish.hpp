#pragma once
#include "jxl_types.hpp"

namespace jxl {

// Encoder inverse-Gaborish (pre-sharpening) 3x3 symmetric filter in XYB space
void gaborish_inverse(const Image3F& src, Image3F& dst);

// Decoder forward-Gaborish reconstruction 3x3 symmetric filter in XYB space
void gaborish_forward(const Image3F& src, Image3F& dst);

// JPEG XL Edge-Preserving Filter (EPF) sigma-weighted deblocking loop filter
void apply_epf_filter(const Image3F& src, const Plane<float>& quant_field, float distance, Image3F& dst);

} // namespace jxl
