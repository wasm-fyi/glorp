#include "rrt_connect.h"

__attribute__((used)) float fminf(float a, float b) {
    return wasm_f32x4_extract_lane(wasm_f32x4_min(wasm_f32x4_splat(a), wasm_f32x4_splat(b)), 0);
}

__attribute__((used)) float fmaxf(float a, float b) {
    return wasm_f32x4_extract_lane(wasm_f32x4_max(wasm_f32x4_splat(a), wasm_f32x4_splat(b)), 0);
}

static inline Vec3 v_add(Vec3 a, Vec3 b) { return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v_sub(Vec3 a, Vec3 b) { return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v_scale(Vec3 a, float s) { return (Vec3){a.x * s, a.y * s, a.z * s}; }
static inline float v_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

static inline float clamp01(float x) {
    if (x < 0.0f) return 0.0f;
    if (x > 1.0f) return 1.0f;
    return x;
}

static float point_aabb_dist2(Vec3 p, const AABB *b) {
    float dx = 0.0f, dy = 0.0f, dz = 0.0f;
    if (p.x < b->lo.x) dx = b->lo.x - p.x; else if (p.x > b->hi.x) dx = p.x - b->hi.x;
    if (p.y < b->lo.y) dy = b->lo.y - p.y; else if (p.y > b->hi.y) dy = p.y - b->hi.y;
    if (p.z < b->lo.z) dz = b->lo.z - p.z; else if (p.z > b->hi.z) dz = p.z - b->hi.z;
    return dx * dx + dy * dy + dz * dz;
}

static bool capsule_hits_aabb(const Capsule *c, const AABB *box) {
    float r2 = c->r * c->r;
    Vec3 d = v_sub(c->b, c->a);
    for (int k = 0; k <= 4; k++) {
        Vec3 p = v_add(c->a, v_scale(d, (float)k * 0.25f));
        if (point_aabb_dist2(p, box) <= r2) return true;
    }
    return false;
}

static float seg_seg_dist2(Vec3 p1, Vec3 q1, Vec3 p2, Vec3 q2) {
    Vec3 d1 = v_sub(q1, p1);
    Vec3 d2 = v_sub(q2, p2);
    Vec3 r = v_sub(p1, p2);
    float a = v_dot(d1, d1);
    float e = v_dot(d2, d2);
    float f = v_dot(d2, r);
    float s = 0.0f, t = 0.0f;
    if (a <= 1e-8f && e <= 1e-8f) return v_dot(r, r);
    if (a <= 1e-8f) {
        t = clamp01(f / e);
    } else {
        float c = v_dot(d1, r);
        if (e <= 1e-8f) {
            s = clamp01(-c / a);
        } else {
            float b = v_dot(d1, d2);
            float denom = a * e - b * b;
            s = (denom != 0.0f) ? clamp01((b * f - c * e) / denom) : 0.0f;
            t = (b * s + f) / e;
            if (t < 0.0f) { t = 0.0f; s = clamp01(-c / a); }
            else if (t > 1.0f) { t = 1.0f; s = clamp01((b - c) / a); }
        }
    }
    Vec3 c1 = v_add(p1, v_scale(d1, s));
    Vec3 c2 = v_add(p2, v_scale(d2, t));
    Vec3 diff = v_sub(c1, c2);
    return v_dot(diff, diff);
}

void manip_init_narrow_cell(Manipulator7 *m) {
    const float lens[RRT_NUM_LINKS] = {0.34f, 0.42f, 0.40f, 0.36f, 0.24f, 0.18f, 0.12f};
    const float rads[RRT_NUM_LINKS] = {0.10f, 0.08f, 0.07f, 0.06f, 0.05f, 0.04f, 0.03f};
    const float qmin[RRT_DOF] = {-2.9f, -1.6f, -2.6f, -2.0f, -2.7f, -2.0f, -3.0f};
    const float qmax[RRT_DOF] = { 2.9f,  1.6f,  2.6f,  2.0f,  2.7f,  2.0f,  3.0f};
    const float w[8] = {1.8f, 1.6f, 1.3f, 1.1f, 0.8f, 0.6f, 0.4f, 0.0f};

    for (int i = 0; i < RRT_NUM_LINKS; i++) {
        m->link_len[i] = lens[i];
        m->link_rad[i] = rads[i];
    }
    for (int i = 0; i < RRT_DOF; i++) {
        m->q_min[i] = qmin[i];
        m->q_max[i] = qmax[i];
    }
    for (int i = 0; i < 8; i++) m->weights[i] = w[i];

    /* Narrow-passage 3D shelf, slit baffle, and overhead gantry obstacles */
    m->obs[0] = (AABB){{-2.5f, -2.5f, -0.25f}, {2.5f, 2.5f, 0.0f}};          /* floor */
    m->obs[1] = (AABB){{ 0.45f, -0.95f, 0.36f}, {1.35f,  0.95f, 0.43f}};     /* lower shelf */
    m->obs[2] = (AABB){{ 0.45f, -0.95f, 0.96f}, {1.35f,  0.95f, 1.04f}};     /* upper shelf */
    m->obs[3] = (AABB){{ 0.45f, -0.08f, 0.43f}, {0.95f,  0.08f, 0.96f}};     /* center shelf divider */
    m->obs[4] = (AABB){{-0.95f,  0.30f, 0.00f}, {-0.38f, 1.05f, 0.72f}};     /* machine housing */
    m->obs[5] = (AABB){{-1.05f, -0.90f, 0.00f}, {-0.45f, -0.25f, 0.58f}};    /* tool rack */
    m->obs[6] = (AABB){{ 0.25f, -0.75f, 0.00f}, { 0.42f, -0.58f, 1.30f}};    /* front-right post */
    m->obs[7] = (AABB){{ 0.25f,  0.58f, 0.00f}, { 0.42f,  0.75f, 1.30f}};    /* front-left post */
    m->obs[8] = (AABB){{-0.65f, -0.25f, 1.12f}, { 0.55f,  0.25f, 1.40f}};    /* gantry bar */
}

void manip_fk_capsules(const Manipulator7 *m, const Config7 *c, Capsule out[RRT_NUM_LINKS]) {
    Vec3 cur = {0.0f, 0.0f, 0.0f};
    Vec3 nxt = {0.0f, 0.0f, m->link_len[0]};
    out[0] = (Capsule){cur, nxt, m->link_rad[0]};
    cur = nxt;

    float yaw = c->q[0];
    float pitch = c->q[1];

    for (int i = 1; i < RRT_NUM_LINKS; i++) {
        if (i == 2) { yaw += 0.45f * c->q[2]; pitch += 0.35f * c->q[2]; }
        else if (i == 3) { pitch += c->q[3]; }
        else if (i == 4) { yaw += 0.55f * c->q[4]; pitch += 0.25f * c->q[4]; }
        else if (i == 5) { pitch += c->q[5]; }
        else if (i == 6) { yaw += 0.30f * c->q[6]; pitch += 0.25f * c->q[6]; }

        float sp = sinf(pitch), cp = cosf(pitch);
        float cy = cosf(yaw), sy = sinf(yaw);
        Vec3 dir = {sp * cy, sp * sy, cp};
        nxt = v_add(cur, v_scale(dir, m->link_len[i]));
        out[i] = (Capsule){cur, nxt, m->link_rad[i]};
        cur = nxt;
    }
}

bool manip_is_valid(const Manipulator7 *m, const Config7 *c) {
    for (int i = 0; i < RRT_DOF; i++) {
        if (c->q[i] < m->q_min[i] || c->q[i] > m->q_max[i]) return false;
    }
    Capsule caps[RRT_NUM_LINKS];
    manip_fk_capsules(m, c, caps);

    for (int l = 1; l < RRT_NUM_LINKS; l++) {
        for (int o = 0; o < RRT_NUM_OBS; o++) {
            if (capsule_hits_aabb(&caps[l], &m->obs[o])) return false;
        }
    }
    for (int i = 0; i < RRT_NUM_LINKS; i++) {
        for (int j = i + 2; j < RRT_NUM_LINKS; j++) {
            float min_d = caps[i].r + caps[j].r;
            if (seg_seg_dist2(caps[i].a, caps[i].b, caps[j].a, caps[j].b) < min_d * min_d) {
                return false;
            }
        }
    }
    return true;
}

float manip_dist(const Manipulator7 *m, const Config7 *a, const Config7 *b) {
    v128_t a0 = wasm_v128_load(&a->q[0]);
    v128_t b0 = wasm_v128_load(&b->q[0]);
    v128_t w0 = wasm_v128_load(&m->weights[0]);
    v128_t d0 = wasm_f32x4_sub(a0, b0);
    v128_t acc = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(d0, d0), w0, wasm_f32x4_splat(0.0f));

    v128_t a1 = wasm_v128_load(&a->q[4]);
    v128_t b1 = wasm_v128_load(&b->q[4]);
    v128_t w1 = wasm_v128_load(&m->weights[4]);
    v128_t d1 = wasm_f32x4_sub(a1, b1);
    acc = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(d1, d1), w1, acc);

    float lanes[4];
    wasm_v128_store(lanes, acc);
    return sqrtf((lanes[0] + lanes[1]) + (lanes[2] + lanes[3]));
}

bool manip_segment_valid(const Manipulator7 *m, const Config7 *a, const Config7 *b, float res) {
    float dist = manip_dist(m, a, b);
    int steps = (int)(dist / res) + 1;
    if (steps < 2) steps = 2;
    if (steps > 40) steps = 40;

    int stride = 1;
    while (stride * 2 <= steps) stride *= 2;
    for (int s = stride; s >= 1; s >>= 1) {
        for (int k = s; k < steps; k += (s << 1)) {
            float t = (float)k / (float)steps;
            Config7 mid = {{0}};
            for (int d = 0; d < RRT_DOF; d++) {
                mid.q[d] = a->q[d] + t * (b->q[d] - a->q[d]);
            }
            if (!manip_is_valid(m, &mid)) return false;
        }
    }
    return true;
}
