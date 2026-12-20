#![no_std]

mod ekf;

use core::panic::PanicInfo;
use ekf::{wrap_angle, DriveKind, SlipKalman, Vec3, Vec4};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline(always)]
fn unit_normal_approx(state: &mut u64) -> f64 {
    let mut sum = 0.0;
    for _ in 0..4 {
        let r = splitmix64(state);
        sum += ((r >> 11) as f64) * (1.0 / 9007199254740992.0) - 0.5;
    }
    sum * 1.7320508
}

#[inline(always)]
fn qf64(v: f64, scale: f64) -> i64 {
    let c = v.clamp(-1e6, 1e6) * scale;
    (if c >= 0.0 { c + 0.5 } else { c - 0.5 }) as i64
}

fn hash_state(hasher: &mut Xxh64, ekf: &SlipKalman) {
    let rec = [
        qf64(ekf.x[0], 65536.0),
        qf64(ekf.x[1], 65536.0),
        qf64(ekf.x[2], 65536.0),
        qf64(ekf.x[3], 65536.0),
        qf64(ekf.p.trace(), 65536.0),
    ];
    for val in rec {
        hasher.update(&val.to_le_bytes());
    }
}

fn run_differential_course(hasher: &mut Xxh64, rng: &mut u64) -> Result<(), u64> {
    const DT: f64 = 0.02;
    const STEPS: usize = 600;
    const TRACK: f64 = 0.52;
    const MPT: f64 = 0.00045;

    let mut true_x = 0.0;
    let mut true_y = 0.0;
    let mut true_th = 0.0;
    let mut raw_x = 0.0;
    let mut raw_y = 0.0;
    let mut raw_th = 0.0;

    let mut ekf = SlipKalman::new(
        Vec4::new(0.0, 0.0, 0.0, 1.0),
        DriveKind::Differential {
            track_width: TRACK,
            meters_per_tick: MPT,
        },
    );

    let mut err_ekf_sq = 0.0;
    let mut err_raw_sq = 0.0;

    for k in 0..STEPS {
        let t = (k as f64) * DT;
        let v_true = 1.15 + 0.25 * libm::sin(0.5 * t);
        let w_true = 0.42 * libm::cos(0.35 * t);

        let ds_true = v_true * DT;
        let dth_true = w_true * DT;
        let th_mid = true_th + 0.5 * dth_true;
        true_x += ds_true * libm::cos(th_mid);
        true_y += ds_true * libm::sin(th_mid);
        true_th = wrap_angle(true_th + dth_true);

        // Simulated wet-floor wheel spin / traction loss in two patches
        let in_slip = (k >= 140 && k <= 210) || (k >= 380 && k <= 440);
        let slip_factor = if in_slip { 1.48 } else { 1.0 };
        let yaw_spin = if in_slip { 0.85 } else { 0.0 };

        let dl_m = (ds_true - 0.5 * TRACK * dth_true) * slip_factor;
        let dr_m = (ds_true + 0.5 * TRACK * (dth_true + yaw_spin * DT)) * slip_factor;

        let tick_l = libm::round(dl_m / MPT) as i32;
        let tick_r = libm::round(dr_m / MPT) as i32;

        // Naive encoder-only dead-reckoning
        let raw_dl = (tick_l as f64) * MPT;
        let raw_dr = (tick_r as f64) * MPT;
        let raw_ds = 0.5 * (raw_dl + raw_dr);
        let raw_dth = (raw_dr - raw_dl) / TRACK;
        raw_x += raw_ds * libm::cos(raw_th + 0.5 * raw_dth);
        raw_y += raw_ds * libm::sin(raw_th + 0.5 * raw_dth);
        raw_th = wrap_angle(raw_th + raw_dth);

        let gyro_meas = w_true + 0.002 * unit_normal_approx(rng);
        ekf.predict_step(tick_l, tick_r, 0.0, gyro_meas, DT);

        // Periodic optical/IMU ground-speed & fiducial pose updates
        if k % 10 == 0 {
            ekf.update_speed_scale(ds_true + 0.001 * unit_normal_approx(rng), raw_ds, 2.5e-5);
        }
        if k % 25 == 0 {
            let z = Vec3::new(
                true_x + 0.015 * unit_normal_approx(rng),
                true_y + 0.015 * unit_normal_approx(rng),
                wrap_angle(true_th + 0.005 * unit_normal_approx(rng)),
            );
            if !ekf.update_pose_fix(z, Vec3::new(4e-4, 4e-4, 1e-4)) {
                return Err(0xDEAD_0001_0000_0000 | (k as u64));
            }
        }

        let ex = ekf.x[0] - true_x;
        let ey = ekf.x[1] - true_y;
        err_ekf_sq += ex * ex + ey * ey;

        let rx = raw_x - true_x;
        let ry = raw_y - true_y;
        err_raw_sq += rx * rx + ry * ry;

        if k % 4 == 0 {
            hash_state(hasher, &ekf);
        }
    }

    let rmse_ekf = libm::sqrt(err_ekf_sq / (STEPS as f64));
    let rmse_raw = libm::sqrt(err_raw_sq / (STEPS as f64));
    if rmse_ekf > 0.12 || rmse_ekf >= rmse_raw * 0.35 || ekf.slip_events < 40 {
        return Err(0xDEAD_0002_0000_0000);
    }
    Ok(())
}

