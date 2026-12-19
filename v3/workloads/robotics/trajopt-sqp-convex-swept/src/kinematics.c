#include "kinematics.h"
#include <math.h>
#include <string.h>

void polytope_compute_aabb(ConvexPolytope *poly) {
    if (poly->num_verts <= 0) return;
    Vec3f mn = poly->verts[0];
    Vec3f mx = poly->verts[0];
    for (int32_t i = 1; i < poly->num_verts; i++) {
        const Vec3f *v = &poly->verts[i];
        if (v->x < mn.x) mn.x = v->x;
        if (v->y < mn.y) mn.y = v->y;
        if (v->z < mn.z) mn.z = v->z;
        if (v->x > mx.x) mx.x = v->x;
        if (v->y > mx.y) mx.y = v->y;
        if (v->z > mx.z) mx.z = v->z;
    }
    poly->aabb_min = mn;
    poly->aabb_max = mx;
}

void polytope_make_box(ConvexPolytope *poly, float cx, float cy, float cz,
                       float hx, float hy, float hz) {
    poly->num_verts = 8;
    int idx = 0;
    for (int sx = -1; sx <= 1; sx += 2) {
        for (int sy = -1; sy <= 1; sy += 2) {
            for (int sz = -1; sz <= 1; sz += 2) {
                poly->verts[idx].x = cx + (float)sx * hx;
                poly->verts[idx].y = cy + (float)sy * hy;
                poly->verts[idx].z = cz + (float)sz * hz;
                poly->verts[idx].pad = 0.0f;
                idx++;
            }
        }
    }
    polytope_compute_aabb(poly);
}

/* Tapered 6-sided hexagonal prism capsule along local X axis from x0 to x1 */
void polytope_make_oct_prism(ConvexPolytope *poly, float x0, float x1,
                             float r0, float r1) {
    poly->num_verts = 12;
    for (int k = 0; k < 6; k++) {
        double ang = (double)k * (M_PI / 3.0);
        float c = (float)cos(ang);
        float s = (float)sin(ang);
        poly->verts[k].x = x0;
        poly->verts[k].y = r0 * c;
        poly->verts[k].z = r0 * s;
        poly->verts[k].pad = 0.0f;

        poly->verts[6 + k].x = x1;
        poly->verts[6 + k].y = r1 * c;
        poly->verts[6 + k].z = r1 * s;
        poly->verts[6 + k].pad = 0.0f;
    }
    polytope_compute_aabb(poly);
}

void robot_arm_init(RobotArmModel *arm) {
    memset(arm, 0, sizeof(*arm));

    /* 6-DOF industrial manipulator (UR5-inspired DH parameters in meters) */
    const double a[6]     = { 0.00, 0.44, 0.39, 0.00, 0.00, 0.16 };
    const double d[6]     = { 0.18, 0.00, 0.00, 0.12, 0.10, 0.08 };
    const double alpha[6] = { M_PI * 0.5, 0.0, 0.0, M_PI * 0.5, -M_PI * 0.5, 0.0 };
    const double qmin[6]  = { -2.8, -2.4, -2.6, -2.8, -2.4, -3.1 };
    const double qmax[6]  = {  2.8,  2.4,  2.6,  2.8,  2.4,  3.1 };

    for (int i = 0; i < TRAJ_NUM_LINKS; i++) {
        arm->a[i] = a[i];
        arm->d[i] = d[i];
        arm->alpha[i] = alpha[i];
        arm->q_min[i] = qmin[i];
        arm->q_max[i] = qmax[i];
    }

    /* Local convex polytopes representing each physical link volume */
    polytope_make_box(&arm->local_hulls[0], 0.0f, 0.0f, -0.08f, 0.07f, 0.07f, 0.09f);
    polytope_make_oct_prism(&arm->local_hulls[1], -0.44f, 0.02f, 0.055f, 0.050f);
    polytope_make_oct_prism(&arm->local_hulls[2], -0.39f, 0.02f, 0.048f, 0.042f);
    polytope_make_box(&arm->local_hulls[3], 0.0f, 0.0f, -0.05f, 0.045f, 0.045f, 0.065f);
    polytope_make_box(&arm->local_hulls[4], 0.0f, 0.0f, -0.04f, 0.040f, 0.040f, 0.055f);
    polytope_make_oct_prism(&arm->local_hulls[5], -0.16f, 0.04f, 0.042f, 0.032f);
}

