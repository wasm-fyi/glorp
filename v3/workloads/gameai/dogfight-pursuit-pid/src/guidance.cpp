#include "guidance.hpp"
#include "math.h"

static inline float clampf(float x, float lo, float hi) {
    return (x < lo) ? lo : ((x > hi) ? hi : x);
}

/* Tail-called tactical guidance handlers using Wasm 3.0 tail-call (return_call) */
static GuidanceCmd guide_intercept_lead(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist);
static GuidanceCmd guide_gun_track(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist);
static GuidanceCmd guide_barrel_roll_evade(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist);
static GuidanceCmd guide_high_yoyo_recover(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist);
static GuidanceCmd guide_split_s_break(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist);

static GuidanceCmd steer_toward_world_accel(const FighterState &self, Vec3 desired_dir, float desired_g, float throttle) {
    Vec3 fwd = quat_rotate(self.orient, {1.0f, 0.0f, 0.0f});
    Vec3 desired_n = v3_norm(desired_dir);
    Vec3 local_dir = quat_inv_rotate(self.orient, desired_n);

    /* Roll so lift vector (+body Z) aligns with desired pull plane */
    float bank_err = (float)atan2((double)local_dir.y, (double)(local_dir.z + 0.05f));
    float align = v3_dot(fwd, desired_n);
    if (local_dir.z < 0.0f && fabsf(local_dir.y) < 0.25f) {
        bank_err = (local_dir.y >= 0.0f) ? 2.4f : -2.4f;
    }

    float pitch_err = (float)atan2((double)local_dir.z, (double)local_dir.x);
    float roll_rate = clampf(3.2f * bank_err, -3.8f, 3.8f);
    float pitch_rate = clampf(2.4f * pitch_err * clampf(desired_g / 4.0f, 0.4f, 1.8f), -1.8f, 1.8f);
    if (align < 0.0f && fabsf(bank_err) > 0.7f) {
        pitch_rate *= 0.35f; /* roll first before pulling hard */
    }
    float yaw_rate = clampf(1.2f * local_dir.y, -0.8f, 0.8f);
    return {roll_rate, pitch_rate, yaw_rate, throttle};
}

static GuidanceCmd guide_intercept_lead(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist) {
    (void)dt;
    Vec3 v_rel = v3_sub(target.vel, self.vel);
    Vec3 r_hat = v3_scale(r, 1.0f / (dist + 1e-4f));
    float vc = -v3_dot(v_rel, r_hat);
    if (vc < 60.0f) vc = 60.0f;

    /* 3D Augmented Proportional Navigation: a_c = N * Vc * (Omega x r_hat) + 0.5 * N * a_t */
    Vec3 omega_los = v3_scale(v3_cross(r, v_rel), 1.0f / (dist * dist + 1.0f));
    constexpr float N_PN = 3.8f;
    Vec3 pn_accel = v3_scale(v3_cross(omega_los, r_hat), N_PN * vc);
    Vec3 lead_aim = v3_add(r_hat, v3_scale(pn_accel, 0.018f));
    lead_aim = v3_add(lead_aim, v3_scale(target.accel_world, 0.008f));
    lead_aim.z += 0.14f; /* gravity compensation */

    float g_req = clampf(2.0f + v3_len(pn_accel) / 9.81f, 1.5f, 7.5f);
    float thr = (self.speed < 255.0f) ? 1.0f : 0.86f;
    return steer_toward_world_accel(self, lead_aim, g_req, thr);
}

static GuidanceCmd guide_gun_track(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist) {
    /* Lead angle compensation for 1050 m/s 20mm cannon */
    float tof = dist / 1050.0f;
    Vec3 pred = v3_add(r, v3_scale(v3_sub(target.vel, self.vel), tof));
    pred.z += 0.5f * 9.81f * tof * tof;

    Vec3 fwd = quat_rotate(self.orient, {1.0f, 0.0f, 0.0f});
    float cos_cone = v3_dot(fwd, v3_norm(pred));
    if (cos_cone > 0.985f && dist < 950.0f) {
        self.wez_time += dt;
    }

    float thr = (dist < 320.0f && self.speed > target.speed) ? 0.45f : 0.92f;
    return steer_toward_world_accel(self, pred, 6.2f, thr);
}

