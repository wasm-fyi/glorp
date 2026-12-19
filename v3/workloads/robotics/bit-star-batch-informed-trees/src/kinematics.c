#include "bitstar.h"

/* 6-DOF articulated manipulator forward kinematics:
 * Computes 7 joint/end-effector 3D positions in workspace from 6 joint angles. */
static void forward_kinematics(const RobotEnv *env, const Config6 *cfg, Vec3f pts[BIT_DOF + 1]) {
    double q0 = cfg->q[0]; /* base yaw */
    double q1 = cfg->q[1]; /* shoulder pitch */
    double q2 = cfg->q[2]; /* elbow pitch */
    double q3 = cfg->q[3]; /* forearm yaw */
    double q4 = cfg->q[4]; /* wrist pitch */
    double q5 = cfg->q[5]; /* tool pitch/roll offset */

    double c0 = cos(q0), s0 = sin(q0);
    double p1 = q1;
    double p2 = q1 + q2;
    double yaw2 = q0 + q3;
    double cy2 = cos(yaw2), sy2 = sin(yaw2);
    double p3 = p2 + q4;
    double p4 = p3 + 0.5 * q5;

    pts[0] = (Vec3f){ 0.0f, 0.0f, 0.0f };
    /* Link 0: vertical pedestal */
    pts[1] = (Vec3f){ 0.0f, 0.0f, env->link_lengths[0] };

    /* Link 1: upper arm */
    double r1 = env->link_lengths[1] * cos(p1);
    double z1 = env->link_lengths[1] * sin(p1);
    pts[2] = (Vec3f){
        pts[1].x + (float)(r1 * c0),
        pts[1].y + (float)(r1 * s0),
        pts[1].z + (float)z1
    };

    /* Link 2: forearm */
    double r2 = env->link_lengths[2] * cos(p2);
    double z2 = env->link_lengths[2] * sin(p2);
    pts[3] = (Vec3f){
        pts[2].x + (float)(r2 * c0),
        pts[2].y + (float)(r2 * s0),
        pts[2].z + (float)z2
    };

    /* Link 3: yaw-offset elbow extension */
    double r3 = env->link_lengths[3] * cos(p2);
    double z3 = env->link_lengths[3] * sin(p2);
    pts[4] = (Vec3f){
        pts[3].x + (float)(r3 * cy2),
        pts[3].y + (float)(r3 * sy2),
        pts[3].z + (float)z3
    };

    /* Link 4: wrist link */
    double r4 = env->link_lengths[4] * cos(p3);
    double z4 = env->link_lengths[4] * sin(p3);
    pts[5] = (Vec3f){
        pts[4].x + (float)(r4 * cy2),
        pts[4].y + (float)(r4 * sy2),
        pts[4].z + (float)z4
    };

    /* Link 5: end-effector tool */
    double r5 = env->link_lengths[5] * cos(p4);
    double z5 = env->link_lengths[5] * sin(p4);
    pts[6] = (Vec3f){
        pts[5].x + (float)(r5 * cy2 - 0.15 * env->link_lengths[5] * sin(q5) * sy2),
        pts[5].y + (float)(r5 * sy2 + 0.15 * env->link_lengths[5] * sin(q5) * cy2),
        pts[5].z + (float)z5
    };
}

