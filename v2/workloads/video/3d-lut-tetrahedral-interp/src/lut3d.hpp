#ifndef LUT3D_HPP
#define LUT3D_HPP

#include <stdint.h>
#include <stddef.h>

constexpr int LUT_DIM = 33;
constexpr int LUT_STRIDE_G = LUT_DIM;
constexpr int LUT_STRIDE_B = LUT_DIM * LUT_DIM;
constexpr int LUT_ENTRIES = LUT_DIM * LUT_DIM * LUT_DIM; // 35,937

constexpr int FRAME_W = 256;
constexpr int FRAME_H = 192;
constexpr int FRAME_PIXELS = FRAME_W * FRAME_H;

struct alignas(16) Color4 {
    float r;
    float g;
    float b;
    float a;
};

struct Lut3D {
    Color4 *table; // 35,937 entries, 16-byte aligned
};

void build_film_emulation_lut(Lut3D &lut);
void generate_test_frame(Color4 *frame);
void grade_frame_tetrahedral(const Lut3D &lut, const Color4 *src, Color4 *dst, int count);
void eval_trilinear_pixel(const Lut3D &lut, Color4 px, Color4 &out);
void eval_tetrahedral_pixel(const Lut3D &lut, Color4 px, Color4 &out);

#endif
