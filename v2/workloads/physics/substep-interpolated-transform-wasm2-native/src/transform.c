#include "transform.h"
#include "glorp_shim.h"
#include <math.h>

Quat quat_normalize(Quat q) {
    double n2 = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w;
    if (n2 < 1e-24) {
        return (Quat){0.0, 0.0, 0.0, 1.0};
    }
    double inv = 1.0 / sqrt(n2);
    return (Quat){q.x * inv, q.y * inv, q.z * inv, q.w * inv};
}

Quat quat_mul(Quat a, Quat b) {
    return (Quat){
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
    };
}

Quat quat_integrate_exp(Quat q, Vec3 omega, double dt) {
    double wx = omega.x * dt;
    double wy = omega.y * dt;
    double wz = omega.z * dt;
    double theta = sqrt(wx * wx + wy * wy + wz * wz);
    Quat dq;
    if (theta < 1e-6) {
        double half = 0.5;
        dq = (Quat){wx * half, wy * half, wz * half, 1.0};
    } else {
        double half_theta = 0.5 * theta;
        double s = sin(half_theta) / theta;
        dq = (Quat){wx * s, wy * s, wz * s, cos(half_theta)};
    }
    return quat_normalize(quat_mul(dq, q));
}

Quat quat_slerp_shortest(Quat a, Quat b, double alpha) {
    double dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    if (dot < 0.0) {
        b.x = -b.x;
        b.y = -b.y;
        b.z = -b.z;
        b.w = -b.w;
        dot = -dot;
    }
    if (dot > 0.9995) {
        Quat r = {
            a.x + (b.x - a.x) * alpha,
            a.y + (b.y - a.y) * alpha,
            a.z + (b.z - a.z) * alpha,
            a.w + (b.w - a.w) * alpha
        };
        return quat_normalize(r);
    }
    if (dot > 1.0) dot = 1.0;
    double sin_theta = sqrt(1.0 - dot * dot);
    double theta = atan2(sin_theta, dot);
    double inv_sin = 1.0 / sin_theta;
    double s0 = sin((1.0 - alpha) * theta) * inv_sin;
    double s1 = sin(alpha * theta) * inv_sin;
    return (Quat){
        s0 * a.x + s1 * b.x,
        s0 * a.y + s1 * b.y,
        s0 * a.z + s1 * b.z,
        s0 * a.w + s1 * b.w
    };
}

Pose pose_interpolate(Pose prev, Pose curr, double alpha) {
    Pose out;
    out.pos.x = prev.pos.x + (curr.pos.x - prev.pos.x) * alpha;
    out.pos.y = prev.pos.y + (curr.pos.y - prev.pos.y) * alpha;
    out.pos.z = prev.pos.z + (curr.pos.z - prev.pos.z) * alpha;
    out.orient = quat_slerp_shortest(prev.orient, curr.orient, alpha);
    return out;
}

void pose_to_mat4(Pose p, Mat4 *out) {
    double x = p.orient.x, y = p.orient.y, z = p.orient.z, w = p.orient.w;
    double xx = x * x, yy = y * y, zz = z * z;
    double xy = x * y, xz = x * z, yz = y * z;
    double wx = w * x, wy = w * y, wz = w * z;

    out->m[0]  = 1.0 - 2.0 * (yy + zz);
    out->m[1]  = 2.0 * (xy + wz);
    out->m[2]  = 2.0 * (xz - wy);
    out->m[3]  = 0.0;

    out->m[4]  = 2.0 * (xy - wz);
    out->m[5]  = 1.0 - 2.0 * (xx + zz);
    out->m[6]  = 2.0 * (yz + wx);
    out->m[7]  = 0.0;

    out->m[8]  = 2.0 * (xz + wy);
    out->m[9]  = 2.0 * (yz - wx);
    out->m[10] = 1.0 - 2.0 * (xx + yy);
    out->m[11] = 0.0;

    out->m[12] = p.pos.x;
    out->m[13] = p.pos.y;
    out->m[14] = p.pos.z;
    out->m[15] = 1.0;
}

void world_init(SubstepWorld *w, uint32_t count, double fixed_dt, double max_frame_dt) {
    w->count = count;
    w->fixed_dt = fixed_dt;
    w->max_frame_dt = max_frame_dt;
    w->accumulator = 0.0;
    w->sim_time = 0.0;
    w->prev_poses = (Pose *)glorp_calloc(count, sizeof(Pose));
    w->curr_poses = (Pose *)glorp_calloc(count, sizeof(Pose));
    w->dyn = (BodyDyn *)glorp_calloc(count, sizeof(BodyDyn));
}

static void step_fixed_tick(SubstepWorld *w) {
    double dt = w->fixed_dt;
    for (uint32_t i = 0; i < w->count; i++) {
        w->prev_poses[i] = w->curr_poses[i];

        Pose *c = &w->curr_poses[i];
        BodyDyn *d = &w->dyn[i];

        // Coupled harmonic restoring force + swirl torque
        double fx = -d->spring_k * c->pos.x - 0.35 * c->pos.z;
        double fy = -d->spring_k * c->pos.y - 0.98 * (1.0 / (d->inv_mass > 1e-9 ? d->inv_mass : 1.0));
        double fz = -d->spring_k * c->pos.z + 0.35 * c->pos.x;

        double damp = 1.0 / (1.0 + d->damping * dt);
        d->vel.x = (d->vel.x + fx * d->inv_mass * dt) * damp;
        d->vel.y = (d->vel.y + fy * d->inv_mass * dt) * damp;
        d->vel.z = (d->vel.z + fz * d->inv_mass * dt) * damp;

        c->pos.x += d->vel.x * dt;
        c->pos.y += d->vel.y * dt;
        c->pos.z += d->vel.z * dt;

        // Ground bounce at y = -2.0
        if (c->pos.y < -2.0) {
            c->pos.y = -2.0;
            if (d->vel.y < 0.0) d->vel.y = -0.65 * d->vel.y;
            d->ang_vel.z += 0.12 * d->vel.x;
        }

        d->ang_vel.x *= damp;
        d->ang_vel.y *= damp;
        d->ang_vel.z *= damp;
        c->orient = quat_integrate_exp(c->orient, d->ang_vel, dt);
    }
    w->sim_time += dt;
}

uint32_t world_step_frame(SubstepWorld *w, double frame_dt, double *out_alpha) {
    if (frame_dt > w->max_frame_dt) frame_dt = w->max_frame_dt;
    if (frame_dt < 0.0) frame_dt = 0.0;
    w->accumulator += frame_dt;

    uint32_t ticks = 0;
    while (w->accumulator >= w->fixed_dt) {
        step_fixed_tick(w);
        w->accumulator -= w->fixed_dt;
        ticks++;
    }
    *out_alpha = w->accumulator / w->fixed_dt;
    return ticks;
}

void world_interpolate_matrices(const SubstepWorld *w, double alpha, Mat4 *out_mats) {
    for (uint32_t i = 0; i < w->count; i++) {
        Pose interp = pose_interpolate(w->prev_poses[i], w->curr_poses[i], alpha);
        pose_to_mat4(interp, &out_mats[i]);
    }
}
