#include "friction.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static inline Vec3 v3_add(Vec3 a, Vec3 b) { return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v3_sub(Vec3 a, Vec3 b) { return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v3_scale(Vec3 a, float s) { return (Vec3){a.x * s, a.y * s, a.z * s}; }
static inline float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 v3_cross(Vec3 a, Vec3 b) {
    return (Vec3){
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static Vec3 v3_norm(Vec3 v) {
    float n2 = v3_dot(v, v);
    if (n2 < 1e-12f) return (Vec3){0, 1, 0};
    return v3_scale(v, 1.0f / sqrtf(n2));
}

static Vec3 q_rotate(Quat q, Vec3 v) {
    Vec3 u = {q.x, q.y, q.z};
    Vec3 t = v3_scale(v3_cross(u, v), 2.0f);
    return v3_add(v, v3_add(v3_scale(t, q.w), v3_cross(u, t)));
}

static Vec3 q_rotate_inv(Quat q, Vec3 v) {
    Quat qc = {-q.x, -q.y, -q.z, q.w};
    return q_rotate(qc, v);
}

static void build_basis(Vec3 n, Vec3 *t1, Vec3 *t2) {
    Vec3 ref = fabsf(n.x) < 0.8f ? (Vec3){1.0f, 0.0f, 0.0f} : (Vec3){0.0f, 1.0f, 0.0f};
    *t1 = v3_norm(v3_cross(ref, n));
    *t2 = v3_cross(n, *t1);
}

/* World-space inverse inertia tensor action on vector v: R * diag(inv_I_local) * R^T * v */
static Vec3 inv_inertia_mul(const Body *b, Vec3 v) {
    if (b->fixed || b->inv_mass <= 0.0f) return (Vec3){0, 0, 0};
    Vec3 lv = q_rotate_inv(b->quat, v);
    lv.x *= b->inv_inertia_local.x;
    lv.y *= b->inv_inertia_local.y;
    lv.z *= b->inv_inertia_local.z;
    return q_rotate(b->quat, lv);
}

static float angular_eff_mass(const Body *b0, const Body *b1, Vec3 axis) {
    Vec3 a0 = inv_inertia_mul(b0, axis);
    float k = v3_dot(axis, a0);
    if (b1) {
        Vec3 a1 = inv_inertia_mul(b1, axis);
        k += v3_dot(axis, a1);
    }
    return k > 1e-9f ? (1.0f / k) : 0.0f;
}

static float linear_eff_mass(const Body *b0, const Body *b1, Vec3 r0, Vec3 r1, Vec3 dir) {
    float k = b0->inv_mass;
    Vec3 r0xd = v3_cross(r0, dir);
    k += v3_dot(r0xd, inv_inertia_mul(b0, r0xd));
    if (b1) {
        k += b1->inv_mass;
        Vec3 r1xd = v3_cross(r1, dir);
        k += v3_dot(r1xd, inv_inertia_mul(b1, r1xd));
    }
    return k > 1e-9f ? (1.0f / k) : 0.0f;
}

void rw_init(RollWorld *w, Vec3 plane_n, float plane_d) {
    __builtin_memset(w, 0, sizeof(*w));
    w->plane.normal = v3_norm(plane_n);
    w->plane.d = plane_d;
    w->plane.mu_slide = 0.55f;
    w->plane.mu_roll = 0.08f;
    w->plane.mu_spin = 0.12f;
    w->gravity = (Vec3){0.0f, -9.81f, 0.0f};
}

int rw_add_sphere(RollWorld *w, Vec3 pos, float radius, float mass, float mu_s, float mu_r, float mu_sp) {
    if (w->num_bodies >= MAX_BODIES) return -1;
    int id = w->num_bodies++;
    Body *b = &w->bodies[id];
    memset(b, 0, sizeof(*b));
    b->kind = SHAPE_SPHERE;
    b->pos = pos;
    b->quat = (Quat){0, 0, 0, 1};
    b->radius = radius;
    b->half_len = 0.0f;
    b->mu_slide = mu_s;
    b->mu_roll = mu_r;
    b->mu_spin = mu_sp;
    b->restitution = 0.15f;
    if (mass <= 0.0f) {
        b->fixed = 1;
    } else {
        b->inv_mass = 1.0f / mass;
        float i_sph = 0.4f * mass * radius * radius;
        float inv_i = 1.0f / i_sph;
        b->inv_inertia_local = (Vec3){inv_i, inv_i, inv_i};
    }
    return id;
}

int rw_add_cylinder(RollWorld *w, Vec3 pos, Quat q, float radius, float half_len, float mass, float mu_s, float mu_r, float mu_sp) {
    if (w->num_bodies >= MAX_BODIES) return -1;
    int id = w->num_bodies++;
    Body *b = &w->bodies[id];
    memset(b, 0, sizeof(*b));
    b->kind = SHAPE_CYLINDER;
    b->pos = pos;
    b->quat = q;
    b->radius = radius;
    b->half_len = half_len;
    b->mu_slide = mu_s;
    b->mu_roll = mu_r;
    b->mu_spin = mu_sp;
    b->restitution = 0.12f;
    if (mass <= 0.0f) {
        b->fixed = 1;
    } else {
        b->inv_mass = 1.0f / mass;
        float full_l = 2.0f * half_len;
        float iy = 0.5f * mass * radius * radius;
        float ix = (1.0f / 12.0f) * mass * (3.0f * radius * radius + full_l * full_l);
        b->inv_inertia_local = (Vec3){1.0f / ix, 1.0f / iy, 1.0f / ix};
    }
    return id;
}

static void push_contact(RollWorld *w, int i0, int i1, Vec3 pt, Vec3 n, float pen, float eff_r, float dt) {
    if (w->num_contacts >= MAX_CONTACTS || pen <= -0.002f) return;
    Contact *c = &w->contacts[w->num_contacts++];
    memset(c, 0, sizeof(*c));
    c->b0 = i0;
    c->b1 = i1;
    c->pt = pt;
    c->n = n;
    build_basis(n, &c->t1, &c->t2);
    const Body *b0 = &w->bodies[i0];
    const Body *b1 = (i1 >= 0) ? &w->bodies[i1] : NULL;

    c->r0 = v3_sub(pt, b0->pos);
    c->r1 = b1 ? v3_sub(pt, b1->pos) : (Vec3){0, 0, 0};
    c->pen = pen;
    c->eff_radius = eff_r;

    c->eff_mass_n = linear_eff_mass(b0, b1, c->r0, c->r1, n);
    c->eff_mass_t1 = linear_eff_mass(b0, b1, c->r0, c->r1, c->t1);
    c->eff_mass_t2 = linear_eff_mass(b0, b1, c->r0, c->r1, c->t2);

    c->eff_ang_n = angular_eff_mass(b0, b1, n);
    c->eff_ang_t1 = angular_eff_mass(b0, b1, c->t1);
    c->eff_ang_t2 = angular_eff_mass(b0, b1, c->t2);

    float slop = 0.0005f;
    float pen_corr = pen > slop ? (pen - slop) : 0.0f;
    c->bias_n = (0.22f / dt) * pen_corr;

    /* Restitution bias */
    Vec3 v0 = v3_add(b0->vel, v3_cross(b0->omega, c->r0));
    Vec3 v1 = b1 ? v3_add(b1->vel, v3_cross(b1->omega, c->r1)) : (Vec3){0, 0, 0};
    float vn = v3_dot(v3_sub(v0, v1), n);
    float rest = b1 ? 0.5f * (b0->restitution + b1->restitution) : b0->restitution;
    if (vn < -0.5f) {
        c->bias_n -= rest * vn;
    }

    if (b1) {
        c->mu_slide = sqrtf(b0->mu_slide * b1->mu_slide);
        c->mu_roll = sqrtf(b0->mu_roll * b1->mu_roll);
        c->mu_spin = sqrtf(b0->mu_spin * b1->mu_spin);
    } else {
        c->mu_slide = sqrtf(b0->mu_slide * w->plane.mu_slide);
        c->mu_roll = 0.5f * (b0->mu_roll + w->plane.mu_roll);
        c->mu_spin = 0.5f * (b0->mu_spin + w->plane.mu_spin);
    }
}

static void generate_contacts(RollWorld *w, float dt) {
    w->num_contacts = 0;
    Vec3 pn = w->plane.normal;
    float pd = w->plane.d;

    for (int i = 0; i < w->num_bodies; i++) {
        const Body *b = &w->bodies[i];
        if (b->kind == SHAPE_SPHERE) {
            float dist = v3_dot(pn, b->pos) - pd;
            if (dist < b->radius) {
                Vec3 pt = v3_sub(b->pos, v3_scale(pn, dist));
                push_contact(w, i, -1, pt, pn, b->radius - dist, b->radius, dt);
            }
        } else {
            /* Cylinder-Plane: test two endcap ring support points along cylinder axis */
            Vec3 axis = q_rotate(b->quat, (Vec3){0, 1, 0});
            /* Radial direction perpendicular to axis lying most in -pn direction */
            float ax_n = v3_dot(axis, pn);
            Vec3 rad_dir = v3_sub(v3_scale(axis, ax_n), pn);
            float rl2 = v3_dot(rad_dir, rad_dir);
            if (rl2 > 1e-8f) {
                rad_dir = v3_scale(rad_dir, b->radius / sqrtf(rl2));
            } else {
                rad_dir = (Vec3){0, 0, 0};
            }
            for (int end = -1; end <= 1; end += 2) {
                Vec3 cap_c = v3_add(b->pos, v3_scale(axis, (float)end * b->half_len));
                Vec3 supp = v3_add(cap_c, rad_dir);
                float dist = v3_dot(pn, supp) - pd;
                if (dist < 0.0f) {
                    Vec3 pt = v3_sub(supp, v3_scale(pn, dist));
                    push_contact(w, i, -1, pt, pn, -dist, b->radius, dt);
                }
            }
        }

        /* Body-body pairwise contacts (approximated via capsule/sphere centerline closest points) */
        for (int j = i + 1; j < w->num_bodies; j++) {
            const Body *bj = &w->bodies[j];
            if (b->fixed && bj->fixed) continue;
            Vec3 p0 = b->pos;
            Vec3 p1 = bj->pos;
            if (b->kind == SHAPE_CYLINDER) {
                Vec3 ax = q_rotate(b->quat, (Vec3){0, 1, 0});
                float t = v3_dot(v3_sub(p1, p0), ax);
                if (t > b->half_len) t = b->half_len;
                if (t < -b->half_len) t = -b->half_len;
                p0 = v3_add(p0, v3_scale(ax, t));
            }
            if (bj->kind == SHAPE_CYLINDER) {
                Vec3 ax = q_rotate(bj->quat, (Vec3){0, 1, 0});
                float t = v3_dot(v3_sub(p0, p1), ax);
                if (t > bj->half_len) t = bj->half_len;
                if (t < -bj->half_len) t = -bj->half_len;
                p1 = v3_add(p1, v3_scale(ax, t));
            }
            Vec3 d = v3_sub(p0, p1);
            float rsum = b->radius + bj->radius;
            float d2 = v3_dot(d, d);
            if (d2 < rsum * rsum && d2 > 1e-10f) {
                float dist = sqrtf(d2);
                Vec3 n = v3_scale(d, 1.0f / dist);
                Vec3 pt = v3_add(p1, v3_scale(n, bj->radius));
                float eff_r = (b->radius * bj->radius) / rsum;
                push_contact(w, i, j, pt, n, rsum - dist, eff_r, dt);
            }
        }
    }
}

static void apply_linear_angular_impulse(Body *b0, Body *b1, Vec3 r0, Vec3 r1, Vec3 imp) {
    if (!b0->fixed) {
        b0->vel = v3_add(b0->vel, v3_scale(imp, b0->inv_mass));
        b0->omega = v3_add(b0->omega, inv_inertia_mul(b0, v3_cross(r0, imp)));
    }
    if (b1 && !b1->fixed) {
        b1->vel = v3_sub(b1->vel, v3_scale(imp, b1->inv_mass));
        b1->omega = v3_sub(b1->omega, inv_inertia_mul(b1, v3_cross(r1, imp)));
    }
}

static void apply_angular_only_impulse(Body *b0, Body *b1, Vec3 ang_imp) {
    if (!b0->fixed) {
        b0->omega = v3_add(b0->omega, inv_inertia_mul(b0, ang_imp));
    }
    if (b1 && !b1->fixed) {
        b1->omega = v3_sub(b1->omega, inv_inertia_mul(b1, ang_imp));
    }
}

void rw_step(RollWorld *w, float dt, int solver_iters) {
    generate_contacts(w, dt);

    /* Apply gravity prior to constraint solve so normal impulses carry weight */
    for (int i = 0; i < w->num_bodies; i++) {
        Body *b = &w->bodies[i];
        if (!b->fixed && b->inv_mass > 0.0f) {
            b->vel = v3_add(b->vel, v3_scale(w->gravity, dt));
        }
    }

    for (int it = 0; it < solver_iters; it++) {
        for (int ci = 0; ci < w->num_contacts; ci++) {
            Contact *c = &w->contacts[ci];
            Body *b0 = &w->bodies[c->b0];
            Body *b1 = (c->b1 >= 0) ? &w->bodies[c->b1] : NULL;

            /* 1. Normal non-penetration impulse */
            Vec3 v0 = v3_add(b0->vel, v3_cross(b0->omega, c->r0));
            Vec3 v1 = b1 ? v3_add(b1->vel, v3_cross(b1->omega, c->r1)) : (Vec3){0, 0, 0};
            Vec3 dv = v3_sub(v0, v1);
            float vn = v3_dot(dv, c->n);
            float dln = (-vn + c->bias_n) * c->eff_mass_n;
            float old_ln = c->lambda_n;
            c->lambda_n = old_ln + dln;
            if (c->lambda_n < 0.0f) c->lambda_n = 0.0f;
            dln = c->lambda_n - old_ln;
            apply_linear_angular_impulse(b0, b1, c->r0, c->r1, v3_scale(c->n, dln));

            /* 2. 2D Coulomb sliding friction impulse */
            v0 = v3_add(b0->vel, v3_cross(b0->omega, c->r0));
            v1 = b1 ? v3_add(b1->vel, v3_cross(b1->omega, c->r1)) : (Vec3){0, 0, 0};
            dv = v3_sub(v0, v1);
            float dlt1 = -v3_dot(dv, c->t1) * c->eff_mass_t1;
            float dlt2 = -v3_dot(dv, c->t2) * c->eff_mass_t2;
            PairF32 clamped_t = clamp_2d_cone(
                c->lambda_t1 + dlt1,
                c->lambda_t2 + dlt2,
                c->mu_slide * c->lambda_n
            );
            dlt1 = clamped_t.a - c->lambda_t1;
            dlt2 = clamped_t.b - c->lambda_t2;
            c->lambda_t1 = clamped_t.a;
            c->lambda_t2 = clamped_t.b;
            Vec3 imp_t = v3_add(v3_scale(c->t1, dlt1), v3_scale(c->t2, dlt2));
            apply_linear_angular_impulse(b0, b1, c->r0, c->r1, imp_t);

            /* 3. Torsional (spinning) friction around contact normal */
            Vec3 dw = b1 ? v3_sub(b0->omega, b1->omega) : b0->omega;
            float wn = v3_dot(dw, c->n);
            float dl_spin = -wn * c->eff_ang_n;
            float max_spin = c->mu_spin * c->eff_radius * c->lambda_n;
            float new_spin = c->lambda_spin + dl_spin;
            if (new_spin > max_spin) new_spin = max_spin;
            if (new_spin < -max_spin) new_spin = -max_spin;
            dl_spin = new_spin - c->lambda_spin;
            c->lambda_spin = new_spin;
            apply_angular_only_impulse(b0, b1, v3_scale(c->n, dl_spin));

            /* 4. 2-axis rolling resistance angular impulse perpendicular to contact normal */
            dw = b1 ? v3_sub(b0->omega, b1->omega) : b0->omega;
            float dl_r1 = -v3_dot(dw, c->t1) * c->eff_ang_t1;
            float dl_r2 = -v3_dot(dw, c->t2) * c->eff_ang_t2;
            PairF32 clamped_r = clamp_2d_cone(
                c->lambda_roll1 + dl_r1,
                c->lambda_roll2 + dl_r2,
                c->mu_roll * c->eff_radius * c->lambda_n
            );
            dl_r1 = clamped_r.a - c->lambda_roll1;
            dl_r2 = clamped_r.b - c->lambda_roll2;
            c->lambda_roll1 = clamped_r.a;
            c->lambda_roll2 = clamped_r.b;
            Vec3 imp_r = v3_add(v3_scale(c->t1, dl_r1), v3_scale(c->t2, dl_r2));
            apply_angular_only_impulse(b0, b1, imp_r);
        }
    }

    /* Integrate positions & orientations (gravity already applied before solver) */
    simd_integrate_bodies(w->bodies, w->num_bodies, (Vec3){0, 0, 0}, dt);
}

uint64_t rw_hash(const RollWorld *w, uint64_t seed) {
    return simd_hash_bodies(w->bodies, w->num_bodies, seed);
}
