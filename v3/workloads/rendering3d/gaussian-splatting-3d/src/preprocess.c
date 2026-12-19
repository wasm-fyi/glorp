#include "gs_types.h"
#include <wasm_simd128.h>
#include <math.h>
#include <string.h>

static inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static inline uint32_t float_to_u32(float f) {
    uint32_t u;
    memcpy(&u, &f, 4);
    return u;
}

void gs_setup_camera(Camera *cam,
                     float eye_x, float eye_y, float eye_z,
                     float tgt_x, float tgt_y, float tgt_z,
                     float fov_y_deg, uint32_t width, uint32_t height) {
    memset(cam, 0, sizeof(Camera));
    cam->cam_x = eye_x; cam->cam_y = eye_y; cam->cam_z = eye_z;
    cam->width = width;
    cam->height = height;
    cam->tiles_x = (width + GS_TILE_SIZE - 1u) / GS_TILE_SIZE;
    cam->tiles_y = (height + GS_TILE_SIZE - 1u) / GS_TILE_SIZE;
    cam->znear = 0.2f;
    cam->zfar = 40.0f;

    // Forward (+Z in camera space), Right (+X), Down (+Y screen-aligned)
    float fx = tgt_x - eye_x;
    float fy = tgt_y - eye_y;
    float fz = tgt_z - eye_z;
    float fl = sqrtf(fx * fx + fy * fy + fz * fz);
    fx /= fl; fy /= fl; fz /= fl;

    // right = normalize(cross(forward, world_up(0,1,0)))
    float rx = -fz;
    float ry = 0.0f;
    float rz = fx;
    float rl = sqrtf(rx * rx + rz * rz);
    if (rl < 1e-6f) { rx = 1.0f; rz = 0.0f; } else { rx /= rl; rz /= rl; }

    // down = cross(forward, right) so screen Y grows downward
    float dx = fy * rz - fz * ry;
    float dy = fz * rx - fx * rz;
    float dz = fx * ry - fy * rx;

    cam->view[0] = rx; cam->view[1] = ry; cam->view[2]  = rz;
    cam->view[3] = -(rx * eye_x + ry * eye_y + rz * eye_z);

    cam->view[4] = dx; cam->view[5] = dy; cam->view[6]  = dz;
    cam->view[7] = -(dx * eye_x + dy * eye_y + dz * eye_z);

    cam->view[8]  = fx; cam->view[9]  = fy; cam->view[10] = fz;
    cam->view[11] = -(fx * eye_x + fy * eye_y + fz * eye_z);

    cam->view[12] = 0.0f; cam->view[13] = 0.0f; cam->view[14] = 0.0f; cam->view[15] = 1.0f;

    float half_rad = (float)(0.5 * (double)fov_y_deg * (3.14159265359 / 180.0));
    cam->tan_fovy = (float)tan((double)half_rad);
    float aspect = (float)width / (float)height;
    cam->tan_fovx = cam->tan_fovy * aspect;
    cam->fy = 0.5f * (float)height / cam->tan_fovy;
    cam->fx = 0.5f * (float)width / cam->tan_fovx;
    cam->cx = 0.5f * (float)width;
    cam->cy = 0.5f * (float)height;
}

