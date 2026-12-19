#![no_std]
extern crate alloc;

mod arena;
mod kabsch;
mod svd3;

use core::panic::PanicInfo;
use glam::{Quat, Vec3};

use crate::arena::reset_arena;
use crate::kabsch::{generate_point_cloud, kabsch_umeyama_align, transform_cloud};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_arena();

    struct Scenario {
        n: usize,
        kind: u32,
        yaw: f32,
        pitch: f32,
        roll: f32,
        scale: f32,
        trans: [f32; 3],
        noise: f32,
        est_scale: bool,
        seed: u64,
    }

    let scenarios = [
        Scenario {
            n: 420,
            kind: 0,
            yaw: 1.12,
            pitch: -0.64,
            roll: 0.48,
            scale: 1.0,
            trans: [3.2, -1.8, 2.5],
            noise: 0.015,
            est_scale: false,
            seed: 0x1111222233334444,
        },
        Scenario {
            n: 500,
            kind: 1,
            yaw: -2.05,
            pitch: 0.85,
            roll: -1.15,
            scale: 2.35,
            trans: [-4.5, 2.7, -1.9],
            noise: 0.025,
            est_scale: true,
            seed: 0x5555666677778888,
        },
        Scenario {
            n: 400,
            kind: 2,
            yaw: 0.72,
            pitch: 0.91,
            roll: -0.53,
            scale: 1.65,
            trans: [1.4, 3.1, -2.2],
            noise: 0.012,
            est_scale: true,
            seed: 0x9999AAAABBBBCCCC,
        },
        Scenario {
            n: 360,
            kind: 0,
            yaw: -0.45,
            pitch: 1.21,
            roll: 2.10,
            scale: 1.0,
            trans: [-2.1, -3.4, 4.0],
            noise: 0.030,
            est_scale: false,
            seed: 0xDDDDEEEEFFFF0001,
        },
    ];

    let mut hash = 14695981039346656037u64;

    for (idx, sc) in scenarios.iter().enumerate() {
        let src = generate_point_cloud(sc.n, sc.kind, sc.seed);
        let rot = Quat::from_euler(glam::EulerRot::YXZ, sc.yaw, sc.pitch, sc.roll);
        let dst = transform_cloud(
            &src,
            rot,
            sc.scale,
            Vec3::new(sc.trans[0], sc.trans[1], sc.trans[2]),
            sc.noise,
            sc.seed ^ (idx as u64).wrapping_mul(0x9E3779B97F4A7C15),
        );

        let res = kabsch_umeyama_align(&src, &dst, sc.est_scale);
        if res.svd_recon_err > 1e-6 || res.ortho_err > 1e-6 || libm::fabs(res.det_r - 1.0) > 1e-5 {
            return 0xDEAD0001;
        }
        if res.rmsd_after > 0.05 * res.rmsd_before {
            return 0xDEAD0002;
        }

        hash = fnv1a64(hash, res.quantized_hash);
        hash = fnv1a64(hash, libm::round(res.scale * 10000.0) as i64 as u64);
        hash = fnv1a64(hash, libm::round(res.rmsd_after * 10000.0) as i64 as u64);
        for c in 0..3 {
            let col = res.rotation.col(c);
            hash = fnv1a64(hash, libm::round((col.x as f64) * 10000.0) as i64 as u64);
            hash = fnv1a64(hash, libm::round((col.y as f64) * 10000.0) as i64 as u64);
            hash = fnv1a64(hash, libm::round((col.z as f64) * 10000.0) as i64 as u64);
        }
        hash = fnv1a64(hash, libm::round((res.translation.x as f64) * 10000.0) as i64 as u64);
        hash = fnv1a64(hash, libm::round((res.translation.y as f64) * 10000.0) as i64 as u64);
        hash = fnv1a64(hash, libm::round((res.translation.z as f64) * 10000.0) as i64 as u64);
    }

    hash
}
