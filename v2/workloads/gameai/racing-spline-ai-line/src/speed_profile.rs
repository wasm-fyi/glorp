use core::arch::wasm32::*;
use crate::optimizer::LineSolution;
use crate::track::{Track, TRACK_N};

#[allow(dead_code)]
pub struct SpeedProfile {
    pub v_corner_limit: [f32; TRACK_N],
    pub v_profile: [f32; TRACK_N],
    pub brake_zones: [u8; TRACK_N],
    pub lap_time_s: f32,
}

const GRAVITY: f32 = 9.81;
const V_TOP_SPEED: f32 = 86.0; // ~310 km/h
const AERO_DOWNFORCE_K: f32 = 0.0022; // Cl*A/(2m)
const DRAG_K: f32 = 0.00055; // Cd*A/(2m)
const MAX_DRIVE_ACCEL: f32 = 11.5;

/// Computes friction-circle cornering limits and runs forward/backward passes
/// around the closed loop to resolve exact braking and acceleration zones.
pub fn compute_speed_profile(track: &Track, line: &LineSolution) -> SpeedProfile {
    let mut v_corner = [V_TOP_SPEED; TRACK_N];
    let mut v_prof = [V_TOP_SPEED; TRACK_N];
    let mut brake_zones = [0u8; TRACK_N];

    // 1. Steady-state cornering limit with aerodynamic downforce:
    //    v^2 * |k| = mu * (g + k_aero * v^2)  =>  v^2 = (mu * g) / (|k| - mu * k_aero)
    //    Use SIMD128 f32x4 to evaluate curvature limits in batches of 4 stations.
    let mut mu_arr = [0.0f32; TRACK_N];
    for i in 0..TRACK_N {
        mu_arr[i] = track.samples[i].grip_mu;
    }

    let v_grav = f32x4_splat(GRAVITY);
    let v_aero = f32x4_splat(AERO_DOWNFORCE_K);
    let v_top = f32x4_splat(V_TOP_SPEED);
    let v_eps = f32x4_splat(1e-5);

    let mut i = 0;
    while i < TRACK_N {
        unsafe {
            let vk = f32x4_abs(v128_load(line.curvature.as_ptr().add(i) as *const v128));
            let vmu = v128_load(mu_arr.as_ptr().add(i) as *const v128);
            let denom = f32x4_max(f32x4_sub(vk, f32x4_mul(vmu, v_aero)), v_eps);
            let v2 = f32x4_div(f32x4_mul(vmu, v_grav), denom);
            let vlim = f32x4_min(f32x4_sqrt(v2), v_top);
            v128_store(v_corner.as_mut_ptr().add(i) as *mut v128, vlim);
            v128_store(v_prof.as_mut_ptr().add(i) as *mut v128, vlim);
        }
        i += 4;
    }

    // 2. Two full cyclic passes of forward-acceleration & backward-braking integration
    //    respecting the combined longitudinal/lateral friction ellipse.
    for _pass in 0..2 {
        // Forward acceleration pass
        for idx in 0..TRACK_N {
            let next = (idx + 1) % TRACK_N;
            let v = v_prof[idx];
            let ds = line.ds[idx];
            let mu = track.samples[idx].grip_mu;
            let k = line.curvature[idx].abs();

            let a_max = mu * (GRAVITY + AERO_DOWNFORCE_K * v * v);
            let a_lat = (v * v * k).min(a_max * 0.99);
            let a_long_avail = libm::sqrtf((a_max * a_max - a_lat * a_lat).max(0.0));
            let power_limit = (MAX_DRIVE_ACCEL * (1.0 - 0.35 * (v / V_TOP_SPEED))).max(1.5);
            let a_drive = a_long_avail.min(power_limit) - DRAG_K * v * v;

            let v_next_sq = (v * v + 2.0 * a_drive * ds).max(4.0);
            let v_next = libm::sqrtf(v_next_sq).min(v_corner[next]);
            if v_next < v_prof[next] {
                v_prof[next] = v_next;
            }
        }

        // Backward braking pass
        for rev in 0..TRACK_N {
            let idx = TRACK_N - 1 - rev;
            let next = (idx + 1) % TRACK_N;
            let v_next = v_prof[next];
            let ds = line.ds[idx];
            let mu = track.samples[idx].grip_mu;
            let k = line.curvature[idx].abs();

            let a_max = mu * (GRAVITY + AERO_DOWNFORCE_K * v_next * v_next);
            let a_lat = (v_next * v_next * k).min(a_max * 0.99);
            let a_brake = libm::sqrtf((a_max * a_max - a_lat * a_lat).max(0.0)) + DRAG_K * v_next * v_next;

            let v_lim = libm::sqrtf(v_next * v_next + 2.0 * a_brake * ds);
            if v_lim < v_prof[idx] {
                v_prof[idx] = v_lim;
                brake_zones[idx] = 1;
            }
        }
    }

    let mut lap_time_s = 0.0f32;
    for idx in 0..TRACK_N {
        let next = (idx + 1) % TRACK_N;
        let v_avg = 0.5 * (v_prof[idx] + v_prof[next]).max(1.0);
        lap_time_s += line.ds[idx] / v_avg;
    }

    SpeedProfile {
        v_corner_limit: v_corner,
        v_profile: v_prof,
        brake_zones,
        lap_time_s,
    }
}
