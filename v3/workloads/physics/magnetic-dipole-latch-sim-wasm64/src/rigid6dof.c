#include "dipole.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

extern uint64_t mag_quantize_simd_hash(const DipoleSoA *s, uint64_t h);

static inline Vec3 v3_add(Vec3 a, Vec3 b) { return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v3_sub(Vec3 a, Vec3 b) { return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v3_scale(Vec3 a, float s) { return (Vec3){a.x * s, a.y * s, a.z * s}; }
static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
static inline float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

Quat quat_norm(Quat q) {
    float n2 = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w;
    if (n2 < 1e-12f) return (Quat){0.0f, 0.0f, 0.0f, 1.0f};
    float inv = 1.0f / sqrtf(n2);
    return (Quat){q.x * inv, q.y * inv, q.z * inv, q.w * inv};
}

Quat quat_from_axis_angle(Vec3 axis, float angle) {
    float n = sqrtf(v3_dot(axis, axis));
    if (n < 1e-8f) return (Quat){0.0f, 0.0f, 0.0f, 1.0f};
    float half = 0.5f * angle;
    float s = sinf(half) / n;
    return (Quat){axis.x * s, axis.y * s, axis.z * s, cosf(half)};
}

Vec3 quat_rotate(Quat q, Vec3 v) {
    Vec3 u = {q.x, q.y, q.z};
    float s = q.w;
    Vec3 t = v3_scale(v3_cross(u, v), 2.0f);
    return v3_add(v, v3_add(v3_scale(t, s), v3_cross(u, t)));
}

void mag_world_init(MagWorld *w, float mu_scale) {
    memset(w, 0, sizeof(*w));
    w->mu0_over_4pi = mu_scale;
    w->contact_k = 6500.0f;
    w->contact_c = 12.0f;
    w->friction_mu = 0.35f;
}

int mag_add_body(MagWorld *w, Vec3 pos, Quat q, float mass, float radius, int fixed) {
    if (w->num_bodies >= MAX_BODIES) return -1;
    int id = w->num_bodies++;
    RigidBody *b = &w->bodies[id];
    b->pos = pos;
    b->vel = (Vec3){0, 0, 0};
    b->quat = quat_norm(q);
    b->omega = (Vec3){0, 0, 0};
    b->force = (Vec3){0, 0, 0};
    b->torque = (Vec3){0, 0, 0};
    b->fixed = fixed;
    b->radius = radius;
    if (fixed || mass <= 0.0f) {
        b->inv_mass = 0.0f;
        b->inv_inertia = 0.0f;
    } else {
        b->inv_mass = 1.0f / mass;
        float inertia = 0.4f * mass * radius * radius;
        b->inv_inertia = 1.0f / (inertia > 1e-5f ? inertia : 1e-5f);
    }
    b->lin_damp = 1.8f;
    b->ang_damp = 2.4f;
    b->dipole_start = w->num_dipoles;
    b->dipole_count = 0;
    return id;
}

int mag_add_dipole(MagWorld *w, int body_id, Vec3 local_pos, Vec3 local_moment, float radius) {
    if (w->num_dipoles >= MAX_DIPOLES || body_id < 0 || body_id >= w->num_bodies) return -1;
    int did = w->num_dipoles++;
    w->attach[did].local_pos = local_pos;
    w->attach[did].local_moment = local_moment;
    w->attach[did].radius = radius;
    w->attach[did].body_id = body_id;
    w->bodies[body_id].dipole_count++;
    w->soa.count = w->num_dipoles;
    return did;
}

void mag_sync_dipoles(MagWorld *w) {
    DipoleSoA *s = &w->soa;
    s->count = w->num_dipoles;
    for (int i = 0; i < w->num_dipoles; i++) {
        const DipoleAttachment *a = &w->attach[i];
        const RigidBody *b = &w->bodies[a->body_id];
        Vec3 r_arm = quat_rotate(b->quat, a->local_pos);
        Vec3 wp = v3_add(b->pos, r_arm);
        Vec3 wv = v3_add(b->vel, v3_cross(b->omega, r_arm));
        Vec3 wm = quat_rotate(b->quat, a->local_moment);
        s->px[i] = wp.x;
        s->py[i] = wp.y;
        s->pz[i] = wp.z;
        s->vx[i] = wv.x;
        s->vy[i] = wv.y;
        s->vz[i] = wv.z;
        s->mx[i] = wm.x;
        s->my[i] = wm.y;
        s->mz[i] = wm.z;
        s->radius[i] = a->radius;
        s->body_id[i] = a->body_id;
    }
}

void mag_step_6dof(MagWorld *w, float dt, float floor_y) {
    mag_sync_dipoles(w);
    mag_compute_dipole_pairs_simd(&w->soa, w->mu0_over_4pi, w->contact_k, w->contact_c);

    for (int i = 0; i < w->num_bodies; i++) {
        RigidBody *b = &w->bodies[i];
        b->force = (Vec3){0.0f, 0.0f, 0.0f};
        b->torque = (Vec3){0.0f, 0.0f, 0.0f};
    }

    /* Accumulate dipole forces and lever-arm torques onto owning rigid bodies */
    for (int d = 0; d < w->num_dipoles; d++) {
        int bid = w->soa.body_id[d];
        RigidBody *b = &w->bodies[bid];
        if (b->fixed) continue;
        Vec3 df = {w->soa.fx[d], w->soa.fy[d], w->soa.fz[d]};
        Vec3 dtq = {w->soa.tx[d], w->soa.ty[d], w->soa.tz[d]};
        Vec3 r_arm = {
            w->soa.px[d] - b->pos.x,
            w->soa.py[d] - b->pos.y,
            w->soa.pz[d] - b->pos.z
        };
        b->force = v3_add(b->force, df);
        b->torque = v3_add(b->torque, v3_add(dtq, v3_cross(r_arm, df)));
    }

    /* Body-body velocity-damped contact & optional floor plane */
    for (int i = 0; i < w->num_bodies; i++) {
        RigidBody *bi = &w->bodies[i];
        for (int j = i + 1; j < w->num_bodies; j++) {
            RigidBody *bj = &w->bodies[j];
            if (bi->fixed && bj->fixed) continue;
            Vec3 dpos = v3_sub(bi->pos, bj->pos);
            float rsum = bi->radius + bj->radius;
            float dist2 = v3_dot(dpos, dpos);
            if (dist2 < rsum * rsum && dist2 > 1e-10f) {
                float dist = sqrtf(dist2);
                Vec3 n = v3_scale(dpos, 1.0f / dist);
                float pen = rsum - dist;
                Vec3 rvel = v3_sub(bi->vel, bj->vel);
                float vn = v3_dot(rvel, n);
                float fn = w->contact_k * 0.25f * pen - w->contact_c * vn;
                if (fn < 0.0f) fn = 0.0f;
                Vec3 vt = v3_sub(rvel, v3_scale(n, vn));
                float vt_len = sqrtf(v3_dot(vt, vt));
                Vec3 f_imp = v3_scale(n, fn);
                if (vt_len > 1e-5f) {
                    float ft = w->friction_mu * fn;
                    float scale = ft < vt_len * 20.0f ? ft : vt_len * 20.0f;
                    f_imp = v3_sub(f_imp, v3_scale(vt, scale / vt_len));
                }
                if (!bi->fixed) bi->force = v3_add(bi->force, f_imp);
                if (!bj->fixed) bj->force = v3_sub(bj->force, f_imp);
            }
        }
        if (!bi->fixed && (bi->pos.y - bi->radius) < floor_y) {
            float pen = floor_y - (bi->pos.y - bi->radius);
            float fn = w->contact_k * 0.5f * pen - w->contact_c * bi->vel.y;
            if (fn < 0.0f) fn = 0.0f;
            bi->force.y += fn;
            bi->force.x -= w->friction_mu * fn * (bi->vel.x > 0.0f ? 1.0f : (bi->vel.x < 0.0f ? -1.0f : 0.0f)) * 0.2f;
            bi->force.z -= w->friction_mu * fn * (bi->vel.z > 0.0f ? 1.0f : (bi->vel.z < 0.0f ? -1.0f : 0.0f)) * 0.2f;
        }
    }

    /* Symplectic Euler integration with linear/angular viscous damping */
    for (int i = 0; i < w->num_bodies; i++) {
        RigidBody *b = &w->bodies[i];
        if (b->fixed) continue;

        float ld = 1.0f - b->lin_damp * dt;
        float ad = 1.0f - b->ang_damp * dt;
        if (ld < 0.1f) ld = 0.1f;
        if (ad < 0.1f) ad = 0.1f;

        b->vel = v3_add(v3_scale(b->vel, ld), v3_scale(b->force, b->inv_mass * dt));
        b->omega = v3_add(v3_scale(b->omega, ad), v3_scale(b->torque, b->inv_inertia * dt));
        b->pos = v3_add(b->pos, v3_scale(b->vel, dt));

        /* Quaternion exponential map update */
        Quat dq = {
            0.5f * ( b->omega.x * b->quat.w + b->omega.y * b->quat.z - b->omega.z * b->quat.y),
            0.5f * (-b->omega.x * b->quat.z + b->omega.y * b->quat.w + b->omega.z * b->quat.x),
            0.5f * ( b->omega.x * b->quat.y - b->omega.y * b->quat.x + b->omega.z * b->quat.w),
            0.5f * (-b->omega.x * b->quat.x - b->omega.y * b->quat.y - b->omega.z * b->quat.z)
        };
        b->quat.x += dq.x * dt;
        b->quat.y += dq.y * dt;
        b->quat.z += dq.z * dt;
        b->quat.w += dq.w * dt;
        b->quat = quat_norm(b->quat);
    }
}

uint64_t mag_hash_world(const MagWorld *w, uint64_t seed) {
    uint64_t h = mag_quantize_simd_hash(&w->soa, seed);
    for (int i = 0; i < w->num_bodies; i++) {
        const RigidBody *b = &w->bodies[i];
        int32_t qx = (int32_t)(b->pos.x * 10000.0f);
        int32_t qy = (int32_t)(b->pos.y * 10000.0f);
        int32_t qz = (int32_t)(b->pos.z * 10000.0f);
        int32_t qw = (int32_t)(b->quat.w * 10000.0f);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)qx << 32) | (uint32_t)qy);
        h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)qz << 32) | (uint32_t)qw);
    }
    return h;
}
