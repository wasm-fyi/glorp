#include "klt.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "xxhash.h"

void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

static void synthesize_video_frame(klt::ImageF& img, int frame_idx) {
    const int w = klt::kWidth;
    const int h = klt::kHeight;
    img.alloc(w, h);

    /* Known smooth camera drift + slight rotation across 8 frames */
    float t = static_cast<float>(frame_idx);
    float ang = t * 0.018f;
    float ca = cosf(ang), sa = sinf(ang);
    float shift_x = t * 1.45f;
    float shift_y = t * 0.85f;
    float cx = static_cast<float>(w) * 0.5f;
    float cy = static_cast<float>(h) * 0.5f;

    /* Independently moving foreground sprite block (forces affine outlier rejection!) */
    float spr_x = 24.0f + t * 2.8f;
    float spr_y = 92.0f - t * 2.2f;

    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            float dx = static_cast<float>(x) - cx;
            float dy = static_cast<float>(y) - cy;
            /* Inverse camera transform to sample world-space texture */
            float wx = (dx * ca + dy * sa + cx - shift_x) / static_cast<float>(w);
            float wy = (-dx * sa + dy * ca + cy - shift_y) / static_cast<float>(h);

            float fbm = stb_perlin_fbm_noise3(wx * 9.0f, wy * 9.0f, 0.55f, 2.1f, 0.55f, 4);
            float ridge = stb_perlin_ridge_noise3(wx * 5.5f, wy * 5.5f, 1.8f, 2.0f, 0.5f, 1.0f, 3);
            float grid = sinf(wx * 56.0f) * cosf(wy * 56.0f);
            float val = 128.0f + 58.0f * fbm + 38.0f * ridge + 36.0f * grid;

            /* Moving foreground textured block */
            float sx = static_cast<float>(x) - spr_x;
            float sy = static_cast<float>(y) - spr_y;
            if (sx >= 0.0f && sx < 20.0f && sy >= 0.0f && sy < 20.0f) {
                float pat = sinf(sx * 1.1f) * cosf(sy * 1.1f);
                val = 140.0f + 85.0f * pat;
            }

            if (val < 0.0f) val = 0.0f;
            if (val > 255.0f) val = 255.0f;
            img.at(x, y) = val;
        }
    }
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    klt::FeatureTrack pool[klt::kMaxTracks];
    uint32_t next_id = 1;

    klt::ImageF frame0;
    synthesize_video_frame(frame0, 0);
    klt::Pyramid pyr_prev;
    klt::build_pyramid(frame0, pyr_prev);
    glorp_free(frame0.data);

    int initial_seeded = klt::reseed_shi_tomasi(
        pyr_prev.lvl[0], pool, klt::kMaxTracks, next_id, 18.0f, 8.0f
    );

    uint64_t traj_hash = XXH64(nullptr, 0, 0x4B4C545F54524143ULL);
    int total_tracked_steps = 0;
    int total_fb_rejected = 0;
    int total_affine_rejected = 0;
    int total_reseeded = initial_seeded;

    for (int f = 1; f < klt::kNumFrames; ++f) {
        klt::ImageF frame_cur;
        synthesize_video_frame(frame_cur, f);
        klt::Pyramid pyr_curr;
        klt::build_pyramid(frame_cur, pyr_curr);
        glorp_free(frame_cur.data);

        int cand_slot[klt::kMaxTracks];
        float px[klt::kMaxTracks], py[klt::kMaxTracks];
        float qx[klt::kMaxTracks], qy[klt::kMaxTracks];
        bool inl_mask[klt::kMaxTracks];
        int n_cand = 0;

        for (int i = 0; i < klt::kMaxTracks; ++i) {
            if (!pool[i].active) continue;
            float nx = 0.0f, ny = 0.0f, fb_err = 0.0f;
            if (klt::track_single_lk_fb(pyr_prev, pyr_curr, pool[i].x, pool[i].y, nx, ny, fb_err)) {
                cand_slot[n_cand] = i;
                px[n_cand] = pool[i].x;
                py[n_cand] = pool[i].y;
                qx[n_cand] = nx;
                qy[n_cand] = ny;
                pool[i].fb_err = fb_err;
                ++n_cand;
            } else {
                pool[i].active = false;
                ++total_fb_rejected;
            }
        }

        klt::AffineModel aff = klt::estimate_affine_ransac(
            px, py, qx, qy, inl_mask, n_cand, 1.5f, 0x9E3779B97F4A7C15ULL + static_cast<uint64_t>(f)
        );

        for (int k = 0; k < n_cand; ++k) {
            int slot = cand_slot[k];
            if (inl_mask[k]) {
                pool[slot].x = qx[k];
                pool[slot].y = qy[k];
                pool[slot].age += 1;
                ++total_tracked_steps;

                int32_t rec[4] = {
                    static_cast<int32_t>(pool[slot].id),
                    static_cast<int32_t>(pool[slot].x * 100.0f),
                    static_cast<int32_t>(pool[slot].y * 100.0f),
                    static_cast<int32_t>(pool[slot].fb_err * 1000.0f)
                };
                traj_hash = XXH64(rec, sizeof(rec), traj_hash);
            } else {
                pool[slot].active = false;
                ++total_affine_rejected;
            }
        }

        int32_t aff_q[7] = {
            static_cast<int32_t>(aff.a00 * 10000.0f),
            static_cast<int32_t>(aff.a01 * 10000.0f),
            static_cast<int32_t>(aff.tx * 1000.0f),
            static_cast<int32_t>(aff.a10 * 10000.0f),
            static_cast<int32_t>(aff.a11 * 10000.0f),
            static_cast<int32_t>(aff.ty * 1000.0f),
            aff.inliers
        };
        traj_hash = XXH64(aff_q, sizeof(aff_q), traj_hash);

        /* Re-seed vacant slots using Shi-Tomasi on current frame */
        total_reseeded += klt::reseed_shi_tomasi(
            pyr_curr.lvl[0], pool, klt::kMaxTracks, next_id, 18.0f, 8.0f
        );

        klt::free_pyramid(pyr_prev);
        pyr_prev = pyr_curr;
    }

    klt::free_pyramid(pyr_prev);

    int active_end = 0;
    for (int i = 0; i < klt::kMaxTracks; ++i) {
        if (pool[i].active) ++active_end;
    }

    if (initial_seeded < 20 || active_end < 20 || total_tracked_steps < 150) {
        return 0xDEAD000500000000ULL | static_cast<uint64_t>(total_tracked_steps);
    }

    uint64_t summary[6];
    summary[0] = traj_hash;
    summary[1] = static_cast<uint64_t>(total_tracked_steps);
    summary[2] = static_cast<uint64_t>(total_fb_rejected);
    summary[3] = static_cast<uint64_t>(total_affine_rejected);
    summary[4] = static_cast<uint64_t>(total_reseeded);
    summary[5] = static_cast<uint64_t>(active_end);

    return XXH64(summary, sizeof(summary), 0x717261636B4B4C54ULL);
}