// Evaluate degree-3 Spherical Harmonics (16 basis functions) using Wasm relaxed-SIMD FMA
static void eval_sh_deg3_relaxed(const Gaussian3D *g, float dx, float dy, float dz,
                                 float *out_r, float *out_g, float *out_b) {
    // Real SH constants (Kerbl et al. 2023)
    const float C0 = 0.28209479177387814f;
    const float C1 = 0.4886025119029199f;
    const float C2_0 =  1.0925484305920792f;
    const float C2_1 = -1.0925484305920792f;
    const float C2_2 =  0.31539156525252005f;
    const float C2_3 = -1.0925484305920792f;
    const float C2_4 =  0.5462742152960396f;
    const float C3_0 = -0.5900435899266435f;
    const float C3_1 =  2.890611442640554f;
    const float C3_2 = -0.4570457994644658f;
    const float C3_3 =  0.3731763325901154f;
    const float C3_4 = -0.4570457994644658f;
    const float C3_5 =  1.445305721320277f;
    const float C3_6 = -0.5900435899266435f;

    float xx = dx * dx, yy = dy * dy, zz = dz * dz;
    float xy = dx * dy, yz = dy * dz, xz = dx * dz;

    float basis[16];
    basis[0]  = C0;
    basis[1]  = -C1 * dy;
    basis[2]  =  C1 * dz;
    basis[3]  = -C1 * dx;
    basis[4]  = C2_0 * xy;
    basis[5]  = C2_1 * yz;
    basis[6]  = C2_2 * (2.0f * zz - xx - yy);
    basis[7]  = C2_3 * xz;
    basis[8]  = C2_4 * (xx - yy);
    basis[9]  = C3_0 * dy * (3.0f * xx - yy);
    basis[10] = C3_1 * xy * dz;
    basis[11] = C3_2 * dy * (4.0f * zz - xx - yy);
    basis[12] = C3_3 * dz * (2.0f * zz - 3.0f * xx - 3.0f * yy);
    basis[13] = C3_4 * dx * (4.0f * zz - xx - yy);
    basis[14] = C3_5 * dz * (xx - yy);
    basis[15] = C3_6 * dx * (xx - 3.0f * yy);

    v128_t b0 = wasm_v128_load(&basis[0]);
    v128_t b1 = wasm_v128_load(&basis[4]);
    v128_t b2 = wasm_v128_load(&basis[8]);
    v128_t b3 = wasm_v128_load(&basis[12]);

    v128_t acc_r = wasm_f32x4_mul(b0, wasm_v128_load(&g->sh_r[0]));
    acc_r = wasm_f32x4_relaxed_madd(b1, wasm_v128_load(&g->sh_r[4]), acc_r);
    acc_r = wasm_f32x4_relaxed_madd(b2, wasm_v128_load(&g->sh_r[8]), acc_r);
    acc_r = wasm_f32x4_relaxed_madd(b3, wasm_v128_load(&g->sh_r[12]), acc_r);

    v128_t acc_g = wasm_f32x4_mul(b0, wasm_v128_load(&g->sh_g[0]));
    acc_g = wasm_f32x4_relaxed_madd(b1, wasm_v128_load(&g->sh_g[4]), acc_g);
    acc_g = wasm_f32x4_relaxed_madd(b2, wasm_v128_load(&g->sh_g[8]), acc_g);
    acc_g = wasm_f32x4_relaxed_madd(b3, wasm_v128_load(&g->sh_g[12]), acc_g);

    v128_t acc_b = wasm_f32x4_mul(b0, wasm_v128_load(&g->sh_b[0]));
    acc_b = wasm_f32x4_relaxed_madd(b1, wasm_v128_load(&g->sh_b[4]), acc_b);
    acc_b = wasm_f32x4_relaxed_madd(b2, wasm_v128_load(&g->sh_b[8]), acc_b);
    acc_b = wasm_f32x4_relaxed_madd(b3, wasm_v128_load(&g->sh_b[12]), acc_b);

    float sr[4], sg[4], sb[4];
    wasm_v128_store(sr, acc_r);
    wasm_v128_store(sg, acc_g);
    wasm_v128_store(sb, acc_b);

    *out_r = clampf(sr[0] + sr[1] + sr[2] + sr[3] + 0.5f, 0.0f, 2.0f);
    *out_g = clampf(sg[0] + sg[1] + sg[2] + sg[3] + 0.5f, 0.0f, 2.0f);
    *out_b = clampf(sb[0] + sb[1] + sb[2] + sb[3] + 0.5f, 0.0f, 2.0f);
}

