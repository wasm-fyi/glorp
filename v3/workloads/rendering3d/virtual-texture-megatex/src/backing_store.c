#define STB_PERLIN_IMPLEMENTATION
#include "svt.h"
#include "stb_perlin.h"
#include "lz4.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static uint32_t mip_grid_dim(uint32_t mip) {
    return 4u >> mip; /* mip0=4, mip1=2, mip2=1 */
}

uint32_t svt_vpage_index(uint32_t udim, uint32_t mip, uint32_t px, uint32_t py) {
    uint32_t base = udim * SVT_PAGES_PER_UDIM;
    if (mip == 0u) return base + py * 4u + px;
    if (mip == 1u) return base + 16u + py * 2u + px;
    return base + 20u;
}

static uint32_t clamp_u8(float x) {
    if (x <= 0.0f) return 0u;
    if (x >= 255.0f) return 255u;
    return (uint32_t)(x + 0.5f);
}

static void synth_udim_texel(uint32_t udim, float u, float v, uint8_t out_rgba[4]) {
    float freq = 6.0f + (float)udim * 2.5f;
    float n1 = stb_perlin_noise3_seed(u * freq, v * freq, (float)udim * 1.37f, 0, 0, 0, (int)(17u + udim * 13u));
    float n2 = stb_perlin_noise3_seed(u * freq * 2.5f, v * freq * 2.5f, 3.1f, 0, 0, 0, (int)(91u + udim * 7u));
    float fbm = 0.5f + 0.35f * n1 + 0.18f * n2;

    float r = 0.0f, g = 0.0f, b = 0.0f;
    if (udim == 0u) {
        /* UDIM 1001: Terracotta / sandstone masonry with mortar grid */
        float gx = fabsf(fmodf(u * 16.0f, 1.0f) - 0.5f);
        float gy = fabsf(fmodf(v * 16.0f, 1.0f) - 0.5f);
        float mortar = (gx > 0.44f || gy > 0.44f) ? 0.42f : 1.0f;
        r = (0.76f * fbm + 0.12f) * mortar;
        g = (0.44f * fbm + 0.08f) * mortar;
        b = (0.28f * fbm + 0.06f) * mortar;
    } else if (udim == 1u) {
        /* UDIM 1002: Brushed anodized titanium + panel seams */
        float seam = (fmodf(u * 8.0f, 1.0f) < 0.06f || fmodf(v * 8.0f, 1.0f) < 0.06f) ? 0.35f : 1.0f;
        float aniso = 0.5f + 0.5f * sinf(u * 180.0f + n2 * 4.0f);
        r = (0.46f * fbm + 0.16f * aniso) * seam;
        g = (0.52f * fbm + 0.18f * aniso) * seam;
        b = (0.62f * fbm + 0.22f * aniso) * seam;
    } else if (udim == 2u) {
        /* UDIM 1011: Mossy basalt / foliage veins */
        float vein = fabsf(n1 + 0.5f * n2);
        r = 0.18f + 0.32f * vein;
        g = 0.34f + 0.48f * fbm;
        b = 0.16f + 0.18f * vein;
    } else {
        /* UDIM 1012: Gilded copper filigree */
        float ring = 0.5f + 0.5f * cosf((u * 12.0f + n1 * 1.5f) * 3.1415926f) * sinf((v * 12.0f + n2 * 1.5f) * 3.1415926f);
        r = 0.68f * fbm + 0.30f * ring;
        g = 0.50f * fbm + 0.24f * ring;
        b = 0.18f + 0.14f * ring;
    }

    out_rgba[0] = (uint8_t)clamp_u8(r * 255.0f);
    out_rgba[1] = (uint8_t)clamp_u8(g * 255.0f);
    out_rgba[2] = (uint8_t)clamp_u8(b * 255.0f);
    out_rgba[3] = 255u;
}

static void downsample_2x2(const uint8_t *src, uint8_t *dst, uint32_t dst_x0, uint32_t dst_y0) {
    for (uint32_t y = 0; y < 64u; y++) {
        for (uint32_t x = 0; x < 64u; x++) {
            uint32_t sx = x * 2u;
            uint32_t sy = y * 2u;
            const uint8_t *p00 = src + (sy * 128u + sx) * 4u;
            const uint8_t *p10 = p00 + 4u;
            const uint8_t *p01 = p00 + 128u * 4u;
            const uint8_t *p11 = p01 + 4u;
            uint8_t *out = dst + ((dst_y0 + y) * 128u + (dst_x0 + x)) * 4u;
            for (uint32_t c = 0; c < 4u; c++) {
                out[c] = (uint8_t)(((uint32_t)p00[c] + p10[c] + p01[c] + p11[c] + 2u) >> 2);
            }
        }
    }
}

