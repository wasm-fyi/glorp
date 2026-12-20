#include "stereo.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

void init_stereo_camera(StereoCamera *cam, double fx, double fy, double cx, double cy, double baseline) {
    cam->fx = fx;
    cam->fy = fy;
    cam->cx = cx;
    cam->cy = cy;
    cam->baseline = baseline;

    memset(cam->P_L, 0, sizeof(cam->P_L));
    cam->P_L[0] = fx;  cam->P_L[2] = cx;
    cam->P_L[5] = fy;  cam->P_L[6] = cy;
    cam->P_L[10] = 1.0;

    memset(cam->P_R, 0, sizeof(cam->P_R));
    cam->P_R[0] = fx;  cam->P_R[2] = cx;  cam->P_R[3] = -fx * baseline;
    cam->P_R[5] = fy;  cam->P_R[6] = cy;
    cam->P_R[10] = 1.0;
}

static inline double sample_texture(double u, double v, int scene_id) {
    // Rich multi-frequency deterministic surface texture for unambiguous Census matching
    uint64_t ix = (uint64_t)((int64_t)floor(u * 4.0) + 10000);
    uint64_t iy = (uint64_t)((int64_t)floor(v * 4.0) + 10000);
    uint64_t h = (ix * 73856093ULL) ^ (iy * 19349663ULL) ^ (uint64_t)(scene_id * 83492791ULL);
    h = (h ^ (h >> 17)) * 0xbf58476d1ce4e5b9ULL;
    double fine = (double)((h >> 24) & 0xFF) * (1.0 / 255.0);

    double wave = 0.5
        + 0.22 * sin(u * 0.43 + v * 0.19)
        + 0.18 * cos(u * 0.27 - v * 0.51)
        + 0.10 * sin((u + v) * 0.89);

    double tex = 35.0 + 180.0 * (0.62 * wave + 0.38 * fine);
    if (tex < 8.0) tex = 8.0;
    if (tex > 246.0) tex = 246.0;
    return tex;
}

static float eval_scene_disparity(int x, int y, int scene_id, double *albedo_out) {
    double fx = (double)x;
    double fy = (double)y;

    if (scene_id == 0) {
        // Corridor floor & back wall baseline disparity
        double d = 4.5 + 0.12 * fy;
        double alb = 1.0;

        // Slanted left wall
        if (x < 46) {
            d = 4.5 + 0.32 * (double)(46 - x) + 0.04 * fy;
            alb = 0.92;
        }
        // Cylindrical robot column on right
        double cx1 = 114.0;
        double dx1 = fx - cx1;
        if (fabs(dx1) < 16.0 && fy > 22.0 && fy < 104.0) {
            double z_off = sqrt(256.0 - dx1 * dx1);
            d = 14.0 + 0.55 * z_off;
            alb = 1.08;
        }
        // Foreground rectangular calibration crate
        if (x >= 56 && x <= 90 && y >= 48 && y <= 92) {
            d = 21.5 + 0.06 * (double)(x - 56);
            alb = 0.86;
        }
        *albedo_out = alb;
        return (float)d;
    } else {
        // Scene 1: Urban road plane, raised curb, parked vehicle block, and sign post
        double d = (y > 68) ? (5.0 + 0.36 * (double)(y - 68)) : (3.5 + 0.02 * fy);
        double alb = 1.0;

        // Raised diagonal curb & sidewalk on left
        if (x < 68 && y > 54) {
            double edge = 42.0 + 0.35 * (double)(y - 54);
            if (fx < edge) {
                d += 4.2;
                alb = 1.05;
            }
        }
        // Parked vehicle block
        if (x >= 76 && x <= 132 && y >= 36 && y <= 84) {
            d = 17.5 + 0.08 * (double)(132 - x);
            alb = 0.88;
        }
        // Roadside pole
        if (x >= 30 && x <= 38 && y >= 14 && y <= 98) {
            d = 24.5;
            alb = 1.12;
        }
        *albedo_out = alb;
        return (float)d;
    }
}

void synthesize_stereo_scene(const StereoCamera *cam, StereoFrame *frame, int scene_id) {
    (void)cam;
    double *left_f = (double *)glorp_malloc(sizeof(double) * STEREO_PIX);
    double *right_f = (double *)glorp_malloc(sizeof(double) * STEREO_PIX);
    float *right_z = (float *)glorp_malloc(sizeof(float) * STEREO_PIX);

    for (int i = 0; i < STEREO_PIX; i++) {
        right_z[i] = -1.0f;
        right_f[i] = 120.0;
    }

    uint64_t rng = 0x5A17C0DE12345678ULL ^ (uint64_t)(scene_id * 999983ULL);

    // Render left image and forward-splat into right image using exact sub-pixel disparity
    for (int y = 0; y < STEREO_H; y++) {
        for (int x = 0; x < STEREO_W; x++) {
            int idx = y * STEREO_W + x;
            double alb = 1.0;
            float d = eval_scene_disparity(x, y, scene_id, &alb);
            if (d < 1.0f) d = 1.0f;
            if (d > (float)(MAX_DISP - 3)) d = (float)(MAX_DISP - 3);
            frame->gt_disp[idx] = d;

            // Evaluate texture in world-projected object coordinates + subtle camera noise
            double intensity = sample_texture((double)x - 0.15 * (double)d, (double)y, scene_id) * alb;
            int n_l = (int)((glorp_splitmix64(&rng) & 3ULL)) - 1;
            double val_l = intensity + (double)n_l;
            if (val_l < 0.0) val_l = 0.0;
            if (val_l > 255.0) val_l = 255.0;
            left_f[idx] = val_l;

            // Splat foreground-winning pixel into right view at xr = x - d
            double xr = (double)x - (double)d;
            int x0 = (int)floor(xr);
            double frac = xr - (double)x0;
            for (int k = 0; k <= 1; k++) {
                int rx = x0 + k;
                if (rx >= 0 && rx < STEREO_W) {
                    int ridx = y * STEREO_W + rx;
                    if (d >= right_z[ridx] - 0.25f) {
                        double w = (k == 0) ? (1.0 - frac) : frac;
                        if (d > right_z[ridx] + 0.25f) {
                            right_f[ridx] = intensity;
                            right_z[ridx] = d;
                        } else if (w > 0.35) {
                            right_f[ridx] = 0.5 * right_f[ridx] + 0.5 * intensity;
                            if (d > right_z[ridx]) right_z[ridx] = d;
                        }
                    }
                }
            }
        }
    }

    // Fill any disoccluded pixels in right image cleanly from background texture
    for (int y = 0; y < STEREO_H; y++) {
        for (int x = 0; x < STEREO_W; x++) {
            int idx = y * STEREO_W + x;
            double val_r = right_f[idx];
            if (right_z[idx] < 0.0f) {
                val_r = sample_texture((double)x + 3.0, (double)y, scene_id);
            }
            int n_r = (int)((glorp_splitmix64(&rng) & 3ULL)) - 1;
            val_r += (double)n_r + 1.5; // slight right-camera radiometric gain/offset
            if (val_r < 0.0) val_r = 0.0;
            if (val_r > 255.0) val_r = 255.0;

            frame->left[idx] = (uint8_t)(left_f[idx] + 0.5);
            frame->right[idx] = (uint8_t)(val_r + 0.5);
        }
    }
}
