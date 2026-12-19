#ifndef HIZ_H
#define HIZ_H

#include <stdint.h>
#include <stdbool.h>

#define HIZ_WIDTH  256
#define HIZ_HEIGHT 256
#define HIZ_LEVELS 9

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float m[16]; /* row-major 4x4 matrix */
} Mat4;

typedef struct {
    Vec3 min;
    Vec3 max;
} Aabb;

typedef enum {
    CULL_VISIBLE = 0,
    CULL_FRUSTUM = 1,
    CULL_OCCLUDED = 2
} CullResult;

typedef struct {
    float *levels[HIZ_LEVELS];
    int    widths[HIZ_LEVELS];
    int    heights[HIZ_LEVELS];
} HiZPyramid;

void hiz_init(HiZPyramid *pyr);
void hiz_clear(HiZPyramid *pyr);
void hiz_rasterize_box(HiZPyramid *pyr, const Mat4 *vp, const Aabb *box);
void hiz_build_pyramid(HiZPyramid *pyr);
CullResult hiz_test_aabb(const HiZPyramid *pyr, const Mat4 *vp, const Aabb *box);

Mat4 mat4_look_at(Vec3 eye, Vec3 target, Vec3 up);
Mat4 mat4_perspective(float fov_y_rad, float aspect, float znear, float zfar);
Mat4 mat4_mul(const Mat4 *a, const Mat4 *b);

#endif /* HIZ_H */
