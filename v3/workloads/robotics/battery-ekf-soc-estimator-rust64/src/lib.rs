#![no_std]

mod battery_model;
mod ekf;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::ekf::{BatteryEkf, TruthPlant};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn hash_f64(acc: &mut [u8; 32], idx: usize, val: f64) {
    let q = (val * 1_048_576.0) as i64;
    let bytes = q.to_le_bytes();
    let off = (idx & 3) * 8;
    acc[off..off + 8].copy_from_slice(&bytes);
}

fn verify_golden() -> bool {
    // 1. Wrong initial SoC (0.45 vs true 0.78) converges under zero-current observation
    let mut plant = TruthPlant::new(0.78);
    let mut ekf = BatteryEkf::new(0.45, 0.35);
    for _ in 0..120 {
        let v_true = plant.step(0.0, 25.0, 1.0);
        ekf.step(0.0, 25.0, 1.0, v_true);
    }
    if libm::fabs(ekf.x[0] - plant.soc) > 0.01 {
        return false;
    }

    // 2. Pulsed 10A discharge builds RC polarization, then rest relaxes V_rc1 toward 0
    let mut p2 = TruthPlant::new(0.85);
    for _ in 0..30 {
        p2.step(10.0, 25.0, 1.0);
    }
    let v1_loaded = p2.v1;
    if v1_loaded <= 0.05 {
        return false;
    }
    for _ in 0..40 {
        p2.step(0.0, 25.0, 1.0);
    }
    if p2.v1 >= v1_loaded * 0.15 {
        return false;
    }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_golden() {
        trap();
    }

    let mut h: u64 = 14695981039346656037;
    let mut rng: u64 = 0x3b8c9d42e7a10655;

    // 3 robotic mission profiles: (true_init_soc, ekf_init_soc, temp_c, base_current)
    let profiles: [(f64, f64, f64, f64); 3] = [
        (0.92, 0.72, 24.0, 4.5),  // Warehouse AGV pulsed stop-and-go
        (0.84, 0.96, 12.0, 7.2),  // Cold-weather legged robot stair climbs
        (0.76, 0.58, 34.0, 9.8),  // Warm UAV climb/hover/regen descent
    ];

    for (p_idx, &(true_soc0, est_soc0, base_temp, base_curr)) in profiles.iter().enumerate() {
        let mut plant = TruthPlant::new(true_soc0);
        let mut ekf = BatteryEkf::new(est_soc0, 0.25);
        let mut buf = [0u8; 32];

        for t in 0..1500usize {
            // Pulsed robotic motor current profile (cruise + burst + regen braking + idle)
            let phase = t % 60;
            let current = if phase < 12 {
                base_curr * 2.2 // acceleration / climb surge
            } else if phase < 36 {
                base_curr // steady cruise
            } else if phase < 44 {
                -base_curr * 0.65 // regenerative braking
            } else {
                0.35 // standby hotel load
            };
            let temp = base_temp + 2.5 * libm::sin((t as f64) * 0.01 + (p_idx as f64));

            let v_true = plant.step(current, temp, 1.0);

            // Deterministic zero-mean measurement noise (~ +/- 6 mV)
            let noise_u = ((splitmix64(&mut rng) & 0xFFFF) as i64) - 32768;
            let v_meas = v_true + (noise_u as f64) * 1.8e-7;

            let (v_pred, innov) = ekf.step(current, temp, 1.0, v_meas);

            if (t & 7) == 0 {
                hash_f64(&mut buf, 0, ekf.x[0]);
                hash_f64(&mut buf, 1, ekf.x[1] + ekf.x[2]);
                hash_f64(&mut buf, 2, v_pred);
                hash_f64(&mut buf, 3, innov + ekf.p.trace());
                h ^= xxh3_64(&buf);
                h = h.wrapping_mul(0x100000001b3);
            }
        }

        // Verify EKF converged closely onto true SoC
        if libm::fabs(ekf.x[0] - plant.soc) > 0.025 {
            trap();
        }
    }

    h
}
