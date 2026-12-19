#include "kawase.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

#define BASE_W 256
#define BASE_H 192

uint64_t benchmark(void) {
    glorp_heap_reset();

    size_t base_bytes = (size_t)BASE_W * BASE_H * 4u * sizeof(float);
    BloomMip hdr_base = { BASE_W, BASE_H, (float *)glorp_malloc(base_bytes) };
    BloomMip hdr_stage = { BASE_W, BASE_H, (float *)glorp_malloc(base_bytes) };
    uint8_t *out_rgba8 = (uint8_t *)glorp_malloc((size_t)BASE_W * BASE_H * 4u);

    if (!hdr_base.rgba || !hdr_stage.rgba || !out_rgba8) {
        return 0xDEAD0001ULL;
    }

    BloomMip mips[KAWASE_MIPS];
    int32_t mw = BASE_W / 2;
    int32_t mh = BASE_H / 2;
    for (int i = 0; i < KAWASE_MIPS; i++) {
        mips[i].width = mw;
        mips[i].height = mh;
        mips[i].rgba = (float *)glorp_malloc((size_t)mw * mh * 4u * sizeof(float));
        if (!mips[i].rgba) return 0xDEAD0002ULL;
        mw >>= 1;
        mh >>= 1;
    }

    uint64_t digest = glorp_fnv1a64_init();
    for (int32_t frame = 0; frame < 2; frame++) {
        kawase_synthesize_hdr_scene(&hdr_base, frame);
        /* Stage via bulk-memory memcpy */
        memcpy(hdr_stage.rgba, hdr_base.rgba, base_bytes);

        /* Prefilter + Karis 2x2 downsample into Mip 0 */
        kawase_prefilter_karis(&hdr_stage, &mips[0], 1.15f, 0.45f);

        /* Dual Kawase downsample chain (Mip 0 -> Mip 4) */
        for (int i = 0; i < KAWASE_MIPS - 1; i++) {
            kawase_downsample_pass(&mips[i], &mips[i + 1], 0.5f);
        }

        /* Dual Kawase upsample chain (Mip 4 -> Mip 0) */
        for (int i = KAWASE_MIPS - 1; i > 0; i--) {
            kawase_upsample_pass(&mips[i], &mips[i - 1], 0.5f, 0.82f);
        }

        /* Composite bloom + ACES filmic tonemap + Bayer dither */
        kawase_composite_tonemap(&hdr_stage, &mips[0], out_rgba8, 0.55f, 0.90f, frame);

        uint64_t h = XXH64(out_rgba8, (size_t)BASE_W * BASE_H * 4u, (uint64_t)(0x4B415741ULL + (uint64_t)frame));
        digest = glorp_fnv1a64_u64(digest, h);
    }
    return digest;
}
