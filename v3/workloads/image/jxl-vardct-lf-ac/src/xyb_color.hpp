#pragma once
#include "jxl_types.hpp"

namespace jxl {

// Exact JPEG XL Opsin Dynamics color space transforms:
// sRGB u8 [0..255] -> linear RGB [0..1] -> XYB
void srgb_to_xyb(const uint8_t* rgb_in, Image3F& xyb_out);

// XYB -> linear RGB [0..1] -> sRGB u8 [0..255]
void xyb_to_srgb(const Image3F& xyb_in, uint8_t* rgb_out);

} // namespace jxl