static void mat4_mul(double out[16], const double A[16], const double B[16]) {
    double tmp[16];
    for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
            tmp[r * 4 + c] = A[r * 4 + 0] * B[0 * 4 + c]
                           + A[r * 4 + 1] * B[1 * 4 + c]
                           + A[r * 4 + 2] * B[2 * 4 + c]
                           + A[r * 4 + 3] * B[3 * 4 + c];
        }
    }
    memcpy(out, tmp, sizeof(tmp));
}

void robot_forward_kinematics(const RobotArmModel *arm, const double q[TRAJ_DOF], ArmState *st) {
    double T_cur[16] = {
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1
    };

    for (int i = 0; i < TRAJ_NUM_LINKS; i++) {
        /* Record revolute joint origin & axis BEFORE applying joint i rotation */
        st->frames[i].origin[0] = T_cur[3];
        st->frames[i].origin[1] = T_cur[7];
        st->frames[i].origin[2] = T_cur[11];
        st->frames[i].axis[0]   = T_cur[2];
        st->frames[i].axis[1]   = T_cur[6];
        st->frames[i].axis[2]   = T_cur[10];

        double ct = cos(q[i]);
        double st_s = sin(q[i]);
        double ca = cos(arm->alpha[i]);
        double sa = sin(arm->alpha[i]);
        double ai = arm->a[i];
        double di = arm->d[i];

        /* Standard DH transform A_i */
        double A[16] = {
            ct, -st_s * ca,  st_s * sa, ai * ct,
            st_s, ct * ca,  -ct * sa,   ai * st_s,
            0.0,  sa,        ca,        di,
            0.0,  0.0,       0.0,       1.0
        };

        double T_next[16];
        mat4_mul(T_next, T_cur, A);
        memcpy(T_cur, T_next, sizeof(T_cur));
        memcpy(st->frames[i].T, T_cur, sizeof(T_cur));

        /* Transform link i convex hull vertices into world frame using Relaxed SIMD FMA */
        const ConvexPolytope *loc = &arm->local_hulls[i];
        ConvexPolytope *wpoly = &st->world_hulls[i];
        wpoly->num_verts = loc->num_verts;

        v128_t c0 = wasm_f32x4_make((float)T_cur[0], (float)T_cur[4], (float)T_cur[8],  0.0f);
        v128_t c1 = wasm_f32x4_make((float)T_cur[1], (float)T_cur[5], (float)T_cur[9],  0.0f);
        v128_t c2 = wasm_f32x4_make((float)T_cur[2], (float)T_cur[6], (float)T_cur[10], 0.0f);
        v128_t vt = wasm_f32x4_make((float)T_cur[3], (float)T_cur[7], (float)T_cur[11], 0.0f);

        for (int32_t v = 0; v < loc->num_verts; v++) {
            v128_t vx = wasm_f32x4_splat(loc->verts[v].x);
            v128_t vy = wasm_f32x4_splat(loc->verts[v].y);
            v128_t vz = wasm_f32x4_splat(loc->verts[v].z);
            v128_t wp = wasm_f32x4_relaxed_madd(c0, vx, vt);
            wp = wasm_f32x4_relaxed_madd(c1, vy, wp);
            wp = wasm_f32x4_relaxed_madd(c2, vz, wp);
            wasm_v128_store(&wpoly->verts[v], wp);
        }
        polytope_compute_aabb(wpoly);
    }
}

void robot_point_jacobian(const ArmState *st, int32_t link_idx,
                          const double p_world[3], double J[3][TRAJ_DOF]) {
    memset(J, 0, sizeof(double) * 3 * TRAJ_DOF);
    for (int32_t j = 0; j <= link_idx && j < TRAJ_DOF; j++) {
        const double *o = st->frames[j].origin;
        const double *z = st->frames[j].axis;
        double rx = p_world[0] - o[0];
        double ry = p_world[1] - o[1];
        double rz = p_world[2] - o[2];
        /* J_col = z x r */
        J[0][j] = z[1] * rz - z[2] * ry;
        J[1][j] = z[2] * rx - z[0] * rz;
        J[2][j] = z[0] * ry - z[1] * rx;
    }
}
