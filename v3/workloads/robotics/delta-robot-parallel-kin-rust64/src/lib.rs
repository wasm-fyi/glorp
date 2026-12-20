#![no_std]

mod alloc_bump;
mod delta;

use core::panic::PanicInfo;
use nalgebra::Vector3;
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::delta::DeltaGeometry;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_kats(geom: &DeltaGeometry, digest: &mut [u8], off: &mut usize) -> u32 {
    let mut push_u64 = |v: u64| {
        if *off + 8 <= digest.len() {
            digest[*off..*off + 8].copy_from_slice(&v.to_le_bytes());
            *off += 8;
        }
    };

    // KAT 1: Home symmetric pose (0, 0, -0.55) -> all three motor angles identical
    let home = Vector3::new(0.0, 0.0, -0.55);
    let q_home = match geom.inverse_kinematics(home) {
        Some(q) => q,
        None => return 1,
    };
    if libm::fabs(q_home[0] - q_home[1]) > 1e-12 || libm::fabs(q_home[1] - q_home[2]) > 1e-12 {
        return 2;
    }
    let fk_home = match geom.forward_kinematics(q_home) {
        Some(p) => p,
        None => return 3,
    };
    if (fk_home - home).norm() > 1e-10 {
        return 4;
    }

    // KAT 2: Off-axis 3D pose round-trip IK -> FK exactness
    let target = Vector3::new(0.18, -0.14, -0.62);
    let q_tgt = match geom.inverse_kinematics(target) {
        Some(q) => q,
        None => return 5,
    };
    let fk_tgt = match geom.forward_kinematics(q_tgt) {
        Some(p) => p,
        None => return 6,
    };
    if (fk_tgt - target).norm() > 1e-10 {
        return 7;
    }

    // KAT 3: Out-of-reach target must return None
    let far = Vector3::new(0.75, 0.65, -0.35);
    if geom.inverse_kinematics(far).is_some() {
        return 8;
    }

    // KAT 4: Non-singular Jacobian at home
    let (det_jx, det_jq, _) = geom.jacobian_metrics(home, q_home);
    if det_jx < 1e-4 || det_jq < 1e-4 {
        return 9;
    }

    push_u64((q_home[0] * 1e6) as i64 as u64);
    push_u64((q_tgt[0] * 1e6) as i64 as u64);
    push_u64((q_tgt[1] * 1e6) as i64 as u64);
    push_u64((q_tgt[2] * 1e6) as i64 as u64);
    push_u64((det_jx * 1e6) as i64 as u64);
    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let geom = DeltaGeometry::default_industrial();
    let mut digest = [0u8; 4096];
    let mut off = 0usize;

    let kat_err = verify_kats(&geom, &mut digest, &mut off);
    if kat_err != 0 {
        return 0xDEAD_0000 | (kat_err as u64);
    }

    // 1. Volumetric workspace mask & FK round-trip verification over 13 x 13 x 9 = 1521 points
    let mut reachable_count = 0u64;
    let mut max_fk_err = 0.0f64;
    let mut min_det_jx = 1.0e9f64;
    let mut mask_bits = 0u64;

    for iz in 0..9 {
        let z = -0.40 - (iz as f64) * 0.055;
        for iy in 0..13 {
            let y = -0.36 + (iy as f64) * 0.06;
            for ix in 0..13 {
                let x = -0.36 + (ix as f64) * 0.06;
                let p = Vector3::new(x, y, z);
                if let Some(q) = geom.inverse_kinematics(p) {
                    if let Some(p_fk) = geom.forward_kinematics(q) {
                        let err = (p_fk - p).norm();
                        if err > max_fk_err {
                            max_fk_err = err;
                        }
                        let (det_jx, det_jq, _) = geom.jacobian_metrics(p, q);
                        if det_jx > 1e-5 && det_jq > 1e-5 {
                            reachable_count += 1;
                            if det_jx < min_det_jx {
                                min_det_jx = det_jx;
                            }
                            let idx = (iz * 169 + iy * 13 + ix) as u64;
                            mask_bits = mask_bits.rotate_left(1) ^ (idx * 0x9e3779b97f4a7c15);
                        }
                    }
                }
            }
        }
    }

    let mut push_u64 = |v: u64| {
        if off + 8 <= digest.len() {
            digest[off..off + 8].copy_from_slice(&v.to_le_bytes());
            off += 8;
        }
    };

    push_u64(reachable_count);
    push_u64(mask_bits);
    push_u64((max_fk_err * 1e12) as u64);
    push_u64((min_det_jx * 1e6) as u64);

    // 2. High-speed Adept pick-and-place trajectory (120 steps across 4 cycles)
    let mut prev_q = [0.0f64; 3];
    let mut max_joint_step = 0.0f64;
    for step in 0..120 {
        let u = (step as f64) / 120.0;
        let phase = u * 2.0 * core::f64::consts::PI * 2.0;
        // Smooth Lamé-like pick-and-place arch between (-0.22, -0.10, -0.72) and (+0.22, +0.10, -0.72)
        let sx = 0.22 * libm::cos(phase);
        let sy = 0.10 * libm::sin(2.0 * phase);
        let lift = libm::pow(libm::fabs(libm::sin(phase)), 1.5);
        let sz = -0.72 + 0.16 * lift;

        let p = Vector3::new(sx, sy, sz);
        if let Some(q) = geom.inverse_kinematics(p) {
            if step > 0 {
                for a in 0..3 {
                    let dq = libm::fabs(q[a] - prev_q[a]);
                    if dq > max_joint_step {
                        max_joint_step = dq;
                    }
                }
            }
            prev_q = q;
            let (det_jx, _, cond) = geom.jacobian_metrics(p, q);
            if (step & 3) == 0 {
                push_u64((q[0] * 1e5) as i64 as u64);
                push_u64((q[1] * 1e5) as i64 as u64);
                push_u64((q[2] * 1e5) as i64 as u64);
                push_u64((det_jx * 1e5) as i64 as u64);
                push_u64((cond * 1e3) as i64 as u64);
            }
        }
    }
    push_u64((max_joint_step * 1e6) as u64);

    xxh3_64(&digest[..off])
}
