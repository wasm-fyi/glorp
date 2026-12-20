#include "glorp_shim.h"
#include "culler.h"
#include <math.h>

#define SCENE_OBJECTS 1024u
#define BITSET_WORDS ((SCENE_OBJECTS + 63u) >> 6)

static bool verify_golden_culling(uint64_t *checksum) {
    Mat4 proj, view, vp;
    mat4_perspective(&proj, 1.04719755f, 4.0f / 3.0f, 1.0f, 100.0f);
    mat4_look_at(&view, (Vec3){ 0.0f, 0.0f, 0.0f }, (Vec3){ 0.0f, 0.0f, -1.0f }, (Vec3){ 0.0f, 1.0f, 0.0f });
    mat4_mul(&vp, &proj, &view);

    Frustum f;
    frustum_extract_gribb_hartmann(&f, &vp);

    SceneObject test_objs[4];
    /* 0: Directly in front at z=-10 (must be INSIDE) */
    test_objs[0] = (SceneObject){
        .min = { -1.0f, -1.0f, -11.0f }, .max = { 1.0f, 1.0f, -9.0f },
        .center = { 0.0f, 0.0f, -10.0f }, .radius = 1.7321f, .yaw = 0.0f, .mesh_kind = 0
    };
    /* 1: Behind camera at z=+10 (must be OUTSIDE) */
    test_objs[1] = (SceneObject){
        .min = { -1.0f, -1.0f, 9.0f }, .max = { 1.0f, 1.0f, 11.0f },
        .center = { 0.0f, 0.0f, 10.0f }, .radius = 1.7321f, .yaw = 0.0f, .mesh_kind = 0
    };
    /* 2: Far outside right frustum plane (must be OUTSIDE) */
    test_objs[2] = (SceneObject){
        .min = { 40.0f, -1.0f, -11.0f }, .max = { 42.0f, 1.0f, -9.0f },
        .center = { 41.0f, 0.0f, -10.0f }, .radius = 1.7321f, .yaw = 0.0f, .mesh_kind = 0
    };
    /* 3: Beyond far plane at z=-120 (must be OUTSIDE) */
    test_objs[3] = (SceneObject){
        .min = { -1.0f, -1.0f, -121.0f }, .max = { 1.0f, 1.0f, -119.0f },
        .center = { 0.0f, 0.0f, -120.0f }, .radius = 1.7321f, .yaw = 0.0f, .mesh_kind = 0
    };

    if (frustum_test_sphere_aabb(&f, &test_objs[0]) != CULL_INSIDE) return false;
    if (frustum_test_sphere_aabb(&f, &test_objs[1]) != CULL_OUTSIDE) return false;
    if (frustum_test_sphere_aabb(&f, &test_objs[2]) != CULL_OUTSIDE) return false;
    if (frustum_test_sphere_aabb(&f, &test_objs[3]) != CULL_OUTSIDE) return false;

    /* Cube centered directly in front has only 1 visible front face (2 triangles) */
    uint64_t vis[1] = { 1ULL };
    CullStats gs = { 0 };
    cull_visible_mesh_backfaces(&vp, &test_objs[0], 1, vis, 800.0f, 600.0f, &gs);
    if (gs.tris_tested != 12u || gs.tris_passed != 2u || gs.tris_backface != 10u) return false;

    *checksum = glorp_fnv1a64_u64(*checksum, gs.area_accum_q);
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    if (!verify_golden_culling(&checksum)) {
        return 0xDEAD0001ULL;
    }

    SceneObject *objs = (SceneObject *)glorp_malloc(sizeof(SceneObject) * SCENE_OBJECTS);
    uint64_t *vis_bits = (uint64_t *)glorp_malloc(sizeof(uint64_t) * BITSET_WORDS);
    uint64_t *in_bits = (uint64_t *)glorp_malloc(sizeof(uint64_t) * BITSET_WORDS);
    if (!objs || !vis_bits || !in_bits) return 0xDEAD0002ULL;

    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    for (uint32_t i = 0; i < SCENE_OBJECTS; i++) {
        float x = (float)((int32_t)(glorp_splitmix64(&rng) % 320u) - 160) * 0.85f;
        float y = (float)((int32_t)(glorp_splitmix64(&rng) % 120u) - 60) * 0.65f;
        float z = (float)((int32_t)(glorp_splitmix64(&rng) % 320u) - 160) * 0.85f;
        float hx = 0.7f + (float)(glorp_splitmix64(&rng) % 24u) * 0.12f;
        float hy = 0.7f + (float)(glorp_splitmix64(&rng) % 24u) * 0.12f;
        float hz = 0.7f + (float)(glorp_splitmix64(&rng) % 24u) * 0.12f;
        float yaw = (float)(glorp_splitmix64(&rng) & 255u) * 0.02454369f;

        objs[i].center = (Vec3){ x, y, z };
        objs[i].min = (Vec3){ x - hx, y - hy, z - hz };
        objs[i].max = (Vec3){ x + hx, y + hy, z + hz };
        objs[i].radius = sqrtf(hx * hx + hy * hy + hz * hz);
        objs[i].yaw = yaw;
        objs[i].mesh_kind = i & 1u;
    }

    Mat4 proj;
    mat4_perspective(&proj, 1.04719755f, 1280.0f / 720.0f, 0.5f, 135.0f);

    CullStats total = { 0 };
    for (uint32_t frame = 0; frame < 16; frame++) {
        float angle = (float)frame * (6.2831853f / 16.0f);
        Vec3 eye = { cosf(angle) * 42.0f, 14.0f + sinf(angle * 2.0f) * 6.0f, sinf(angle) * 42.0f };
        Vec3 target = { cosf(angle + 1.2f) * 18.0f, 0.0f, sinf(angle + 1.2f) * 18.0f };
        Mat4 view, vp;
        mat4_look_at(&view, eye, target, (Vec3){ 0.0f, 1.0f, 0.0f });
        mat4_mul(&vp, &proj, &view);

        Frustum f;
        frustum_extract_gribb_hartmann(&f, &vp);

        cull_scene_objects(&f, objs, SCENE_OBJECTS, vis_bits, in_bits, &total);
        cull_visible_mesh_backfaces(&vp, objs, SCENE_OBJECTS, vis_bits, 1280.0f, 720.0f, &total);

        for (uint32_t w = 0; w < BITSET_WORDS; w++) {
            checksum = glorp_fnv1a64_u64(checksum, vis_bits[w] ^ (in_bits[w] * 0x9e3779b97f4a7c15ULL));
        }
    }

    if (total.frustum_visible == 0 || total.tris_passed == 0 || total.tris_backface == 0) {
        return 0xDEAD0003ULL;
    }

    checksum = glorp_fnv1a64_u64(checksum, total.frustum_visible);
    checksum = glorp_fnv1a64_u64(checksum, total.frustum_inside);
    checksum = glorp_fnv1a64_u64(checksum, total.tris_passed);
    checksum = glorp_fnv1a64_u64(checksum, total.tris_backface);
    checksum = glorp_fnv1a64_u64(checksum, total.area_accum_q);
    return checksum;
}
