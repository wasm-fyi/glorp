#include "lidar_sim.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

void se3_identity(SE3Pose *p) {
    memset(p, 0, sizeof(*p));
    p->R[0] = 1.0; p->R[4] = 1.0; p->R[8] = 1.0;
}

void se3_from_euler_xyz(SE3Pose *p, double rx, double ry, double rz,
                        double tx, double ty, double tz) {
    double cx = cos(rx), sx = sin(rx);
    double cy = cos(ry), sy = sin(ry);
    double cz = cos(rz), sz = sin(rz);

    /* R = Rz * Ry * Rx */
    p->R[0] = cz * cy;
    p->R[1] = cz * sy * sx - sz * cx;
    p->R[2] = cz * sy * cx + sz * sx;
    p->R[3] = sz * cy;
    p->R[4] = sz * sy * sx + cz * cx;
    p->R[5] = sz * sy * cx - cz * sx;
    p->R[6] = -sy;
    p->R[7] = cy * sx;
    p->R[8] = cy * cx;

    p->t[0] = tx;
    p->t[1] = ty;
    p->t[2] = tz;
}

/* Rodrigues exponential map from 6-DOF twist xi = [wx, wy, wz, vx, vy, vz] */
void se3_from_twist(SE3Pose *p, const double xi[6]) {
    double wx = xi[0], wy = xi[1], wz = xi[2];
    double theta2 = wx * wx + wy * wy + wz * wz;
    double A, B;
    if (theta2 < 1e-12) {
        A = 1.0 - theta2 / 6.0;
        B = 0.5 - theta2 / 24.0;
    } else {
        double theta = sqrt(theta2);
        A = sin(theta) / theta;
        B = (1.0 - cos(theta)) / theta2;
    }

    /* R = I + A * [w]_x + B * [w]_x^2 */
    double wx2 = wx * wx, wy2 = wy * wy, wz2 = wz * wz;
    double wxy = wx * wy, wxz = wx * wz, wyz = wy * wz;

    p->R[0] = 1.0 - B * (wy2 + wz2);
    p->R[1] = B * wxy - A * wz;
    p->R[2] = B * wxz + A * wy;

    p->R[3] = B * wxy + A * wz;
    p->R[4] = 1.0 - B * (wx2 + wz2);
    p->R[5] = B * wyz - A * wx;

    p->R[6] = B * wxz - A * wy;
    p->R[7] = B * wyz + A * wx;
    p->R[8] = 1.0 - B * (wx2 + wy2);

    p->t[0] = xi[3];
    p->t[1] = xi[4];
    p->t[2] = xi[5];
}

void se3_to_twist(const SE3Pose *p, double xi[6]) {
    double tr = p->R[0] + p->R[4] + p->R[8];
    double cos_th = 0.5 * (tr - 1.0);
    if (cos_th > 1.0) cos_th = 1.0;
    if (cos_th < -1.0) cos_th = -1.0;
    double s2 = 1.0 - cos_th * cos_th;
    double sin_th = sqrt(s2 > 0.0 ? s2 : 0.0);
    double theta = atan2(sin_th, cos_th);

    double scale;
    if (theta < 1e-7) {
        scale = 0.5;
    } else {
        scale = theta / (2.0 * sin_th);
    }

    xi[0] = (p->R[7] - p->R[5]) * scale;
    xi[1] = (p->R[2] - p->R[6]) * scale;
    xi[2] = (p->R[3] - p->R[1]) * scale;
    xi[3] = p->t[0];
    xi[4] = p->t[1];
    xi[5] = p->t[2];
}

void se3_compose(SE3Pose *out, const SE3Pose *a, const SE3Pose *b) {
    SE3Pose tmp;
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            tmp.R[r * 3 + c] = a->R[r * 3 + 0] * b->R[0 * 3 + c]
                             + a->R[r * 3 + 1] * b->R[1 * 3 + c]
                             + a->R[r * 3 + 2] * b->R[2 * 3 + c];
        }
        tmp.t[r] = a->R[r * 3 + 0] * b->t[0]
                 + a->R[r * 3 + 1] * b->t[1]
                 + a->R[r * 3 + 2] * b->t[2]
                 + a->t[r];
    }
    *out = tmp;
}

void se3_inverse(SE3Pose *out, const SE3Pose *a) {
    SE3Pose tmp;
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            tmp.R[r * 3 + c] = a->R[c * 3 + r];
        }
    }
    for (int r = 0; r < 3; r++) {
        tmp.t[r] = -(tmp.R[r * 3 + 0] * a->t[0]
                   + tmp.R[r * 3 + 1] * a->t[1]
                   + tmp.R[r * 3 + 2] * a->t[2]);
    }
    *out = tmp;
}