/* Relaxed-SIMD point-to-AABB squared distance check for 4 sample points along a link capsule */
static bool capsule_hits_box_relaxed(Vec3f a, Vec3f b, float rad2, const BoxObstacle *box) {
    /* Evaluate 4 sample points along segment t = {0.0, 0.3333, 0.6667, 1.0} in parallel */
    v128_t vt = wasm_f32x4_make(0.0f, 0.33333334f, 0.6666667f, 1.0f);
    v128_t px = wasm_f32x4_relaxed_madd(vt, wasm_f32x4_splat(b.x - a.x), wasm_f32x4_splat(a.x));
    v128_t py = wasm_f32x4_relaxed_madd(vt, wasm_f32x4_splat(b.y - a.y), wasm_f32x4_splat(a.y));
    v128_t pz = wasm_f32x4_relaxed_madd(vt, wasm_f32x4_splat(b.z - a.z), wasm_f32x4_splat(a.z));

    v128_t dx = wasm_f32x4_sub(wasm_f32x4_abs(wasm_f32x4_sub(px, wasm_f32x4_splat(box->cx))),
                               wasm_f32x4_splat(box->hx));
    v128_t dy = wasm_f32x4_sub(wasm_f32x4_abs(wasm_f32x4_sub(py, wasm_f32x4_splat(box->cy))),
                               wasm_f32x4_splat(box->hy));
    v128_t dz = wasm_f32x4_sub(wasm_f32x4_abs(wasm_f32x4_sub(pz, wasm_f32x4_splat(box->cz))),
                               wasm_f32x4_splat(box->hz));

    v128_t zero = wasm_f32x4_splat(0.0f);
    dx = wasm_f32x4_relaxed_max(dx, zero);
    dy = wasm_f32x4_relaxed_max(dy, zero);
    dz = wasm_f32x4_relaxed_max(dz, zero);

    v128_t d2 = wasm_f32x4_relaxed_madd(dx, dx,
                wasm_f32x4_relaxed_madd(dy, dy, wasm_f32x4_mul(dz, dz)));
    v128_t mask = wasm_f32x4_le(d2, wasm_f32x4_splat(rad2));
    return wasm_v128_any_true(mask);
}

bool robot_state_valid(const RobotEnv *env, const Config6 *cfg) {
    for (int i = 0; i < BIT_DOF; i++) {
        if (cfg->q[i] < env->q_min[i] || cfg->q[i] > env->q_max[i]) return false;
    }

    Vec3f pts[BIT_DOF + 1];
    forward_kinematics(env, cfg, pts);

    /* Floor plane clearance (z >= 0.04 for moving links) */
    for (int j = 2; j <= BIT_DOF; j++) {
        if (pts[j].z < 0.04f) return false;
    }

    float rad2 = env->link_radius * env->link_radius;
    for (int link = 1; link < BIT_DOF; link++) {
        Vec3f a = pts[link];
        Vec3f b = pts[link + 1];
        for (int bi = 0; bi < env->box_count; bi++) {
            if (capsule_hits_box_relaxed(a, b, rad2, &env->boxes[bi])) {
                return false;
            }
        }
    }
    return true;
}

/* Tail-call adaptive binary subdivision CCD along edge [a, b] */
typedef struct {
    const RobotEnv *env;
    const Config6 *a;
    const Config6 *b;
    int32_t max_steps;
    int32_t *counter;
} CCDCtx;

static bool ccd_check_step(const CCDCtx *ctx, int32_t idx);

__attribute__((noinline))
static bool ccd_eval_mid(const CCDCtx *ctx, int32_t idx) {
    /* Van der Corput / dyadic binary subdivision order for early collision rejection */
    int32_t level = 0;
    int32_t tmp = idx + 1;
    while (tmp > 1) { tmp >>= 1; level++; }
    int32_t denom = 1 << (level + 1);
    int32_t offset = (idx + 1) - (1 << level);
    double t = (double)(2 * offset + 1) / (double)denom;

    Config6 mid = cfg_lerp(ctx->a, ctx->b, t);
    (*ctx->counter)++;
    if (!robot_state_valid(ctx->env, &mid)) return false;

    __attribute__((musttail))
    return ccd_check_step(ctx, idx + 1);
}

__attribute__((noinline))
static bool ccd_check_step(const CCDCtx *ctx, int32_t idx) {
    if (idx >= ctx->max_steps) return true;
    __attribute__((musttail))
    return ccd_eval_mid(ctx, idx);
}

bool robot_edge_valid(const RobotEnv *env, const Config6 *a, const Config6 *b, int32_t *ccd_counter) {
    double dist = cfg_dist(a, b);
    int32_t steps = (int32_t)ceil(dist / 0.14);
    if (steps < 3) steps = 3;
    if (steps > 24) steps = 24;

    CCDCtx ctx;
    ctx.env = env;
    ctx.a = a;
    ctx.b = b;
    ctx.max_steps = steps;
    ctx.counter = ccd_counter;
    return ccd_check_step(&ctx, 0);
}

