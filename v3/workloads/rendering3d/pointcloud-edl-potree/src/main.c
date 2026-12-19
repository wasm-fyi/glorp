#include "potree.h"
#include "glorp_shim.h"
#include "xxhash.h"
#define QOI_IMPLEMENTATION
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#include "qoi.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    PotreeCloud cloud;
    potree_build_lidar_cloud(&cloud);

    const int W = 128, H = 96;
    float* depth_buf = (float*)glorp_malloc((size_t)W * H * sizeof(float));
    uint8_t* rgb_buf = (uint8_t*)glorp_malloc((size_t)W * H * 3);
    uint8_t* rgba_out = (uint8_t*)glorp_malloc((size_t)W * H * 4);

    PotreeStats stats = {0};
    Mat4 proj = mat4_perspective(0.78f, (float)W / (float)H, 0.3f, 90.0f);

    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0x504F545245453634ULL);

    // View 1: Courtyard overview looking down the colonnade
    {
        Vec3 eye = v3(0.0f, 11.5f, 24.5f);
        Vec3 target = v3(0.0f, 3.2f, -2.0f);
        Mat4 vp = mat4_mul(proj, mat4_look_at(eye, target, v3(0, 1, 0)));
        potree_render_lod_splats(&cloud, vp, eye, W, H, depth_buf, rgb_buf, &stats);
        apply_eye_dome_lighting(W, H, depth_buf, rgb_buf, rgba_out, 1.35f, 1.4f, &stats);
        int qlen = 0;
        void* q = qoi_encode(rgba_out, &(qoi_desc){.width = W, .height = H, .channels = 4, .colorspace = QOI_SRGB}, &qlen);
        if (q) { XXH64_update(st, q, (size_t)qlen); glorp_free(q); }
    }

    // View 2: Oblique aerial LiDAR angle exercising frustum culling & LOD selection
    {
        Vec3 eye = v3(-19.5f, 14.0f, 17.5f);
        Vec3 target = v3(1.5f, 2.5f, -3.0f);
        Mat4 vp = mat4_mul(proj, mat4_look_at(eye, target, v3(0, 1, 0)));
        potree_render_lod_splats(&cloud, vp, eye, W, H, depth_buf, rgb_buf, &stats);
        apply_eye_dome_lighting(W, H, depth_buf, rgb_buf, rgba_out, 1.35f, 1.4f, &stats);
        int qlen = 0;
        void* q = qoi_encode(rgba_out, &(qoi_desc){.width = W, .height = H, .channels = 4, .colorspace = QOI_SRGB}, &qlen);
        if (q) { XXH64_update(st, q, (size_t)qlen); glorp_free(q); }
    }

    XXH64_update(st, &cloud.node_count, sizeof(cloud.node_count));
    XXH64_update(st, &cloud.lod_point_count, sizeof(cloud.lod_point_count));
    XXH64_update(st, &stats, sizeof(stats));

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
