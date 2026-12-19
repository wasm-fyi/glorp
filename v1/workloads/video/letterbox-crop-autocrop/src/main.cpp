#include "autocrop.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdint.h>
#include <string.h>

using glorp::video::AutocropConfig;
using glorp::video::CropRect;
using glorp::video::TemporalAutocrop;

static constexpr uint16_t FRAME_W = 320;
static constexpr uint16_t FRAME_H = 180;
static constexpr uint16_t FRAME_STRIDE = 320;

static void synthesize_video_frame(uint8_t* buf, uint32_t frame_idx,
                                   uint16_t active_l, uint16_t active_t,
                                   uint16_t active_r, uint16_t active_b,
                                   bool dark_fade, bool subtitle_flash) {
    uint64_t rng = 0x9E3779B97F4A7C15ULL ^ (static_cast<uint64_t>(frame_idx) * 0xBF58476D1CE4E5B9ULL);

    for (uint16_t y = 0; y < FRAME_H; ++y) {
        uint8_t* row = buf + static_cast<size_t>(y) * FRAME_STRIDE;
        for (uint16_t x = 0; x < FRAME_W; ++x) {
            uint64_t z = glorp_splitmix64(&rng);
            uint8_t noise = static_cast<uint8_t>(z & 0x07u); // subtle compression noise [0..7]

            if (dark_fade) {
                row[x] = static_cast<uint8_t>(4u + (noise >> 1));
                continue;
            }

            const bool inside = (x >= active_l && x < active_r && y >= active_t && y < active_b);
            if (!inside) {
                // Black bar with MPEG ringing near edges and low compression floor
                row[x] = static_cast<uint8_t>(8u + noise);
                continue;
            }

            // Active cinema content: moving diagonal wave + bright edges + textured blocks
            uint32_t px = static_cast<uint32_t>(x) + frame_idx * 5u;
            uint32_t py = static_cast<uint32_t>(y) + frame_idx * 3u;
            uint32_t luma = 36u + ((px * 3u + py * 5u) & 0x7Fu);
            if (((x >> 4) ^ (y >> 4) ^ frame_idx) & 1u) {
                luma += 48u;
            }
            if (luma > 235u) luma = 235u;
            row[x] = static_cast<uint8_t>(luma);
        }
    }

    // Transient 2-frame subtitle bar inside bottom letterbox (must be ignored by temporal hysteresis)
    if (subtitle_flash && active_b + 12 <= FRAME_H) {
        for (uint16_t y = active_b + 4; y < active_b + 10; ++y) {
            uint8_t* row = buf + static_cast<size_t>(y) * FRAME_STRIDE;
            for (uint16_t x = 110; x < 210; ++x) {
                if (((x + y) & 3u) == 0u) row[x] = 220u;
            }
        }
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t* frame_buf = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(FRAME_STRIDE) * FRAME_H));
    uint8_t* crop_buf = static_cast<uint8_t*>(glorp_malloc(static_cast<size_t>(FRAME_W) * FRAME_H));

    AutocropConfig cfg{
        /* luma_threshold */        20,
        /* outlier_divisor */       80,
        /* min_active_percent */    25,
        /* expand_confirm_frames */ 2,
        /* shrink_confirm_frames */ 4,
        /* align_even */            1
    };

    TemporalAutocrop detector(FRAME_W, FRAME_H, cfg);
    XXH64_state_t* xxh = XXH64_createState();
    XXH64_reset(xxh, 0x20260403ULL);

    // 40-frame multi-aspect test sequence:
    //  0..11: 2.39:1 cinemascope (0, 24, 320, 156) with subtitle flash on frames 6..7
    // 12..15: 4-frame fade to black (must preserve previous crop)
    // 16..27: 4:3 pillarbox (40, 0, 280, 180)
    // 28..39: full 16:9 (0, 0, 320, 180)
    CropRect r_scope_end{};
    CropRect r_fade_end{};
    CropRect r_pillar_end{};
    CropRect r_full_end{};

    for (uint32_t f = 0; f < 40; ++f) {
        uint16_t al = 0, at = 0, ar = FRAME_W, ab = FRAME_H;
        bool dark = false;
        bool sub = false;

        if (f < 12) {
            at = 24; ab = 156;
            sub = (f == 6 || f == 7);
        } else if (f < 16) {
            dark = true;
        } else if (f < 28) {
            al = 40; ar = 280;
        }

        synthesize_video_frame(frame_buf, f, al, at, ar, ab, dark, sub);
        CropRect r = detector.process_frame(frame_buf, FRAME_STRIDE);

        if (f == 11) r_scope_end = r;
        if (f == 15) r_fade_end = r;
        if (f == 27) r_pillar_end = r;
        if (f == 39) r_full_end = r;

        TemporalAutocrop::extract_cropped_luma(frame_buf, FRAME_STRIDE, r, crop_buf);
        const uint16_t rect_vals[4] = {r.left, r.top, r.right, r.bottom};
        XXH64_update(xxh, rect_vals, sizeof(rect_vals));
        XXH64_update(xxh, crop_buf, static_cast<size_t>(r.width()) * r.height());
    }

    // Invariant checks verifying authentic temporal autocrop behavior
    if (r_scope_end != CropRect{0, 24, 320, 156}) return 0xDEAD0001ULL;
    if (r_fade_end != r_scope_end) return 0xDEAD0002ULL;
    if (detector.dark_frames_skipped() != 4) return 0xDEAD0003ULL;
    if (r_pillar_end != CropRect{40, 0, 280, 180}) return 0xDEAD0004ULL;
    if (r_full_end != CropRect{0, 0, 320, 180}) return 0xDEAD0005ULL;

    uint64_t digest = XXH64_digest(xxh);
    XXH64_freeState(xxh);
    glorp_free(crop_buf);
    glorp_free(frame_buf);
    return digest;
}
