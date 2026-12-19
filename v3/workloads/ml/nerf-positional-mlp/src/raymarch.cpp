#include "nerf.hpp"
#include "glorp_shim.h"
#include <math.h>

extern "C" int32_t nerf_eval_ray_kernel(int32_t ray_idx, const NerfMlp *mlp, const NerfRay *ray, float *out_rgbd) {
    float d2 = ray->dx * ray->dx + ray->dy * ray->dy + ray->dz * ray->dz;
    if (!(d2 > 1e-8f) || ray->t_far <= ray->t_near) {
        nerf_throw_bad_ray(ray_idx);
    }

    float inv_len = 1.0f / sqrtf(d2);
    float dir[3] = { ray->dx * inv_len, ray->dy * inv_len, ray->dz * inv_len };

    float dir_enc[NERF_DIR_ENC_DIM];
    nerf_encode_dir(dir, dir_enc);

    float dt = (ray->t_far - ray->t_near) / (float)NERF_SAMPLES_PER_RAY;
    float transmittance = 1.0f;
    float acc_r = 0.0f, acc_g = 0.0f, acc_b = 0.0f, acc_depth = 0.0f;

    uint64_t rng = 0x9E3779B97F4A7C15ULL ^ (uint64_t)(ray_idx + 1) * 0xBF58476D1CE4E5B9ULL;

    for (int32_t s = 0; s < NERF_SAMPLES_PER_RAY; s++) {
        float jitter = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFu) / 65535.0f;
        float t = ray->t_near + ((float)s + jitter) * dt;

        float pos[3] = {
            ray->ox + t * dir[0],
            ray->oy + t * dir[1],
            ray->oz + t * dir[2]
        };

        float pos_enc[NERF_POS_ENC_DIM];
        nerf_encode_pos(pos, pos_enc);

        float sigma = 0.0f;
        float rgb[3] = { 0.0f, 0.0f, 0.0f };
        nerf_eval_point(mlp, pos_enc, dir_enc, pos, &sigma, rgb);

        float alpha = 1.0f - expf(-sigma * dt);
        float weight = transmittance * alpha;
        acc_r += weight * rgb[0];
        acc_g += weight * rgb[1];
        acc_b += weight * rgb[2];
        acc_depth += weight * t;

        transmittance *= (1.0f - alpha);
        if (transmittance < 1e-3f) {
            break;
        }
    }

    // White background composition
    float bg = transmittance;
    out_rgbd[0] = acc_r + bg * 0.92f;
    out_rgbd[1] = acc_g + bg * 0.95f;
    out_rgbd[2] = acc_b + bg * 0.98f;
    out_rgbd[3] = acc_depth;
    return 0;
}