void se3_interp(SE3Pose *out, const SE3Pose *a, const SE3Pose *b, double alpha) {
    SE3Pose a_inv, rel;
    se3_inverse(&a_inv, a);
    se3_compose(&rel, &a_inv, b);
    double xi[6];
    se3_to_twist(&rel, xi);
    for (int i = 0; i < 6; i++) xi[i] *= alpha;
    SE3Pose step;
    se3_from_twist(&step, xi);
    se3_compose(out, a, &step);
}

void se3_transform_point_f(const SE3Pose *p, float ix, float iy, float iz,
                           float *ox, float *oy, float *oz) {
    v128_t vx = wasm_f32x4_splat(ix);
    v128_t vy = wasm_f32x4_splat(iy);
    v128_t vz = wasm_f32x4_splat(iz);

    v128_t c0 = wasm_f32x4_make((float)p->R[0], (float)p->R[3], (float)p->R[6], 0.0f);
    v128_t c1 = wasm_f32x4_make((float)p->R[1], (float)p->R[4], (float)p->R[7], 0.0f);
    v128_t c2 = wasm_f32x4_make((float)p->R[2], (float)p->R[5], (float)p->R[8], 0.0f);
    v128_t vt = wasm_f32x4_make((float)p->t[0], (float)p->t[1], (float)p->t[2], 0.0f);

    v128_t acc = wasm_f32x4_relaxed_madd(c0, vx, vt);
    acc = wasm_f32x4_relaxed_madd(c1, vy, acc);
    acc = wasm_f32x4_relaxed_madd(c2, vz, acc);

    *ox = wasm_f32x4_extract_lane(acc, 0);
    *oy = wasm_f32x4_extract_lane(acc, 1);
    *oz = wasm_f32x4_extract_lane(acc, 2);
}

void se3_transform_point_d(const SE3Pose *p, double ix, double iy, double iz,
                           double *ox, double *oy, double *oz) {
    *ox = p->R[0] * ix + p->R[1] * iy + p->R[2] * iz + p->t[0];
    *oy = p->R[3] * ix + p->R[4] * iy + p->R[5] * iz + p->t[1];
    *oz = p->R[6] * ix + p->R[7] * iy + p->R[8] * iz + p->t[2];
}

void lidar_world_init(LidarWorld *w) {
    memset(w, 0, sizeof(*w));
    w->floor_z = 0.0f;
    w->ceil_z = 5.2f;
    w->wall_x_min = -10.0f;
    w->wall_x_max =  22.0f;
    w->wall_y_min = -12.0f;
    w->wall_y_max =  14.0f;

    /* Structured industrial hall: sharp corners, rack bays, partition walls, crates */
    SimBox boxes[] = {
        /* Left-side structural pillars (sharp vertical edges!) */
        {  2.5f,  4.8f, 2.6f, 0.45f, 0.45f, 2.6f },
        {  7.0f,  5.0f, 2.6f, 0.50f, 0.50f, 2.6f },
        { 11.5f,  5.2f, 2.6f, 0.45f, 0.45f, 2.6f },
        { 15.8f,  4.8f, 2.6f, 0.55f, 0.55f, 2.6f },

        /* Right-side structural pillars */
        {  2.2f, -4.6f, 2.6f, 0.45f, 0.45f, 2.6f },
        {  6.8f, -4.8f, 2.6f, 0.50f, 0.50f, 2.6f },
        { 11.2f, -4.5f, 2.6f, 0.45f, 0.45f, 2.6f },
        { 15.5f, -5.0f, 2.6f, 0.50f, 0.50f, 2.6f },

        /* Cargo pallets & workbenches creating crisp horizontal & vertical edges */
        {  4.6f,  3.2f, 0.9f, 0.85f, 0.70f, 0.90f },
        {  9.2f, -3.1f, 1.1f, 0.90f, 0.80f, 1.10f },
        { 13.4f,  2.8f, 1.0f, 0.80f, 0.75f, 1.00f },
        { -3.8f,  3.6f, 1.3f, 1.10f, 0.85f, 1.30f },
        { -4.2f, -3.4f, 1.2f, 1.00f, 0.90f, 1.20f },

        /* Overhead gantry beams for strong pitch/Z observability */
        {  5.0f,  0.0f, 4.3f, 0.40f, 6.00f, 0.35f },
        { 12.0f,  0.0f, 4.3f, 0.40f, 6.00f, 0.35f },

        /* End-of-corridor baffle wall */
        { 18.5f,  1.2f, 2.2f, 0.45f, 3.20f, 2.20f },
    };
    w->num_boxes = (int32_t)(sizeof(boxes) / sizeof(boxes[0]));
    for (int32_t i = 0; i < w->num_boxes; i++) {
        w->boxes[i] = boxes[i];
    }

    /* Cylindrical tanks / columns */
    SimCylinder cyls[] = {
        {  0.2f,  6.5f, 0.0f, 4.5f, 0.65f },
        {  4.8f, -6.2f, 0.0f, 4.5f, 0.70f },
        {  9.4f,  6.8f, 0.0f, 4.5f, 0.60f },
        { 14.0f, -6.4f, 0.0f, 4.5f, 0.65f },
    };
    w->num_cyls = (int32_t)(sizeof(cyls) / sizeof(cyls[0]));
    for (int32_t i = 0; i < w->num_cyls; i++) {
        w->cyls[i] = cyls[i];
    }
}