void svt_build_backing_store(VirtualBackingStore *store) {
    store->total_raw_bytes = 0;
    store->total_compressed_bytes = 0;

    uint8_t *mip0_buf = (uint8_t *)glorp_malloc(SVT_PAGE_BYTES);
    uint8_t *mip1_buf = (uint8_t *)glorp_malloc(SVT_PAGE_BYTES);
    uint8_t *mip2_buf = (uint8_t *)glorp_malloc(SVT_PAGE_BYTES);
    int max_lz4 = LZ4_compressBound((int)SVT_PAGE_BYTES);
    uint8_t *lz4_tmp = (uint8_t *)glorp_malloc((size_t)max_lz4);

    for (uint32_t udim = 0; udim < SVT_NUM_UDIMS; udim++) {
        memset(mip2_buf, 0, SVT_PAGE_BYTES);
        for (uint32_t m1y = 0; m1y < 2u; m1y++) {
            for (uint32_t m1x = 0; m1x < 2u; m1x++) {
                memset(mip1_buf, 0, SVT_PAGE_BYTES);
                for (uint32_t suby = 0; suby < 2u; suby++) {
                    for (uint32_t subx = 0; subx < 2u; subx++) {
                        uint32_t px = m1x * 2u + subx;
                        uint32_t py = m1y * 2u + suby;
                        /* Synthesize 128x128 mip-0 page */
                        for (uint32_t ty = 0; ty < SVT_PAGE_DIM; ty++) {
                            float v = ((float)(py * SVT_PAGE_DIM + ty) + 0.5f) / 512.0f;
                            for (uint32_t tx = 0; tx < SVT_PAGE_DIM; tx++) {
                                float u = ((float)(px * SVT_PAGE_DIM + tx) + 0.5f) / 512.0f;
                                synth_udim_texel(udim, u, v, mip0_buf + (ty * SVT_PAGE_DIM + tx) * 4u);
                            }
                        }
                        /* Downsample into quadrant of mip1 */
                        downsample_2x2(mip0_buf, mip1_buf, subx * 64u, suby * 64u);

                        /* Compress mip0 page with LZ4 */
                        uint32_t idx0 = svt_vpage_index(udim, 0u, px, py);
                        int csz0 = LZ4_compress_default((const char *)mip0_buf, (char *)lz4_tmp, (int)SVT_PAGE_BYTES, max_lz4);
                        VirtualPageEntry *e0 = &store->pages[idx0];
                        e0->lz4_data = (uint8_t *)glorp_malloc((size_t)csz0);
                        memcpy(e0->lz4_data, lz4_tmp, (size_t)csz0);
                        e0->lz4_bytes = csz0;
                        e0->raw_xxh64 = XXH64(mip0_buf, SVT_PAGE_BYTES, 0x9e3779b97f4a7c15ULL);
                        e0->udim = (uint8_t)udim;
                        e0->mip = 0;
                        e0->px = (uint8_t)px;
                        e0->py = (uint8_t)py;
                        store->total_raw_bytes += SVT_PAGE_BYTES;
                        store->total_compressed_bytes += (uint64_t)csz0;
                    }
                }
                /* Downsample mip1 into quadrant of mip2 */
                downsample_2x2(mip1_buf, mip2_buf, m1x * 64u, m1y * 64u);

                uint32_t idx1 = svt_vpage_index(udim, 1u, m1x, m1y);
                int csz1 = LZ4_compress_default((const char *)mip1_buf, (char *)lz4_tmp, (int)SVT_PAGE_BYTES, max_lz4);
                VirtualPageEntry *e1 = &store->pages[idx1];
                e1->lz4_data = (uint8_t *)glorp_malloc((size_t)csz1);
                memcpy(e1->lz4_data, lz4_tmp, (size_t)csz1);
                e1->lz4_bytes = csz1;
                e1->raw_xxh64 = XXH64(mip1_buf, SVT_PAGE_BYTES, 0x9e3779b97f4a7c15ULL);
                e1->udim = (uint8_t)udim;
                e1->mip = 1;
                e1->px = (uint8_t)m1x;
                e1->py = (uint8_t)m1y;
                store->total_raw_bytes += SVT_PAGE_BYTES;
                store->total_compressed_bytes += (uint64_t)csz1;
            }
        }
        uint32_t idx2 = svt_vpage_index(udim, 2u, 0u, 0u);
        int csz2 = LZ4_compress_default((const char *)mip2_buf, (char *)lz4_tmp, (int)SVT_PAGE_BYTES, max_lz4);
        VirtualPageEntry *e2 = &store->pages[idx2];
        e2->lz4_data = (uint8_t *)glorp_malloc((size_t)csz2);
        memcpy(e2->lz4_data, lz4_tmp, (size_t)csz2);
        e2->lz4_bytes = csz2;
        e2->raw_xxh64 = XXH64(mip2_buf, SVT_PAGE_BYTES, 0x9e3779b97f4a7c15ULL);
        e2->udim = (uint8_t)udim;
        e2->mip = 2;
        e2->px = 0;
        e2->py = 0;
        store->total_raw_bytes += SVT_PAGE_BYTES;
        store->total_compressed_bytes += (uint64_t)csz2;
    }

    glorp_free(lz4_tmp);
    glorp_free(mip2_buf);
    glorp_free(mip1_buf);
    glorp_free(mip0_buf);
}
