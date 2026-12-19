#ifndef SIMD_VEC_H
#define SIMD_VEC_H

typedef struct {
    float x, y, z, w;
} Vec4f;

Vec4f simd_odd_interior(const Vec4f *v0, const Vec4f *v1, const Vec4f *opp0, const Vec4f *opp1);
Vec4f simd_odd_boundary(const Vec4f *v0, const Vec4f *v1);
Vec4f simd_even_interior(const Vec4f *center, const Vec4f *ring_sum, float alpha, float beta);
Vec4f simd_limit_normal(const Vec4f *t1, const Vec4f *t2);
void  simd_cos_sin(float angle, float *out_cos, float *out_sin);

#endif