/* Smooth 6-DOF robot trajectory along corridor with yaw curve + gentle body motion */
void lidar_ground_truth_pose(double t_sec, SE3Pose *pose) {
    double tx = 0.0 + 1.85 * t_sec + 0.12 * sin(0.9 * t_sec);
    double ty = 0.65 * sin(0.55 * t_sec) + 0.18 * (1.0 - cos(0.8 * t_sec));
    double tz = 1.45 + 0.08 * sin(1.1 * t_sec);
    double rx = 0.035 * sin(0.95 * t_sec);
    double ry = 0.030 * cos(0.75 * t_sec);
    double rz = 0.22 * sin(0.50 * t_sec) + 0.04 * t_sec;
    se3_from_euler_xyz(pose, rx, ry, rz, tx, ty, tz);
}

static inline float ray_box_hit(float ox, float oy, float oz,
                                float dx, float dy, float dz,
                                const SimBox *b, float max_t) {
    float tmin = 0.05f;
    float tmax = max_t;

    float minx = b->cx - b->hx, maxx = b->cx + b->hx;
    float miny = b->cy - b->hy, maxy = b->cy + b->hy;
    float minz = b->cz - b->hz, maxz = b->cz + b->hz;

    if (fabsf(dx) < 1e-7f) {
        if (ox < minx || ox > maxx) return max_t;
    } else {
        float inv = 1.0f / dx;
        float t1 = (minx - ox) * inv;
        float t2 = (maxx - ox) * inv;
        if (t1 > t2) { float s = t1; t1 = t2; t2 = s; }
        if (t1 > tmin) tmin = t1;
        if (t2 < tmax) tmax = t2;
        if (tmin > tmax) return max_t;
    }

    if (fabsf(dy) < 1e-7f) {
        if (oy < miny || oy > maxy) return max_t;
    } else {
        float inv = 1.0f / dy;
        float t1 = (miny - oy) * inv;
        float t2 = (maxy - oy) * inv;
        if (t1 > t2) { float s = t1; t1 = t2; t2 = s; }
        if (t1 > tmin) tmin = t1;
        if (t2 < tmax) tmax = t2;
        if (tmin > tmax) return max_t;
    }

    if (fabsf(dz) < 1e-7f) {
        if (oz < minz || oz > maxz) return max_t;
    } else {
        float inv = 1.0f / dz;
        float t1 = (minz - oz) * inv;
        float t2 = (maxz - oz) * inv;
        if (t1 > t2) { float s = t1; t1 = t2; t2 = s; }
        if (t1 > tmin) tmin = t1;
        if (t2 < tmax) tmax = t2;
        if (tmin > tmax) return max_t;
    }

    return tmin;
}

static inline float ray_cyl_hit(float ox, float oy, float oz,
                                float dx, float dy, float dz,
                                const SimCylinder *c, float max_t) {
    float rx = ox - c->cx;
    float ry = oy - c->cy;
    float a = dx * dx + dy * dy;
    if (a < 1e-8f) return max_t;
    float b = 2.0f * (rx * dx + ry * dy);
    float cc = rx * rx + ry * ry - c->radius * c->radius;
    float disc = b * b - 4.0f * a * cc;
    if (disc < 0.0f) return max_t;
    float sq = sqrtf(disc);
    float t = (-b - sq) / (2.0f * a);
    if (t < 0.05f || t >= max_t) return max_t;
    float hz = oz + t * dz;
    if (hz < c->z_min || hz > c->z_max) return max_t;
    return t;
}

