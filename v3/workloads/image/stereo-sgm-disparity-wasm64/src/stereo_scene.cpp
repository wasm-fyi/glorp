#include "stereo_scene.hpp"

#include <math.h>
#include <string.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

namespace sgm {

namespace {

inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

inline uint8_t clamp_u8(float v) {
    if (v <= 0.0f) return 0;
    if (v >= 255.0f) return 255;
    return static_cast<uint8_t>(v + 0.5f);
}

// Compute procedural 3D surface texture value at world surface coordinates (u, v, layer)
// combining Perlin fBm, ridge detail, and micro-hatching so Census 5x5 descriptors are rich.
float sample_surface_albedo(float u, float v, float layer, int scene_id) {
    const float fbm = stb_perlin_fbm_noise3(u * 0.085f, v * 0.085f, layer * 0.7f + scene_id * 3.1f, 2.0f, 0.52f, 4);
    const float ridge = stb_perlin_ridge_noise3(u * 0.14f + 5.2f, v * 0.14f - 2.7f, layer * 1.1f, 2.0f, 0.5f, 1.0f, 3);
    const float fine = stb_perlin_noise3(u * 0.38f, v * 0.38f, layer * 2.3f, 0, 0, 0);
    const float val = 112.0f + 58.0f * fbm + 32.0f * (ridge - 0.5f) + 28.0f * fine;
    return clampf(val, 10.0f, 246.0f);
}

// Evaluate true scene depth (as left-view disparity in [2.0, 26.0]) and surface ID
// for pixel (x, y) in the left rectified camera.
void eval_scene_geometry(int scene_id, int x, int y, float &disp_out, float &layer_out) {
    const float fx = static_cast<float>(x);
    const float fy = static_cast<float>(y);

    if (scene_id == 0) {
        // Slanted textured background wall
        float d = 3.0f + 0.032f * fx + 0.028f * fy;
        float layer = 0.2f;

        // Mid-ground stepped terrace box
        if (x >= 18 && x < 72 && y >= 48 && y < 86) {
            float d_box = 11.5f + 0.04f * (fx - 18.0f);
            if (d_box > d) {
                d = d_box;
                layer = 1.4f;
            }
        }

        // Foreground curved dome / ellipsoid
        const float dx = (fx - 76.0f) / 24.0f;
        const float dy = (fy - 44.0f) / 21.0f;
        const float r2 = dx * dx + dy * dy;
        if (r2 < 1.0f) {
            const float z = sqrtf(1.0f - r2);
            const float d_dome = 16.0f + 8.5f * z;
            if (d_dome > d) {
                d = d_dome;
                layer = 2.8f;
            }
        }

        // Foreground narrow vertical pillar on right-center (strong occlusion zone)
        if (x >= 96 && x < 114 && y >= 14 && y < 82) {
            const float d_pillar = 21.0f + 0.03f * (fy - 14.0f);
            if (d_pillar > d) {
                d = d_pillar;
                layer = 4.1f;
            }
        }

        disp_out = d;
        layer_out = layer;
    } else {
        // Scene 1: dual opposing slanted planes + foreground diamond prism + floating bar
        float d = (x < 64)
            ? (4.0f + 0.11f * fx + 0.02f * fy)
            : (11.0f - 0.09f * (fx - 64.0f) + 0.035f * fy);
        float layer = 0.5f;

        // Foreground horizontal bridge bar
        if (x >= 24 && x < 116 && y >= 22 && y < 38) {
            float d_bar = 18.0f + 0.045f * (fx - 24.0f);
            if (d_bar > d) {
                d = d_bar;
                layer = 2.1f;
            }
        }

        // Foreground rotated diamond prism
        const float manhattan = fabsf(fx - 66.0f) * 0.85f + fabsf(fy - 66.0f);
        if (manhattan < 22.0f) {
            float d_prism = 15.0f + 0.42f * (22.0f - manhattan);
            if (d_prism > d) {
                d = d_prism;
                layer = 3.5f;
            }
        }

        disp_out = d;
        layer_out = layer;
    }
}

} // namespace

void synthesize_stereo_scene(int scene_id, StereoPair &out) {
    constexpr int N = IMG_W * IMG_H;
    out.left = static_cast<uint8_t *>(glorp_calloc(N, sizeof(uint8_t)));
    out.right = static_cast<uint8_t *>(glorp_calloc(N, sizeof(uint8_t)));
    out.gt_disp = static_cast<float *>(glorp_calloc(N, sizeof(float)));
    out.gt_occ = static_cast<uint8_t *>(glorp_calloc(N, sizeof(uint8_t)));

    // Temporary Z-buffer (disparity buffer) for right view forward splatting + exact occlusion test
    ArenaBuffer<float> right_best_disp(N);
    ArenaBuffer<float> right_accum_val(N);
    ArenaBuffer<float> right_accum_w(N);
    for (int i = 0; i < N; ++i) {
        right_best_disp[i] = -1.0f;
    }

    // Radiometric camera difference between left and right views (Census is invariant to monotonic changes)
    const float right_gain = (scene_id == 0) ? 1.07f : 0.94f;
    const float right_bias = (scene_id == 0) ? 5.0f : -4.0f;

    // Pass 1: Synthesize left image & ground-truth disparity, and build right-camera visibility Z-buffer
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            float d = 0.0f;
            float layer = 0.0f;
            eval_scene_geometry(scene_id, x, y, d, layer);
            const int idx = y * IMG_W + x;
            out.gt_disp[idx] = d;

            // Surface albedo at left pixel
            const float albedo = sample_surface_albedo(static_cast<float>(x), static_cast<float>(y), layer, scene_id);
            out.left[idx] = clamp_u8(albedo);

            // Project left pixel (x, y) to right camera coordinate xr = x - d
            const float xr = static_cast<float>(x) - d;
            const int xr0 = static_cast<int>(floorf(xr));
            const float frac = xr - static_cast<float>(xr0);

            const float right_val = clampf(albedo * right_gain + right_bias, 2.0f, 253.0f);

            // Splat to adjacent right pixels respecting Z-buffer (larger disparity = closer to camera)
            for (int k = 0; k <= 1; ++k) {
                const int rx = xr0 + k;
                if (rx < 0 || rx >= IMG_W) continue;
                const float w = (k == 0) ? (1.0f - frac) : frac;
                if (w <= 0.001f) continue;
                const int ridx = y * IMG_W + rx;
                if (d > right_best_disp[ridx] + 0.6f) {
                    right_best_disp[ridx] = d;
                    right_accum_val[ridx] = right_val * w;
                    right_accum_w[ridx] = w;
                } else if (fabsf(d - right_best_disp[ridx]) <= 0.6f) {
                    if (d > right_best_disp[ridx]) right_best_disp[ridx] = d;
                    right_accum_val[ridx] += right_val * w;
                    right_accum_w[ridx] += w;
                }
            }
        }
    }

    // Pass 2: Finalize right image (fill disoccluded right-view background pixels with coherent background texture)
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            const int ridx = y * IMG_W + x;
            if (right_accum_w[ridx] > 0.01f) {
                out.right[ridx] = clamp_u8(right_accum_val[ridx] / right_accum_w[ridx]);
            } else {
                // Background visible only in right camera (shifted by approximate background disparity)
                const float bg_x = static_cast<float>(x) + 4.5f;
                const float bg_albedo = sample_surface_albedo(bg_x, static_cast<float>(y), 0.2f, scene_id);
                out.right[ridx] = clamp_u8(bg_albedo * right_gain + right_bias);
            }
        }
    }

    // Pass 3: Mark ground-truth left-view occluded pixels (out of right FOV or hidden behind closer object)
    for (int y = 0; y < IMG_H; ++y) {
        for (int x = 0; x < IMG_W; ++x) {
            const int idx = y * IMG_W + x;
            const float d = out.gt_disp[idx];
            const int rx = static_cast<int>(floorf(static_cast<float>(x) - d + 0.5f));
            if (rx < 0 || rx >= IMG_W) {
                out.gt_occ[idx] = 1;
            } else {
                const float r_vis_d = right_best_disp[y * IMG_W + rx];
                out.gt_occ[idx] = (r_vis_d > d + 0.85f) ? 1 : 0;
            }
        }
    }
}

} // namespace sgm