static GuidanceCmd guide_barrel_roll_evade(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist) {
    (void)target; (void)dt; (void)dist;
    /* Energy-conserving defensive barrel roll orthogonal to attacker LOS */
    Vec3 r_hat = v3_norm(r);
    Vec3 up = {0.0f, 0.0f, 1.0f};
    Vec3 ortho = v3_cross(r_hat, up);
    if (v3_len(ortho) < 0.1f) ortho = {1.0f, 0.0f, 0.0f};
    ortho = v3_norm(ortho);

    float phase = self.mode_timer * 3.1f;
    Vec3 corkscrew = v3_add(v3_scale(ortho, cosf(phase)), v3_scale(up, 0.65f * sinf(phase)));
    Vec3 desired = v3_add(v3_scale(r_hat, -0.35f), corkscrew);
    GuidanceCmd cmd = steer_toward_world_accel(self, desired, 5.4f, 1.0f);
    cmd.roll_rate = 2.6f; /* continuous helical roll */
    return cmd;
}

static GuidanceCmd guide_high_yoyo_recover(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist) {
    (void)target; (void)dt; (void)dist;
    /* Climb out of plane to trade excess speed for altitude & turn radius */
    Vec3 climb = v3_add(v3_scale(v3_norm(r), 0.45f), Vec3{0.0f, 0.0f, 0.85f});
    return steer_toward_world_accel(self, climb, 3.2f, 1.0f);
}

static GuidanceCmd guide_split_s_break(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist) {
    (void)target; (void)dt; (void)dist;
    Vec3 away = v3_add(v3_scale(v3_norm(r), -0.8f), Vec3{0.0f, 0.0f, -0.55f});
    return steer_toward_world_accel(self, away, 7.2f, 1.0f);
}

static GuidanceCmd dispatch_guidance(FighterState &self, const FighterState &target, float dt, Vec3 r, float dist) {
    switch (self.mode) {
        case TacticalMode::GunTrack:
            __attribute__((musttail)) return guide_gun_track(self, target, dt, r, dist);
        case TacticalMode::BarrelRollEvade:
            __attribute__((musttail)) return guide_barrel_roll_evade(self, target, dt, r, dist);
        case TacticalMode::HighYoYoRecover:
            __attribute__((musttail)) return guide_high_yoyo_recover(self, target, dt, r, dist);
        case TacticalMode::SplitSBreak:
            __attribute__((musttail)) return guide_split_s_break(self, target, dt, r, dist);
        case TacticalMode::InterceptLead:
        default:
            __attribute__((musttail)) return guide_intercept_lead(self, target, dt, r, dist);
    }
}

GuidanceCmd compute_pn_guidance(FighterState &self, const FighterState &target, float dt) {
    Vec3 r = v3_sub(target.pos, self.pos);
    float dist = v3_len(r);
    if (dist < self.min_range_seen) self.min_range_seen = dist;

    Vec3 fwd_self = quat_rotate(self.orient, {1.0f, 0.0f, 0.0f});
    Vec3 fwd_tgt = quat_rotate(target.orient, {1.0f, 0.0f, 0.0f});
    Vec3 r_hat = v3_scale(r, 1.0f / (dist + 1e-4f));

    float aspect_tgt_to_self = v3_dot(fwd_tgt, v3_scale(r_hat, -1.0f));
    float aspect_self_to_tgt = v3_dot(fwd_self, r_hat);

    self.mode_timer += dt;

    /* Tactical state transitions */
    if (aspect_tgt_to_self > 0.90f && dist < 1100.0f && aspect_self_to_tgt < 0.25f) {
        if (self.pos.z > 2400.0f && self.speed < 195.0f) {
            self.mode = TacticalMode::SplitSBreak;
        } else {
            self.mode = TacticalMode::BarrelRollEvade;
        }
    } else if (self.speed < 155.0f && self.pos.z > 900.0f) {
        self.mode = TacticalMode::HighYoYoRecover;
    } else if (dist < 1050.0f && aspect_self_to_tgt > 0.72f) {
        self.mode = TacticalMode::GunTrack;
    } else {
        self.mode = TacticalMode::InterceptLead;
    }

    return dispatch_guidance(self, target, dt, r, dist);
}
