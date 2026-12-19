#include "glorp_shim.h"
#include "xxhash.h"

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

#include "bdpt.h"

#define IMG_WIDTH  64
#define IMG_HEIGHT 64
#define IMG_SPP    10

static inline float aces_tonemap(float x) {
    if (x < 0.0f) x = 0.0f;
    const float a = 2.51f;
    const float b = 0.03f;
    const float c = 2.43f;
    const float d = 0.59f;
    const float e = 0.14f;
    float num = x * (a * x + b);
    float den = x * (c * x + d) + e;
    return clampf(num / den, 0.0f, 1.0f);
}

static inline uint8_t to_srgb8(float linear) {
    float mapped = aces_tonemap(linear);
    float gamma = powf(mapped, 1.0f / 2.2f);
    int v = (int)(gamma * 255.0f + 0.5f);
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    return (uint8_t)v;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    Scene *scene = (Scene *)glorp_malloc(sizeof(Scene));
    BVH *bvh = (BVH *)glorp_malloc(sizeof(BVH));
    BdptFilm *film = (BdptFilm *)glorp_malloc(sizeof(BdptFilm));

    scene_build_cornell_caustics(scene, IMG_WIDTH, IMG_HEIGHT);
    bvh_build(bvh, scene);

    int npix = IMG_WIDTH * IMG_HEIGHT;
    film->width = IMG_WIDTH;
    film->height = IMG_HEIGHT;
    film->spp = IMG_SPP;
    film->direct_pixels = (Vec3 *)glorp_malloc((size_t)npix * sizeof(Vec3));
    film->splat_pixels = (Vec3 *)glorp_malloc((size_t)npix * sizeof(Vec3));

    bdpt_render(scene, bvh, film);

    /* Combine direct + light-tracing splat film, ACES tonemap, and quantize to RGBA8 */
    uint8_t *rgba = (uint8_t *)glorp_malloc((size_t)npix * 4u);
    float splat_scale = 1.0f / (float)IMG_SPP;
    double total_hdr_luma = 0.0;

    for (int i = 0; i < npix; i++) {
        Vec3 c = v3_smadd(film->splat_pixels[i], splat_scale, film->direct_pixels[i]);
        total_hdr_luma += (double)v3_luminance(c);
        rgba[i * 4 + 0] = to_srgb8(c.x);
        rgba[i * 4 + 1] = to_srgb8(c.y);
        rgba[i * 4 + 2] = to_srgb8(c.z);
        rgba[i * 4 + 3] = 255u;
    }

    /* Encode rendered image into lossless QOI bitstream (vendor/qoi) */
    qoi_desc desc;
    desc.width = (unsigned int)IMG_WIDTH;
    desc.height = (unsigned int)IMG_HEIGHT;
    desc.channels = 4;
    desc.colorspace = QOI_SRGB;
    int qoi_len = 0;
    void *qoi_bytes = qoi_encode(rgba, &desc, &qoi_len);

    /* Hash QOI encoded output + MIS strategy matrix + ray count via xxHash64 (vendor/xxHash) */
    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x6264707433303236ULL);
    if (qoi_bytes && qoi_len > 0) {
        XXH64_update(st, qoi_bytes, (size_t)qoi_len);
    }
    XXH64_update(st, &film->total_rays, sizeof(film->total_rays));
    XXH64_update(st, film->mis_count, sizeof(film->mis_count));

    /* Quantize MIS matrix luma & weights to 1e-4 fixed-point for rock-solid determinism */
    for (int s = 0; s <= BDPT_MAX_LIGHT_VERTS; s++) {
        for (int t = 0; t <= BDPT_MAX_CAM_VERTS; t++) {
            uint64_t q_luma = (uint64_t)(film->mis_luma[s][t] * 1000.0 + 0.5);
            uint64_t q_wsum = (uint64_t)(film->mis_weight_sum[s][t] * 1000.0 + 0.5);
            XXH64_update(st, &q_luma, sizeof(q_luma));
            XXH64_update(st, &q_wsum, sizeof(q_wsum));
        }
    }
    uint64_t q_total_luma = (uint64_t)(total_hdr_luma * 1000.0 + 0.5);
    XXH64_update(st, &q_total_luma, sizeof(q_total_luma));

    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);
    return digest;
}