static float cast_ray_world(const LidarWorld *w,
                            float ox, float oy, float oz,
                            float dx, float dy, float dz) {
    float best_t = 45.0f;

    /* Floor & ceiling */
    if (dz < -1e-6f) {
        float t = (w->floor_z - oz) / dz;
        if (t > 0.2f && t < best_t) best_t = t;
    } else if (dz > 1e-6f) {
        float t = (w->ceil_z - oz) / dz;
        if (t > 0.2f && t < best_t) best_t = t;
    }

    /* Outer hall boundary walls */
    if (dx > 1e-6f) {
        float t = (w->wall_x_max - ox) / dx;
        if (t > 0.2f && t < best_t) best_t = t;
    } else if (dx < -1e-6f) {
        float t = (w->wall_x_min - ox) / dx;
        if (t > 0.2f && t < best_t) best_t = t;
    }
    if (dy > 1e-6f) {
        float t = (w->wall_y_max - oy) / dy;
        if (t > 0.2f && t < best_t) best_t = t;
    } else if (dy < -1e-6f) {
        float t = (w->wall_y_min - oy) / dy;
        if (t > 0.2f && t < best_t) best_t = t;
    }

    /* Boxes */
    for (int32_t i = 0; i < w->num_boxes; i++) {
        float t = ray_box_hit(ox, oy, oz, dx, dy, dz, &w->boxes[i], best_t);
        if (t < best_t) best_t = t;
    }

    /* Cylinders */
    for (int32_t i = 0; i < w->num_cyls; i++) {
        float t = ray_cyl_hit(ox, oy, oz, dx, dy, dz, &w->cyls[i], best_t);
        if (t < best_t) best_t = t;
    }

    return best_t;
}

static inline float det_noise_mm(uint64_t *rng_state) {
    uint64_t r = glorp_splitmix64(rng_state);
    /* Triangular noise in [-0.006m, +0.006m] */
    float u1 = (float)(r & 0xFFFFu) * (1.0f / 65535.0f);
    float u2 = (float)((r >> 16) & 0xFFFFu) * (1.0f / 65535.0f);
    return (u1 - u2) * 0.006f;
}

void lidar_simulate_sweep(const LidarWorld *w, int32_t frame_idx,
                          double dt_frame, uint64_t *rng_state,
                          LidarScan *scan) {
    double t0 = (double)frame_idx * dt_frame;
    double t1 = t0 + dt_frame;

    SE3Pose pose_start, pose_end;
    lidar_ground_truth_pose(t0, &pose_start);
    lidar_ground_truth_pose(t1, &pose_end);

    /* Precompute ring vertical angles (-15 deg to +15 deg, VLP-16 geometry) */
    float ring_cos[LOAM_NUM_RINGS];
    float ring_sin[LOAM_NUM_RINGS];
    for (int r = 0; r < LOAM_NUM_RINGS; r++) {
        double elev_deg = -15.0 + 2.0 * (double)r;
        double elev_rad = elev_deg * (M_PI / 180.0);
        ring_cos[r] = (float)cos(elev_rad);
        ring_sin[r] = (float)sin(elev_rad);
    }

    /* Precompute azimuth poses to capture continuous rolling-shutter distortion */
    SE3Pose az_poses[LOAM_AZIMUTH_STEPS];
    float az_cos[LOAM_AZIMUTH_STEPS];
    float az_sin[LOAM_AZIMUTH_STEPS];
    for (int a = 0; a < LOAM_AZIMUTH_STEPS; a++) {
        double alpha = (double)a / (double)LOAM_AZIMUTH_STEPS;
        double az_rad = alpha * (2.0 * M_PI);
        az_cos[a] = (float)cos(az_rad);
        az_sin[a] = (float)sin(az_rad);
        se3_interp(&az_poses[a], &pose_start, &pose_end, alpha);
    }

    int32_t count = 0;
    for (int r = 0; r < LOAM_NUM_RINGS; r++) {
        scan->ring_start[r] = count;
        float rc = ring_cos[r];
        float rs = ring_sin[r];

        for (int a = 0; a < LOAM_AZIMUTH_STEPS; a++) {
            float ldx = rc * az_cos[a];
            float ldy = rc * az_sin[a];
            float ldz = rs;

            const SE3Pose *pw = &az_poses[a];
            /* Transform ray direction to world frame */
            float wdx = (float)(pw->R[0] * ldx + pw->R[1] * ldy + pw->R[2] * ldz);
            float wdy = (float)(pw->R[3] * ldx + pw->R[4] * ldy + pw->R[5] * ldz);
            float wdz = (float)(pw->R[6] * ldx + pw->R[7] * ldy + pw->R[8] * ldz);

            float hit = cast_ray_world(w, (float)pw->t[0], (float)pw->t[1], (float)pw->t[2],
                                       wdx, wdy, wdz);
            if (hit >= 44.5f || hit < 0.4f) continue;

            float noisy_r = hit + det_noise_mm(rng_state);
            if (noisy_r < 0.35f) continue;

            LidarPoint *pt = &scan->pts[count++];
            pt->x = ldx * noisy_r;
            pt->y = ldy * noisy_r;
            pt->z = ldz * noisy_r;
            pt->range = noisy_r;
            pt->rel_time = (float)a / (float)LOAM_AZIMUTH_STEPS;
            pt->curvature = 0.0f;
            pt->ring = (uint16_t)r;
            pt->az_idx = (uint16_t)a;
            pt->label = LOAM_FEAT_NONE;
            pt->valid = 1;
            pt->pad = 0;
        }
        scan->ring_end[r] = count;
    }
    scan->count = count;
}
