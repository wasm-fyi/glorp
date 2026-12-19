#ifndef CULLER_H
#define CULLER_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
    float x, y, z;
} Vec3;

typedef struct {
    float x, y, z, w;
} Vec4;

/* Column-major 4x4 matrix */
typedef struct {
    float m[16];
} Mat4;

typedef struct {
    float a, b, c, d;
} Plane;

typedef struct {
    Plane planes[6]; /* Left, Right, Bottom, Top, Near, Far */
} Frustum;

typedef enum {
    CULL_OUTSIDE = 0,
    CULL_INTERSECT = 1,
    CULL_INSIDE = 2
} CullResult;

typedef struct {
    Vec3 min;
    Vec3 max;
    Vec3 center;
    float radius;
    float yaw;
    uint32_t mesh_kind;
} SceneObject;

typedef struct {
    uint32_t total_objects;
    uint32_t frustum_visible;
    uint32_t frustum_inside;
    uint32_t tris_tested;
    uint32_t tris_passed;
    uint32_t tris_backface;
    uint32_t tris_offscreen;
    uint64_t area_accum_q;
} CullStats;

void mat4_mul(Mat4 *out, const Mat4 *a, const Mat4 *b);
void mat4_perspective(Mat4 *out, float fov_y, float aspect, float near_z, float far_z);
void mat4_look_at(Mat4 *out, Vec3 eye, Vec3 target, Vec3 up);
Vec4 mat4_mul_vec3(const Mat4 *m, Vec3 v);

void frustum_extract_gribb_hartmann(Frustum *f, const Mat4 *vp);
CullResult frustum_test_sphere_aabb(const Frustum *f, const SceneObject *obj);

uint32_t cull_scene_objects(
    const Frustum *f,
    const SceneObject *objs,
    uint32_t count,
    uint64_t *vis_bitset,
    uint64_t *inside_bitset,
    CullStats *stats
);

void cull_visible_mesh_backfaces(
    const Mat4 *vp,
    const SceneObject *objs,
    uint32_t count,
    const uint64_t *vis_bitset,
    float viewport_w,
    float viewport_h,
    CullStats *stats
);

#endif