static void add_obst(RobotEnv *env, float cx, float cy, float cz, float hx, float hy, float hz) {
    if (env->box_count >= BIT_MAX_OBST) return;
    BoxObstacle *b = &env->boxes[env->box_count++];
    b->cx = cx; b->cy = cy; b->cz = cz;
    b->hx = hx; b->hy = hy; b->hz = hz;
    b->pad0 = 0.0f; b->pad1 = 0.0f;
}

void env_build_scenario(RobotEnv *env, int32_t scenario_id, Config6 *out_start, Config6 *out_goal) {
    env->box_count = 0;
    env->link_lengths[0] = 0.42f;
    env->link_lengths[1] = 0.65f;
    env->link_lengths[2] = 0.58f;
    env->link_lengths[3] = 0.24f;
    env->link_lengths[4] = 0.34f;
    env->link_lengths[5] = 0.22f;
    env->link_radius = 0.055f;

    env->q_min[0] = -2.6; env->q_max[0] = 2.6;
    env->q_min[1] = -0.3; env->q_max[1] = 2.2;
    env->q_min[2] = -2.2; env->q_max[2] = 2.0;
    env->q_min[3] = -1.8; env->q_max[3] = 1.8;
    env->q_min[4] = -1.8; env->q_max[4] = 1.8;
    env->q_min[5] = -2.2; env->q_max[5] = 2.2;

    if (scenario_id == 0) {
        /* Scenario 0: Vertical central divider + overhead shelf beam (forces arm fold & sweep) */
        add_obst(env,  0.95f,  0.00f, 0.85f, 0.14f, 0.12f, 0.45f);
        add_obst(env,  0.80f,  0.55f, 1.35f, 0.35f, 0.35f, 0.10f);
        add_obst(env,  0.80f, -0.55f, 0.45f, 0.30f, 0.22f, 0.14f);
        add_obst(env, -0.65f,  0.65f, 0.90f, 0.20f, 0.20f, 0.50f);

        *out_start = (Config6){{ -0.95, 0.65, -0.55,  0.10, -0.25,  0.20 }};
        *out_goal  = (Config6){{  1.05, 0.72, -0.48, -0.15,  0.30, -0.25 }};
    } else if (scenario_id == 1) {
        /* Scenario 1: Dual-pillar gantry with low cross-beam */
        add_obst(env,  0.75f,  0.35f, 0.75f, 0.12f, 0.12f, 0.55f);
        add_obst(env,  0.75f, -0.35f, 0.75f, 0.12f, 0.12f, 0.55f);
        add_obst(env,  0.75f,  0.00f, 1.28f, 0.14f, 0.48f, 0.10f);
        add_obst(env,  1.25f,  0.00f, 0.35f, 0.18f, 0.55f, 0.25f);
        add_obst(env, -0.50f, -0.75f, 0.85f, 0.22f, 0.20f, 0.45f);

        *out_start = (Config6){{ -1.25, 0.90, -0.80, -0.20,  0.40,  0.10 }};
        *out_goal  = (Config6){{  0.90, 0.55, -0.35,  0.35, -0.30,  0.45 }};
    } else {
        /* Scenario 2: Cluttered workstation shelf with staggered vertical baffles */
        add_obst(env,  0.88f,  0.18f, 0.95f, 0.12f, 0.10f, 0.52f);
        add_obst(env,  0.45f, -0.65f, 0.82f, 0.14f, 0.14f, 0.50f);
        add_obst(env,  0.35f,  0.85f, 0.72f, 0.16f, 0.16f, 0.48f);
        add_obst(env,  1.10f, -0.20f, 1.25f, 0.28f, 0.42f, 0.10f);
        add_obst(env,  0.95f,  0.30f, 0.28f, 0.30f, 0.35f, 0.14f);

        *out_start = (Config6){{ -1.40, 0.75, -0.65,  0.25,  0.15, -0.35 }};
        *out_goal  = (Config6){{  1.35, 0.82, -0.70, -0.30,  0.25,  0.30 }};
    }
}