fn run_ackermann_course(hasher: &mut Xxh64, rng: &mut u64) -> Result<(), u64> {
    const DT: f64 = 0.02;
    const STEPS: usize = 500;
    const WHEELBASE: f64 = 1.65;
    const TRACK: f64 = 1.15;
    const MPT: f64 = 0.0006;

    let mut true_x = 1.0;
    let mut true_y = -0.5;
    let mut true_th = 0.3;

    let mut ekf = SlipKalman::new(
        Vec4::new(true_x, true_y, true_th, 1.0),
        DriveKind::Ackermann {
            wheelbase: WHEELBASE,
            track_width: TRACK,
            meters_per_tick: MPT,
        },
    );

    let mut err_sq = 0.0;

    for k in 0..STEPS {
        let t = (k as f64) * DT;
        let v_true = 2.4 + 0.4 * libm::sin(0.6 * t);
        let steer = 0.28 * libm::sin(0.45 * t);
        let w_true = v_true * libm::tan(steer) / WHEELBASE;

        let ds_true = v_true * DT;
        let dth_true = w_true * DT;
        true_x += ds_true * libm::cos(true_th + 0.5 * dth_true);
        true_y += ds_true * libm::sin(true_th + 0.5 * dth_true);
        true_th = wrap_angle(true_th + dth_true);

        // Gravel slip reduces wheel travel efficiency (or spins wheel under acceleration)
        let gravel_patch = k >= 200 && k <= 290;
        let ds_enc_ideal = if gravel_patch { ds_true * 1.35 } else { ds_true };
        let tick_l = libm::round(ds_enc_ideal / MPT) as i32;
        let tick_r = libm::round(ds_enc_ideal / MPT) as i32;
        let raw_ds = 0.5 * ((tick_l + tick_r) as f64) * MPT;

        let gyro_meas = w_true + 0.0025 * unit_normal_approx(rng);
        let steer_meas = steer + (if gravel_patch { 0.14 } else { 0.002 });
        ekf.predict_step(tick_l, tick_r, steer_meas, gyro_meas, DT);

        if k % 10 == 0 {
            ekf.update_speed_scale(ds_true + 0.0015 * unit_normal_approx(rng), raw_ds, 3.0e-5);
        }
        if k % 20 == 0 {
            let z = Vec3::new(
                true_x + 0.02 * unit_normal_approx(rng),
                true_y + 0.02 * unit_normal_approx(rng),
                wrap_angle(true_th + 0.005 * unit_normal_approx(rng)),
            );
            if !ekf.update_pose_fix(z, Vec3::new(5e-4, 5e-4, 1e-4)) {
                return Err(0xDEAD_0003_0000_0000 | (k as u64));
            }
        }

        let ex = ekf.x[0] - true_x;
        let ey = ekf.x[1] - true_y;
        err_sq += ex * ex + ey * ey;

        if k % 4 == 0 {
            hash_state(hasher, &ekf);
        }
    }

    let rmse = libm::sqrt(err_sq / (STEPS as f64));
    if rmse > 0.15 || ekf.p.trace() <= 0.0 {
        return Err(0xDEAD_0004_0000_0000);
    }
    Ok(())
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut hasher = Xxh64::new(0x5748_4545_4C4B_4634);
    let mut rng = 0x9E37_79B9_7F4A_7C15u64;

    if let Err(code) = run_differential_course(&mut hasher, &mut rng) {
        return code;
    }
    if let Err(code) = run_ackermann_course(&mut hasher, &mut rng) {
        return code;
    }

    hasher.digest()
}
