#ifndef BDPT_SCENE_H
#define BDPT_SCENE_H

#include "vec3.h"

typedef enum {
    MAT_LAMBERT = 0,
    MAT_MARBLE_LAMBERT = 1,
    MAT_GGX_METAL = 2,
    MAT_DIELECTRIC = 3,
    MAT_EMISSIVE = 4
} MaterialKind;

typedef struct {
    MaterialKind kind;
    Vec3 albedo;
    Vec3 emission;
    float roughness;
    float ior;
} Material;

typedef enum {
    PRIM_TRIANGLE = 0,
    PRIM_SPHERE = 1
} PrimKind;

typedef struct {
    PrimKind kind;
    int mat_id;
    int light_id; /* -1 if not an emitter */
    /* Triangle data */
    Vec3 p0, p1, p2;
    Vec3 n;
    /* Sphere data */
    Vec3 center;
    float radius;
} Primitive;

typedef struct {
    Vec3 p0, p1, p2, p3; /* Quad emitter corners */
    Vec3 normal;
    Vec3 emission;
    float area;
    int mat_id;
} AreaLight;

typedef struct {
    Vec3 eye;
    Vec3 forward;
    Vec3 right;
    Vec3 up;
    float fov_tan;
    float aspect;
    float img_plane_dist;
    int width;
    int height;
} Camera;

#define MAX_MATERIALS 16
#define MAX_PRIMS 128
#define MAX_LIGHTS 4

typedef struct {
    Material materials[MAX_MATERIALS];
    int num_materials;
    Primitive prims[MAX_PRIMS];
    int num_prims;
    AreaLight lights[MAX_LIGHTS];
    int num_lights;
    float total_light_power;
    Camera cam;
} Scene;

void scene_build_cornell_caustics(Scene *s, int width, int height);
Vec3 scene_eval_marble_albedo(Vec3 base_albedo, Vec3 pos);

#endif /* BDPT_SCENE_H */