uint32_t gs_preprocess_and_emit_keys(
    const Gaussian3D *gaussians, uint32_t count,
    const Camera *cam,
    ProjectedSplat *splats,
    TileKey *keys, uint32_t max_keys,
    RenderStats *stats) {

    const float *V = cam->view;
    uint32_t key_cursor = 0;
    uint32_t vis_count = 0;

    for (uint32_t i = 0; i < count; ++i) {
        const Gaussian3D *g = &gaussians[i];
        ProjectedSplat *sp = &splats[i];
        sp->visible = 0;

        // 1. Transform mean to camera space
        float tx = V[0] * g->px + V[1] * g->py + V[2]  * g->pz + V[3];
        float ty = V[4] * g->px + V[5] * g->py + V[6]  * g->pz + V[7];
        float tz = V[8] * g->px + V[9] * g->py + V[10] * g->pz + V[11];

        if (tz <= cam->znear || tz >= cam->zfar) continue;

        // 2. Build 3D covariance Sigma = R * S * S^T * R^T from quaternion + scale
        float r = g->qw, x = g->qx, y = g->qy, z = g->qz;
        float R00 = 1.0f - 2.0f * (y * y + z * z);
        float R01 = 2.0f * (x * y - r * z);
        float R02 = 2.0f * (x * z + r * y);
        float R10 = 2.0f * (x * y + r * z);
        float R11 = 1.0f - 2.0f * (x * x + z * z);
        float R12 = 2.0f * (y * z - r * x);
        float R20 = 2.0f * (x * z - r * y);
        float R21 = 2.0f * (y * z + r * x);
        float R22 = 1.0f - 2.0f * (x * x + y * y);

        // M = R * diag(sx, sy, sz)
        float m00 = R00 * g->sx, m01 = R01 * g->sy, m02 = R02 * g->sz;
        float m10 = R10 * g->sx, m11 = R11 * g->sy, m12 = R12 * g->sz;
        float m20 = R20 * g->sx, m21 = R21 * g->sy, m22 = R22 * g->sz;

        // Symmetric 3D covariance Sigma = M * M^T
        float s00 = m00 * m00 + m01 * m01 + m02 * m02;
        float s01 = m00 * m10 + m01 * m11 + m02 * m12;
        float s02 = m00 * m20 + m01 * m21 + m02 * m22;
        float s11 = m10 * m10 + m11 * m11 + m12 * m12;
        float s12 = m10 * m20 + m11 * m21 + m12 * m22;
        float s22 = m20 * m20 + m21 * m21 + m22 * m22;

        // 3. EWA Jacobian projection J (clamped to prevent extreme frustum edge distortion)
        float limx = 1.3f * cam->tan_fovx;
        float limy = 1.3f * cam->tan_fovy;
        float txtz = clampf(tx / tz, -limx, limx) * tz;
        float tytz = clampf(ty / tz, -limy, limy) * tz;

        float inv_z = 1.0f / tz;
        float inv_z2 = inv_z * inv_z;
        float j00 = cam->fx * inv_z;
        float j02 = -cam->fx * txtz * inv_z2;
        float j11 = cam->fy * inv_z;
        float j12 = -cam->fy * tytz * inv_z2;

        // T = J * W_rot (2x3 matrix)
        float t00 = j00 * V[0] + j02 * V[8];
        float t01 = j00 * V[1] + j02 * V[9];
        float t02 = j00 * V[2] + j02 * V[10];
        float t10 = j11 * V[4] + j12 * V[8];
        float t11 = j11 * V[5] + j12 * V[9];
        float t12 = j11 * V[6] + j12 * V[10];

        // U = T * Sigma (2x3)
        float u00 = t00 * s00 + t01 * s01 + t02 * s02;
        float u01 = t00 * s01 + t01 * s11 + t02 * s12;
        float u02 = t00 * s02 + t01 * s12 + t02 * s22;
        float u10 = t10 * s00 + t11 * s01 + t12 * s02;
        float u11 = t10 * s01 + t11 * s11 + t12 * s12;
        float u12 = t10 * s02 + t11 * s12 + t12 * s22;

        // 2D covariance Sigma' = U * T^T + 0.3 * I (EWA anti-aliasing low-pass filter)
        float cov_xx = u00 * t00 + u01 * t01 + u02 * t02 + 0.3f;
        float cov_xy = u00 * t10 + u01 * t11 + u02 * t12;
        float cov_yy = u10 * t10 + u11 * t11 + u12 * t12 + 0.3f;

        float det = cov_xx * cov_yy - cov_xy * cov_xy;
        if (det <= 1e-6f) continue;

        float inv_det = 1.0f / det;
        float conic_a =  cov_yy * inv_det;
        float conic_b = -cov_xy * inv_det;
        float conic_c =  cov_xx * inv_det;

        // Exact eigenvalues for 3-sigma bounding circle radius
        float mid = 0.5f * (cov_xx + cov_yy);
        float disc = mid * mid - det;
        float root = sqrtf(disc > 0.0f ? disc : 0.0f);
        float lambda_max = mid + root;
        float radius = ceilf(3.0f * sqrtf(lambda_max));
        if (radius < 1.0f || radius > 160.0f) continue;

        float sx = tx * inv_z * cam->fx + cam->cx;
        float sy = ty * inv_z * cam->fy + cam->cy;

        int32_t x0 = (int32_t)floorf(sx - radius);
        int32_t y0 = (int32_t)floorf(sy - radius);
        int32_t x1 = (int32_t)ceilf(sx + radius);
        int32_t y1 = (int32_t)ceilf(sy + radius);

        if (x1 <= 0 || y1 <= 0 || x0 >= (int32_t)cam->width || y0 >= (int32_t)cam->height) {
            continue;
        }

        if (x0 < 0) x0 = 0;
        if (y0 < 0) y0 = 0;
        if (x1 > (int32_t)cam->width) x1 = (int32_t)cam->width;
        if (y1 > (int32_t)cam->height) y1 = (int32_t)cam->height;

        uint32_t tx0 = (uint32_t)x0 / GS_TILE_SIZE;
        uint32_t ty0 = (uint32_t)y0 / GS_TILE_SIZE;
        uint32_t tx1 = ((uint32_t)x1 + GS_TILE_SIZE - 1u) / GS_TILE_SIZE;
        uint32_t ty1 = ((uint32_t)y1 + GS_TILE_SIZE - 1u) / GS_TILE_SIZE;
        if (tx1 > cam->tiles_x) tx1 = cam->tiles_x;
        if (ty1 > cam->tiles_y) ty1 = cam->tiles_y;

        // 4. Degree-3 Spherical Harmonics view-dependent radiance
        float vx = g->px - cam->cam_x;
        float vy = g->py - cam->cam_y;
        float vz = g->pz - cam->cam_z;
        float vl = sqrtf(vx * vx + vy * vy + vz * vz);
        if (vl > 1e-6f) { vx /= vl; vy /= vl; vz /= vl; }

        eval_sh_deg3_relaxed(g, vx, vy, vz, &sp->r, &sp->g, &sp->b);

        sp->sx = sx;
        sp->sy = sy;
        sp->depth = tz;
        sp->conic_a = conic_a;
        sp->conic_b = conic_b;
        sp->conic_c = conic_c;
        sp->opacity = g->opacity;
        sp->radius = radius;
        sp->tx0 = (uint16_t)tx0;
        sp->ty0 = (uint16_t)ty0;
        sp->tx1 = (uint16_t)tx1;
        sp->ty1 = (uint16_t)ty1;
        sp->visible = 1;
        vis_count++;

        // 5. Emit (tile_id << 32) | depth_bits sort keys for every touched 16x16 tile
        uint32_t depth_bits = float_to_u32(tz); // positive IEEE-754 floats preserve order as uint32
        for (uint32_t ty_i = ty0; ty_i < ty1; ++ty_i) {
            for (uint32_t tx_i = tx0; tx_i < tx1; ++tx_i) {
                if (key_cursor < max_keys) {
                    uint32_t tile_id = ty_i * cam->tiles_x + tx_i;
                    keys[key_cursor].key = ((uint64_t)tile_id << 32) | (uint64_t)depth_bits;
                    keys[key_cursor].splat_idx = i;
                    key_cursor++;
                }
            }
        }
    }

    stats->total_gaussians = count;
    stats->visible_splats = vis_count;
    stats->tile_key_count = key_cursor;
    return key_cursor;
}
