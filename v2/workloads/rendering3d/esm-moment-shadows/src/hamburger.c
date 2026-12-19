#include "msm.h"
#include "glorp_shim.h"

float hamburger_4moment_shadow(Moment4 moments, float z_frag) {
    // Peters & Klein (2015) 4-moment Hamburger bias for positive-definite Hankel matrix
    const float alpha = 3.0e-5f;
    float b1 = (1.0f - alpha) * moments.b[0] + alpha * 0.5f;
    float b2 = (1.0f - alpha) * moments.b[1] + alpha * 0.5f;
    float b3 = (1.0f - alpha) * moments.b[2] + alpha * 0.5f;
    float b4 = (1.0f - alpha) * moments.b[3] + alpha * 0.5f;

    float zf = z_frag;
    float zf2 = zf * zf;

    // 3x3 Cholesky decomposition of Hankel matrix M = [[1, b1, b2], [b1, b2, b3], [b2, b3, b4]]
    float L10 = b1;
    float L20 = b2;
    float D11 = fmaxf_s(1.0e-8f, b2 - L10 * L10);
    float L11 = sqrtf(D11);
    float L21 = (b3 - L20 * L10) / L11;
    float D22 = fmaxf_s(1.0e-8f, b4 - L20 * L20 - L21 * L21);
    float L22 = sqrtf(D22);

    // Forward substitution L * y = (1, zf, zf^2)
    float y0 = 1.0f;
    float y1 = (zf - L10 * y0) / L11;
    float y2 = (zf2 - L20 * y0 - L21 * y1) / L22;

    // Backward substitution L^T * c = y
    float c2 = y2 / L22;
    float c1 = (y1 - L21 * c2) / L11;
    float c0 = y0 - L10 * c1 - L20 * c2;

    // Solve c2 * z^2 + c1 * z + c0 = 0
    if (fabsf(c2) < 1.0e-7f) {
        return zf > b1 ? 0.5f : 0.0f;
    }
    float inv_c2 = 1.0f / c2;
    float p = c1 * inv_c2;
    float q = c0 * inv_c2;
    float disc = fmaxf_s(0.0f, p * p - 4.0f * q);
    float sq = sqrtf(disc);

    float z2 = 0.5f * (-p - sq);
    float z3 = 0.5f * (-p + sq);
    if (z2 > z3) {
        float tmp = z2; z2 = z3; z3 = tmp;
    }

    float occluded = 0.0f;
    if (zf <= z2) {
        occluded = 0.0f;
    } else if (zf >= z3) {
        float denom = (zf - z2) * (zf - z3);
        if (fabsf(denom) < 1.0e-9f) {
            occluded = 1.0f;
        } else {
            float w1 = (z2 * z3 - b1 * (z2 + z3) + b2) / denom;
            occluded = 1.0f - w1;
        }
    } else {
        float denom = (z2 - zf) * (z2 - z3);
        if (fabsf(denom) < 1.0e-9f) {
            occluded = 0.5f;
        } else {
            occluded = (zf * z3 - b1 * (zf + z3) + b2) / denom;
        }
    }

    return clampf(occluded, 0.0f, 1.0f);
}

MsmRenderResult render_msm_scene(const MomentShadowMap *msm) {
    uint8_t *rgb = (uint8_t *)glorp_malloc(VIEW_W * VIEW_H * 3);

    Vec3 cam_pos = {0.0f, 3.2f, 5.4f};
    Vec3 cam_target = {0.0f, 0.9f, 0.0f};
    Vec3 fwd = norm3(sub3(cam_target, cam_pos));
    Vec3 right = norm3(cross3(fwd, (Vec3){0.0f, 1.0f, 0.0f}));
    Vec3 up = cross3(right, fwd);
    float half_h = (float)tan(0.5 * 52.0 * M_PI / 180.0);
    float half_w = half_h * ((float)VIEW_W / (float)VIEW_H);

    float inv_ortho = 1.0f / (2.0f * msm->ortho_half);
    float inv_zrange = 1.0f / (msm->z_far - msm->z_near);

    uint32_t umbra = 0, penumbra = 0, lit = 0;
    double shadow_sum = 0.0;

    for (int py = 0; py < VIEW_H; py++) {
        float ndc_y = 1.0f - 2.0f * ((float)py + 0.5f) / (float)VIEW_H;
        for (int px = 0; px < VIEW_W; px++) {
            float ndc_x = 2.0f * ((float)px + 0.5f) / (float)VIEW_W - 1.0f;
            Vec3 rd = norm3(add3(fwd, add3(mul3(right, ndc_x * half_w), mul3(up, ndc_y * half_h))));

            Vec3 pos, n, alb;
            float t = scene_depth_at_ray(cam_pos, rd, &pos, &n, &alb);
            Vec3 col;
            if (t >= 99.0f) {
                float sky_t = 0.5f * (rd.y + 1.0f);
                col = add3(mul3((Vec3){0.20f, 0.28f, 0.42f}, 1.0f - sky_t), mul3((Vec3){0.64f, 0.78f, 0.95f}, sky_t));
            } else {
                // Project world position into light ortho space
                Vec3 rel = sub3(pos, msm->light_pos);
                float lx = dot3(rel, msm->light_right);
                float ly = dot3(rel, msm->light_up);
                float lz = dot3(rel, msm->light_dir);

                float u = lx * inv_ortho + 0.5f;
                float v = ly * inv_ortho + 0.5f;
                float z_frag = clampf((lz - msm->z_near - 0.025f) * inv_zrange, 0.0f, 1.0f);

                float shadow = 0.0f;
                if (u >= 0.0f && u <= 1.0f && v >= 0.0f && v <= 1.0f) {
                    // Estimate soft penumbra mip lod from receiver distance & pixel distance
                    Moment4 coarse = sample_msm_trilinear(msm, u, v, 1.5f);
                    float blocker_gap = fmaxf_s(0.0f, z_frag - coarse.b[0]);
                    float mip_lod = clampf(0.25f + blocker_gap * 8.0f, 0.0f, 1.8f);
                    Moment4 mom = sample_msm_trilinear(msm, u, v, mip_lod);
                    shadow = hamburger_4moment_shadow(mom, z_frag);
                }

                if (shadow > 0.85f) umbra++;
                else if (shadow > 0.15f) penumbra++;
                else lit++;
                shadow_sum += (double)shadow;

                Vec3 ldir = mul3(msm->light_dir, -1.0f);
                float ndotl = fmaxf_s(0.0f, dot3(n, ldir));
                float vis = 1.0f - shadow;
                Vec3 amb = mul3((Vec3){0.18f, 0.22f, 0.30f}, 0.5f + 0.5f * n.y);
                Vec3 sun = mul3((Vec3){2.4f, 2.2f, 1.9f}, ndotl * vis);
                col = (Vec3){
                    alb.x * (amb.x + sun.x),
                    alb.y * (amb.y + sun.y),
                    alb.z * (amb.z + sun.z)
                };
            }

            for (int c = 0; c < 3; c++) {
                float val = c == 0 ? col.x : (c == 1 ? col.y : col.z);
                float tm = val / (1.0f + val);
                float gm = powf(clampf(tm, 0.0f, 1.0f), 1.0f / 2.2f);
                int q = (int)(gm * 255.0f + 0.5f);
                rgb[(py * VIEW_W + px) * 3 + c] = (uint8_t)(q < 0 ? 0 : (q > 255 ? 255 : q));
            }
        }
    }

    return (MsmRenderResult){rgb, umbra, penumbra, lit, shadow_sum};
}
