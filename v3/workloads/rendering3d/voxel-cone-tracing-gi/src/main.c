#include "vxgi.h"
#include "glorp_shim.h"

#define XXH_INLINE_ALL
#define XXH_NO_XXH3
#include "xxhash.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    Scene *scene = (Scene *)glorp_malloc(sizeof(Scene));
    VXGIClipmap *cm = (VXGIClipmap *)glorp_malloc(sizeof(VXGIClipmap));
    GBufferPixel *gbuf = (GBufferPixel *)glorp_malloc((size_t)VXGI_PIXELS * sizeof(GBufferPixel));
    Vec3 *hdr = (Vec3 *)glorp_malloc((size_t)VXGI_PIXELS * sizeof(Vec3));
    uint8_t *ldr = (uint8_t *)glorp_malloc((size_t)VXGI_PIXELS * 3u);
    int16_t *qhdr = (int16_t *)glorp_malloc((size_t)VXGI_PIXELS * 3u * sizeof(int16_t));

    if (!scene || !cm || !gbuf || !hdr || !ldr || !qhdr) return 0ULL;
    if (!clipmap_alloc(cm)) return 0ULL;

    uint64_t digest = glorp_fnv1a64_init();

    const Vec3 cam_positions[2] = {
        { 0.0f,  2.75f, 6.20f },
        { 1.35f, 3.05f, 5.85f }
    };
    const Vec3 cam_targets[2] = {
        { 0.0f,  2.45f, -0.50f },
        { -0.25f, 2.35f, -0.75f }
    };
    const Vec3 focus_centers[2] = {
        { 0.0f, 2.60f, 0.0f },
        { -0.15f, 2.65f, -0.15f }
    };

    for (int32_t frame = 0; frame < 2; frame++) {
        scene_build(scene, frame);
        clipmap_voxelize_and_filter(cm, scene, focus_centers[frame]);
        scene_render_gbuffer(scene, cam_positions[frame], cam_targets[frame], gbuf);
        vxgi_shade_frame(scene, cm, gbuf, cam_positions[frame], hdr, ldr);

        /* Quantize HDR radiance to deterministic Q8.7 fixed-point for robust hashing */
        for (int32_t i = 0; i < VXGI_PIXELS; i++) {
            float rx = clampf(hdr[i].x, 0.0f, 250.0f);
            float ry = clampf(hdr[i].y, 0.0f, 250.0f);
            float rz = clampf(hdr[i].z, 0.0f, 250.0f);
            qhdr[i * 3 + 0] = (int16_t)floorf(rx * 128.0f + 0.5f);
            qhdr[i * 3 + 1] = (int16_t)floorf(ry * 128.0f + 0.5f);
            qhdr[i * 3 + 2] = (int16_t)floorf(rz * 128.0f + 0.5f);
        }

        uint64_t h_ldr = XXH64(ldr, (size_t)VXGI_PIXELS * 3u, 0x56584749ULL + (uint64_t)frame);
        uint64_t h_hdr = XXH64(qhdr, (size_t)VXGI_PIXELS * 3u * sizeof(int16_t), 0x47493344ULL + (uint64_t)frame);
        uint64_t h_mip = clipmap_energy_digest(cm);

        digest = glorp_fnv1a64_u64(digest, h_ldr);
        digest = glorp_fnv1a64_u64(digest, h_hdr);
        digest = glorp_fnv1a64_u64(digest, h_mip);
    }

    return digest;
}
