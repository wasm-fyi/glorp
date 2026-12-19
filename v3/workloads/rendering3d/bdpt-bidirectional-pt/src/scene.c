#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"
#include "scene.h"

static int add_material(Scene *s, MaterialKind kind, Vec3 albedo, Vec3 emission, float roughness, float ior) {
    int id = s->num_materials++;
    s->materials[id].kind = kind;
    s->materials[id].albedo = albedo;
    s->materials[id].emission = emission;
    s->materials[id].roughness = roughness;
    s->materials[id].ior = ior;
    return id;
}

static void add_tri(Scene *s, Vec3 a, Vec3 b, Vec3 c, int mat_id, int light_id) {
    Primitive *p = &s->prims[s->num_prims++];
    p->kind = PRIM_TRIANGLE;
    p->mat_id = mat_id;
    p->light_id = light_id;
    p->p0 = a;
    p->p1 = b;
    p->p2 = c;
    p->n = v3_norm(v3_cross(v3_sub(b, a), v3_sub(c, a)));
    p->center = v3_scale(v3_add(v3_add(a, b), c), 1.0f / 3.0f);
    p->radius = 0.0f;
}

static void add_quad(Scene *s, Vec3 a, Vec3 b, Vec3 c, Vec3 d, int mat_id, int light_id) {
    add_tri(s, a, b, c, mat_id, light_id);
    add_tri(s, a, c, d, mat_id, light_id);
}

static void add_area_light(Scene *s, Vec3 a, Vec3 b, Vec3 c, Vec3 d, Vec3 emission) {
    int mat_id = add_material(s, MAT_EMISSIVE, v3_splat(0.0f), emission, 1.0f, 1.0f);
    int lid = s->num_lights++;
    AreaLight *L = &s->lights[lid];
    L->p0 = a;
    L->p1 = b;
    L->p2 = c;
    L->p3 = d;
    Vec3 e1 = v3_sub(b, a);
    Vec3 e2 = v3_sub(d, a);
    Vec3 cr = v3_cross(e1, e2);
    L->area = v3_len(cr);
    L->normal = v3_scale(cr, 1.0f / L->area);
    L->emission = emission;
    L->mat_id = mat_id;
    s->total_light_power += L->area * v3_luminance(emission);
    add_quad(s, a, b, c, d, mat_id, lid);
}

static void add_sphere(Scene *s, Vec3 center, float radius, int mat_id) {
    Primitive *p = &s->prims[s->num_prims++];
    p->kind = PRIM_SPHERE;
    p->mat_id = mat_id;
    p->light_id = -1;
    p->center = center;
    p->radius = radius;
    p->p0 = center;
    p->p1 = center;
    p->p2 = center;
    p->n = v3(0.0f, 1.0f, 0.0f);
}

static void add_rotated_box(Scene *s, Vec3 center, Vec3 half_ext, float yaw_rad, int mat_id) {
    float cy = cosf(yaw_rad);
    float sy = sinf(yaw_rad);
    Vec3 corners[8];
    for (int i = 0; i < 8; i++) {
        float lx = (i & 1) ? half_ext.x : -half_ext.x;
        float ly = (i & 2) ? half_ext.y : -half_ext.y;
        float lz = (i & 4) ? half_ext.z : -half_ext.z;
        corners[i] = v3(
            center.x + cy * lx + sy * lz,
            center.y + ly,
            center.z - sy * lx + cy * lz
        );
    }
    /* 6 outward-facing quads */
    add_quad(s, corners[2], corners[6], corners[7], corners[3], mat_id, -1); /* +Y top */
    add_quad(s, corners[0], corners[1], corners[5], corners[4], mat_id, -1); /* -Y bottom */
    add_quad(s, corners[4], corners[5], corners[7], corners[6], mat_id, -1); /* +Z front */
    add_quad(s, corners[1], corners[0], corners[2], corners[3], mat_id, -1); /* -Z back */
    add_quad(s, corners[5], corners[1], corners[3], corners[7], mat_id, -1); /* +X right */
    add_quad(s, corners[0], corners[4], corners[6], corners[2], mat_id, -1); /* -X left */
}

Vec3 scene_eval_marble_albedo(Vec3 base_albedo, Vec3 pos) {
    float n = stb_perlin_fbm_noise3(pos.x * 2.2f, pos.y * 2.2f, pos.z * 2.2f, 2.0f, 0.5f, 3);
    float vein = 0.5f + 0.5f * sinf(pos.x * 7.0f + pos.z * 5.0f + 4.5f * n);
    float factor = 0.72f + 0.28f * vein;
    return v3_scale(base_albedo, factor);
}

