#pragma once

#include <stdint.h>
#include <stddef.h>

namespace lp {

constexpr int BASE_W = 128;
constexpr int BASE_H = 128;
constexpr int LEVELS = 6; // 128, 64, 32, 16, 8, 4

struct alignas(16) Pixel4f {
    float c[4];
};

struct PyramidLevel {
    int width;
    int height;
    Pixel4f *data;
};

struct Pyramid {
    PyramidLevel lvl[LEVELS];
};

void alloc_pyramid(Pyramid &p);
void build_gaussian_pyramid(const Pixel4f *src, Pyramid &gp, Pixel4f *scratch);
void build_laplacian_pyramid(const Pyramid &gp, Pyramid &lp_out, Pixel4f *scratch);
void blend_laplacian_pyramids(
    const Pyramid &la,
    const Pyramid &lb,
    const Pyramid &mask_gp,
    Pyramid &out_lp
);
void collapse_laplacian_pyramid(const Pyramid &lp_in, Pixel4f *out_img, Pixel4f *scratch);

void generate_exposure_pair(
    Pixel4f *img_under,
    Pixel4f *img_over,
    Pixel4f *mask,
    uint32_t variant
);

} // namespace lp
