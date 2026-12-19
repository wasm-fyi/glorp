#ifndef GLORP_FARNEBACK_HPP
#define GLORP_FARNEBACK_HPP

#include <stdint.h>
#include <stddef.h>

struct ImageF32 {
    int w;
    int h;
    float *data;
};

/* 6-coefficient quadratic polynomial field:
 * f(x, y) ~ c + bx*x + by*y + axx*x^2 + ayy*y^2 + axy*x*y
 * Stored planar-interleaved or channel-split for relaxed-SIMD throughput:
 * [bx, by, axx, ayy, axy] (5 planes used in motion estimation + c plane)
 */
struct PolyField {
    int w;
    int h;
    float *c;
    float *bx;
    float *by;
    float *axx;
    float *ayy;
    float *axy;
};

struct FlowField {
    int w;
    int h;
    float *u;
    float *v;
};

struct Pyramid5 {
    static constexpr int LEVELS = 5;
    ImageF32 lvl[LEVELS];
};

struct ScenePair {
    ImageF32 img1;
    ImageF32 img2;
    FlowField gt;
};

struct FlowStats {
    float mean_epe;
    float mean_mag;
    uint32_t valid_px;
};

ImageF32 alloc_image(int w, int h);
PolyField alloc_poly(int w, int h);
FlowField alloc_flow(int w, int h);

ScenePair generate_flow_scene(int w, int h, uint32_t scene_id);
FlowStats evaluate_flow(const FlowField &est, const FlowField &gt);

Pyramid5 build_pyramid5(const ImageF32 &src);
void poly_expand_2d(const ImageF32 &img, PolyField &out, int poly_n, float poly_sigma);
void solve_farneback_pyramid(const Pyramid5 &p1, const Pyramid5 &p2, FlowField &flow);

#endif
