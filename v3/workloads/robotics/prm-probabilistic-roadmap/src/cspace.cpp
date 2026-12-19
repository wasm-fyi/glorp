#include "cspace.hpp"

extern "C" __attribute__((used)) float fminf(float a, float b) {
    v128_t va = wasm_f32x4_splat(a);
    v128_t vb = wasm_f32x4_splat(b);
    return wasm_f32x4_extract_lane(wasm_f32x4_min(va, vb), 0);
}

extern "C" __attribute__((used)) float fmaxf(float a, float b) {
    v128_t va = wasm_f32x4_splat(a);
    v128_t vb = wasm_f32x4_splat(b);
    return wasm_f32x4_extract_lane(wasm_f32x4_max(va, vb), 0);
}

namespace prm {

static inline Vec3 v_add(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v_sub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v_scale(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
static inline float v_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline float clampf(float x, float lo, float hi) {
    if (x < lo) x = lo;
    if (x > hi) x = hi;
    return x;
}

static float dist2_point_aabb(Vec3 p, const AABB &b) {
    float dx = 0.0f, dy = 0.0f, dz = 0.0f;
    if (p.x < b.lo.x) dx = b.lo.x - p.x; else if (p.x > b.hi.x) dx = p.x - b.hi.x;
    if (p.y < b.lo.y) dy = b.lo.y - p.y; else if (p.y > b.hi.y) dy = p.y - b.hi.y;
    if (p.z < b.lo.z) dz = b.lo.z - p.z; else if (p.z > b.hi.z) dz = p.z - b.hi.z;
    return dx * dx + dy * dy + dz * dz;
}

static bool capsule_intersects_aabb(const Capsule &c, const AABB &box) {
    /* Sample 5 points along capsule segment against expanded AABB (exact enough + fast) */
    float r2 = c.r * c.r;
    Vec3 d = v_sub(c.b, c.a);
    for (int k = 0; k <= 4; k++) {
        float t = (float)k * 0.25f;
        Vec3 p = v_add(c.a, v_scale(d, t));
        if (dist2_point_aabb(p, box) <= r2) return true;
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
        t = clampf(f / e, 0.0f, 1.0f);
    } else {
        float c = v_dot(d1, r);
        if (e <= 1e-8f) {
            s = clampf(-c / a, 0.0f, 1.0f);
        } else {
            float b = v_dot(d1, d2);
            float denom = a * e - b * b;
            s = (denom != 0.0f) ? clampf((b * f - c * e) / denom, 0.0f, 1.0f) : 0.0f;
            t = (b * s + f) / e;
            if (t < 0.0f) { t = 0.0f; s = clampf(-c / a, 0.0f, 1.0f); }
            else if (t > 1.0f) { t = 1.0f; s = clampf((b - c) / a, 0.0f, 1.0f); }
        }
    }
    Vec3 c1 = v_add(p1, v_scale(d1, s));
    Vec3 c2 = v_add(p2, v_scale(d2, t));
    Vec3 diff = v_sub(c1, c2);
    return v_dot(diff, diff);
}

void init_industrial_cell(RobotCell &cell) {
    cell.link_len[0] = 0.38f; cell.link_rad[0] = 0.11f;
    cell.link_len[1] = 0.56f; cell.link_rad[1] = 0.08f;
    cell.link_len[2] = 0.48f; cell.link_rad[2] = 0.065f;
    cell.link_len[3] = 0.24f; cell.link_rad[3] = 0.055f;
    cell.link_len[4] = 0.18f; cell.link_rad[4] = 0.045f;
    cell.link_len[5] = 0.14f; cell.link_rad[5] = 0.035f;

    cell.q_min[0] = -2.8f; cell.q_max[0] = 2.8f;
    cell.q_min[1] = -1.35f; cell.q_max[1] = 1.45f;
    cell.q_min[2] = -2.1f; cell.q_max[2] = 2.1f;
    cell.q_min[3] = -2.4f; cell.q_max[3] = 2.4f;
    cell.q_min[4] = -2.2f; cell.q_max[4] = 2.2f;
    cell.q_min[5] = -3.0f; cell.q_max[5] = 3.0f;

    cell.joint_w[0] = 1.8f; cell.joint_w[1] = 1.6f; cell.joint_w[2] = 1.3f;
    cell.joint_w[3] = 0.9f; cell.joint_w[4] = 0.7f; cell.joint_w[5] = 0.4f;
    cell.joint_w[6] = 0.0f; cell.joint_w[7] = 0.0f;

    /* Industrial workcell obstacles: floor, conveyor, fixture pillar, partition, gantry, bin */
    cell.obstacles[0] = {{-2.0f, -2.0f, -0.30f}, {2.0f, 2.0f, 0.0f}};          /* floor */
    cell.obstacles[1] = {{0.55f, -0.90f, 0.0f}, {1.25f, 0.90f, 0.42f}};        /* conveyor table */
    cell.obstacles[2] = {{-0.95f, 0.35f, 0.0f}, {-0.38f, 1.05f, 0.65f}};       /* CNC fixture */
    cell.obstacles[3] = {{0.28f, 0.25f, 0.0f}, {0.50f, 0.47f, 1.25f}};         /* safety pillar */
    cell.obstacles[4] = {{-0.50f, -1.10f, 0.0f}, {0.20f, -0.55f, 0.72f}};      /* parts bin */
    cell.obstacles[5] = {{-1.20f, -0.45f, 1.05f}, {1.20f, -0.25f, 1.35f}};     /* overhead gantry */
    cell.obstacles[6] = {{0.40f, -0.10f, 0.42f}, {0.62f, 0.12f, 0.88f}};       /* divider post */
    cell.obstacles[7] = {{-0.52f, 0.15f, 0.65f}, {-0.26f, 0.45f, 1.10f}};      /* upper clamp */
}

void compute_link_capsules(const RobotCell &cell, const Config &cfg, Capsule out_caps[NUM_LINKS]) {
    /* Base pedestal along +Z */
    float c0 = cosf(cfg.q[0]), s0 = sinf(cfg.q[0]);
    Vec3 p0{0.0f, 0.0f, 0.0f};
    Vec3 p1{0.0f, 0.0f, cell.link_len[0]};
    out_caps[0] = {p0, p1, cell.link_rad[0]};

    /* Planar arm chain rotated by base yaw q[0] plus wrist yaw/roll perturbations */
    float pitch = cfg.q[1];
    Vec3 cur = p1;
    float yaw = cfg.q[0];

    for (int i = 1; i < NUM_LINKS; i++) {
        if (i == 2) pitch += cfg.q[2];
        else if (i == 3) { pitch += cfg.q[3]; yaw += 0.25f * cfg.q[4]; }
        else if (i == 4) { pitch += 0.5f * cfg.q[4]; yaw += 0.45f * cfg.q[5]; }
        else if (i == 5) { pitch += 0.3f * cfg.q[5]; }

        float sp = sinf(pitch), cp = cosf(pitch);
        float cy = cosf(yaw), sy = sinf(yaw);
        Vec3 dir{sp * cy, sp * sy, cp};
        Vec3 nxt = v_add(cur, v_scale(dir, cell.link_len[i]));
        out_caps[i] = {cur, nxt, cell.link_rad[i]};
        cur = nxt;
    }
    (void)c0;
    (void)s0;
}

bool is_config_valid(const RobotCell &cell, const Config &cfg) {
    for (int i = 0; i < DOF; i++) {
        if (cfg.q[i] < cell.q_min[i] || cfg.q[i] > cell.q_max[i]) return false;
    }
    Capsule caps[NUM_LINKS];
    compute_link_capsules(cell, cfg, caps);

    /* Link 0 sits on base pedestal, check links 1..5 against all obstacles */
    for (int l = 1; l < NUM_LINKS; l++) {
        for (int o = 0; o < NUM_OBSTACLES; o++) {
            if (capsule_intersects_aabb(caps[l], cell.obstacles[o])) {
                return false;
            }
        }
    }
    /* Non-adjacent self-collision checks */
    for (int i = 0; i < NUM_LINKS; i++) {
        for (int j = i + 2; j < NUM_LINKS; j++) {
            float min_d = caps[i].r + caps[j].r;
            if (seg_seg_dist2(caps[i].a, caps[i].b, caps[j].a, caps[j].b) < min_d * min_d) {
                return false;
            }
        }
    }
    return true;
}

float config_distance(const RobotCell &cell, const Config &a, const Config &b) {
    v128_t a0 = wasm_v128_load(&a.q[0]);
    v128_t b0 = wasm_v128_load(&b.q[0]);
    v128_t w0 = wasm_v128_load(&cell.joint_w[0]);
    v128_t d0 = wasm_f32x4_sub(a0, b0);
    v128_t acc = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(d0, d0), w0, wasm_f32x4_splat(0.0f));

    v128_t a1 = wasm_v128_load(&a.q[4]);
    v128_t b1 = wasm_v128_load(&b.q[4]);
    v128_t w1 = wasm_v128_load(&cell.joint_w[4]);
    v128_t d1 = wasm_f32x4_sub(a1, b1);
    acc = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(d1, d1), w1, acc);

    float lanes[4];
    wasm_v128_store(lanes, acc);
    return sqrtf((lanes[0] + lanes[1]) + (lanes[2] + lanes[3]));
}

bool is_edge_valid(const RobotCell &cell, const Config &a, const Config &b, float step_res) {
    float dist = config_distance(cell, a, b);
    int steps = (int)(dist / step_res) + 1;
    if (steps < 2) steps = 2;
    if (steps > 48) steps = 48;

    /* Hierarchical binary midpoint order for fast early collision rejection */
    int stride = 1;
    while (stride * 2 <= steps) stride *= 2;
    for (int s = stride; s >= 1; s >>= 1) {
        for (int k = s; k < steps; k += (s << 1)) {
            float t = (float)k / (float)steps;
            Config mid{};
            for (int d = 0; d < DOF; d++) {
                mid.q[d] = a.q[d] + t * (b.q[d] - a.q[d]);
            }
            if (!is_config_valid(cell, mid)) return false;
        }
    }
    return true;
}

static float halton_seq(int32_t index, int32_t base) {
    float f = 1.0f;
    float r = 0.0f;
    int32_t i = index;
    while (i > 0) {
        f /= (float)base;
        r += f * (float)(i % base);
        i /= base;
    }
    return r;
}

void halton_config(const RobotCell &cell, int32_t index, Config &out) {
    static constexpr int32_t kPrimes[DOF] = {2, 3, 5, 7, 11, 13};
    for (int d = 0; d < DOF; d++) {
        float u = halton_seq(index + 1, kPrimes[d]);
        out.q[d] = cell.q_min[d] + u * (cell.q_max[d] - cell.q_min[d]);
    }
    out.q[6] = 0.0f;
    out.q[7] = 0.0f;
}

} // namespace prm