void scene_build_cornell_caustics(Scene *s, int width, int height) {
    s->num_materials = 0;
    s->num_prims = 0;
    s->num_lights = 0;
    s->total_light_power = 0.0f;

    int mat_white  = add_material(s, MAT_LAMBERT,        v3(0.74f, 0.73f, 0.70f), v3_splat(0.0f), 1.0f, 1.0f);
    int mat_marble = add_material(s, MAT_MARBLE_LAMBERT, v3(0.78f, 0.76f, 0.72f), v3_splat(0.0f), 1.0f, 1.0f);
    int mat_red    = add_material(s, MAT_LAMBERT,        v3(0.66f, 0.12f, 0.10f), v3_splat(0.0f), 1.0f, 1.0f);
    int mat_green  = add_material(s, MAT_LAMBERT,        v3(0.14f, 0.54f, 0.16f), v3_splat(0.0f), 1.0f, 1.0f);
    int mat_gold   = add_material(s, MAT_GGX_METAL,      v3(0.95f, 0.74f, 0.34f), v3_splat(0.0f), 0.18f, 1.0f);
    int mat_chrome = add_material(s, MAT_GGX_METAL,      v3(0.84f, 0.87f, 0.92f), v3_splat(0.0f), 0.10f, 1.0f);
    int mat_glass  = add_material(s, MAT_DIELECTRIC,     v3(0.98f, 0.99f, 0.98f), v3_splat(0.0f), 0.0f, 1.52f);

    /* Room bounds: x in [-1, 1], y in [0, 2], z in [-1, 1] */
    /* Floor (+Y normal) with Perlin marble veins */
    add_quad(s, v3(-1.0f, 0.0f, -1.0f), v3(-1.0f, 0.0f, 1.0f), v3(1.0f, 0.0f, 1.0f), v3(1.0f, 0.0f, -1.0f), mat_marble, -1);
    /* Ceiling (-Y normal) */
    add_quad(s, v3(-1.0f, 2.0f, -1.0f), v3(1.0f, 2.0f, -1.0f), v3(1.0f, 2.0f, 1.0f), v3(-1.0f, 2.0f, 1.0f), mat_white, -1);
    /* Back wall (+Z normal) */
    add_quad(s, v3(-1.0f, 0.0f, -1.0f), v3(1.0f, 0.0f, -1.0f), v3(1.0f, 2.0f, -1.0f), v3(-1.0f, 2.0f, -1.0f), mat_white, -1);
    /* Left red wall (+X normal) */
    add_quad(s, v3(-1.0f, 0.0f, 1.0f), v3(-1.0f, 0.0f, -1.0f), v3(-1.0f, 2.0f, -1.0f), v3(-1.0f, 2.0f, 1.0f), mat_red, -1);
    /* Right green wall (-X normal) */
    add_quad(s, v3(1.0f, 0.0f, -1.0f), v3(1.0f, 0.0f, 1.0f), v3(1.0f, 2.0f, 1.0f), v3(1.0f, 2.0f, -1.0f), mat_green, -1);

    /* Primary ceiling area luminaire (pointing -Y into room) */
    add_area_light(
        s,
        v3(-0.32f, 1.99f, -0.32f),
        v3( 0.32f, 1.99f, -0.32f),
        v3( 0.32f, 1.99f,  0.32f),
        v3(-0.32f, 1.99f,  0.32f),
        v3(16.0f, 14.5f, 12.0f)
    );

    /* Secondary warm side sconce light (+X normal into room) */
    add_area_light(
        s,
        v3(-0.99f, 1.25f,  0.22f),
        v3(-0.99f, 1.25f, -0.22f),
        v3(-0.99f, 1.55f, -0.22f),
        v3(-0.99f, 1.55f,  0.22f),
        v3(8.5f, 5.2f, 2.8f)
    );

    /* Tall rotated pedestal box (back-left) */
    add_rotated_box(s, v3(-0.42f, 0.52f, -0.34f), v3(0.24f, 0.52f, 0.24f), 0.32f, mat_white);
    /* Low marble plinth (front-right) */
    add_rotated_box(s, v3(0.38f, 0.16f, 0.18f), v3(0.28f, 0.16f, 0.28f), -0.24f, mat_marble);

    /* Specular glass sphere perched on the marble plinth -> produces bright refracted caustics */
    add_sphere(s, v3(0.38f, 0.62f, 0.18f), 0.30f, mat_glass);
    /* Brushed GGX gold sphere resting on tall pedestal */
    add_sphere(s, v3(-0.42f, 1.26f, -0.34f), 0.22f, mat_gold);
    /* Polished chrome sphere near floor center-left */
    add_sphere(s, v3(-0.22f, 0.26f, 0.36f), 0.26f, mat_chrome);

    /* Pinhole camera looking into Cornell Box */
    Camera *cam = &s->cam;
    cam->width = width;
    cam->height = height;
    cam->aspect = (float)width / (float)height;
    cam->eye = v3(0.0f, 0.98f, 2.65f);
    Vec3 target = v3(0.0f, 0.92f, 0.0f);
    cam->forward = v3_norm(v3_sub(target, cam->eye));
    cam->right = v3_norm(v3_cross(cam->forward, v3(0.0f, 1.0f, 0.0f)));
    cam->up = v3_cross(cam->right, cam->forward);
    float fov_deg = 42.0f;
    cam->fov_tan = sinf(fov_deg * 0.5f * BDPT_PI / 180.0f) / cosf(fov_deg * 0.5f * BDPT_PI / 180.0f);
    cam->img_plane_dist = 1.0f / cam->fov_tan;
}
