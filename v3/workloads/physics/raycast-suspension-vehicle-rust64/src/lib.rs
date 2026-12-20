#![no_std]

mod pacejka;
mod terrain;
mod vehicle;

use core::panic::PanicInfo;
use libm::{fabs, sin, sqrt};
use nalgebra::Vector3;
use xxhash_rust::xxh64::Xxh64;

use crate::pacejka::{eval_combined_tire, PacejkaParams};
use crate::vehicle::Vehicle;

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
fn hash_f64(h: &mut Xxh64, val: f64, scale: f64) {
    let mut s = val * scale;
    if s > 9.0e15 { s = 9.0e15; }
    if s < -9.0e15 { s = -9.0e15; }
    let q = (if s >= 0.0 { s + 0.5 } else { s - 0.5 }) as i64;
    h.update(&q.to_le_bytes());
}

fn verify_suspension_and_pacejka() -> bool {
    // 1. Verify combined Pacejka friction-circle constraint across slip sweep
    let p = PacejkaParams::sport_tire();
    let fz = 3600.0;
    let mu = 0.92;
    let f_cap = fz * mu * 1.15 * 1.25 + 1e-5;
    for k in -10..=10 {
        for a in -8..=8 {
            let (fx, fy) = eval_combined_tire(&p, fz, (k as f64) * 0.04, (a as f64) * 0.035, mu);
            if sqrt(fx * fx + fy * fy) > f_cap {
                return false;
            }
        }
    }

    // 2. Verify static suspension equilibrium sag on flat ground (sum(Fz) ~ m*g)
    let mut v = Vehicle::new_sedan(Vector3::new(-40.0, 0.44, 0.0));
    let dt = 1.0 / 200.0;
    for _ in 0..400 {
        v.step(dt, 0.0, 1.0, 0.0);
    }
    let total_fz: f64 = v.wheels.iter().map(|w| w.fz).sum();
    let weight = v.mass * 9.80665;
    if fabs(total_fz - weight) / weight > 0.015 {
        return false;
    }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_suspension_and_pacejka() {
        return 0xDEAD000600000001u64;
    }

    let mut car = Vehicle::new_sedan(Vector3::new(0.0, 0.45, 0.0));
    let mut hasher = Xxh64::new(0xC6A4A7935BD1E995);

    let dt = 1.0 / 200.0; // 200 Hz physics substeps for 10 seconds
    let steps = 2000usize;

    for step in 0..steps {
        let t = (step as f64) * dt;
        let (throttle, brake, steer) = if t < 3.0 {
            // Hard launch across speed-bump strip
            (0.92, 0.0, 0.04 * sin(2.5 * t))
        } else if t < 6.2 {
            // Split-mu slalom + entry into banked curve
            (0.70, 0.0, 0.24 * sin(2.1 * (t - 3.0)))
        } else if t < 8.4 {
            // Sustained high-speed cornering on banked surface
            (0.62, 0.0, 0.19)
        } else {
            // Threshold braking to stop
            (0.0, 0.85, -0.05)
        };

        car.step(dt, throttle, brake, steer);

        if (step % 10) == 0 {
            hash_f64(&mut hasher, car.pos.x, 1e4);
            hash_f64(&mut hasher, car.pos.y, 1e4);
            hash_f64(&mut hasher, car.pos.z, 1e4);
            hash_f64(&mut hasher, car.vel.x, 1e4);
            hash_f64(&mut hasher, car.vel.z, 1e4);
            hash_f64(&mut hasher, car.rot.coords.x, 1e5);
            hash_f64(&mut hasher, car.rot.coords.z, 1e5);

            for w in &car.wheels {
                hash_f64(&mut hasher, w.compression, 1e5);
                hash_f64(&mut hasher, w.fz, 1e2);
                hash_f64(&mut hasher, w.fx, 1e2);
                hash_f64(&mut hasher, w.fy, 1e2);
                hash_f64(&mut hasher, w.slip_ratio, 1e5);
                hash_f64(&mut hasher, w.slip_angle, 1e5);
            }
        }
    }

    hasher.digest()
}
