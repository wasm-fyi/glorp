#pragma once
#include "jxl_types.hpp"

namespace jxl {

struct DctTables {
    float fwd8[8 * 8];
    float fwd16[16 * 16];
    float fwd32[32 * 32];
    float inv8[8 * 8];
    float inv16[16 * 16];
    float inv32[32 * 32];

    void init();
};

// Separable 2D forward DCT-II on arbitrary (w, h) in {8, 16, 32}
void forward_dct_2d(const DctTables& tbl, const float* src, int src_stride,
                    float* coeffs_out, int w, int h);

// Separable 2D inverse DCT-II on arbitrary (w, h) in {8, 16, 32}
void inverse_dct_2d(const DctTables& tbl, const float* coeffs_in,
                    float* dst, int dst_stride, int w, int h);

// Forward VarDCT across entire 3-channel image: produces per-pixel coefficient plane
// (stored in block-local layout inside coeff_planes) and extracts 1/8-scale LF plane.
void forward_vardct_image(const DctTables& tbl, const Image3F& xyb_in,
                          const AcStrategyGrid& grid,
                          Image3F& coeff_planes, Image3F& lf_planes);

// Inverse VarDCT across entire 3-channel image from coeff_planes & lf_planes.
void inverse_vardct_image(const DctTables& tbl, const Image3F& coeff_planes,
                          const Image3F& lf_planes, const AcStrategyGrid& grid,
                          Image3F& xyb_out);

// JPEG XL Clamped-Gradient LF predictor coding (returns FNV-1a hash of quantized LF residuals)
uint64_t encode_decode_lf_planes(Image3F& lf_planes, float distance);

} // namespace jxl
