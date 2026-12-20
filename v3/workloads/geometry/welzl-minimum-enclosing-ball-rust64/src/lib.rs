#![no_std]

extern crate alloc;

mod alloc_bump;
mod welzl;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::welzl::{minimum_enclosing_ball, Sphere, Vec3};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn rand_f64_signed(rng: &mut ChaCha8Rng) -> f64 {
    let u = rng.next_u64() >> 11;
    (u as f64) * (1.0 / 4503599627370496.0) - 1.0
}

fn verify_kats(rng: &mut ChaCha8Rng) -> bool {
    // KAT 1: Axis-aligned unit cube [-1, 1]^3 + interior points -> center (0,0,0), r = sqrt(3)
    let mut cube = Vec::new();
    for sx in [-1.0, 1.0] {
        for sy in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                cube.push(Vec3::new(sx, sy, sz));
            }
        }
    }
    for _ in 0..20 {
        cube.push(Vec3::new(
            rand_f64_signed(rng) * 0.5,
            rand_f64_signed(rng) * 0.5,
            rand_f64_signed(rng) * 0.5,
        ));
    }
    let (s1, _) = minimum_enclosing_ball(&mut cube, rng);
    if s1.center.norm2() > 1e-12 || (s1.r2 - 3.0).abs() > 1e-9 {
        return false;
    }
    if !cube.iter().all(|&p| s1.contains(p)) {
        return false;
    }

    // KAT 2: Regular tetrahedron vertices on unit sphere centered at (2, -3, 5)
    let offset = Vec3::new(2.0, -3.0, 5.0);
    let inv_s3 = 1.0 / libm::sqrt(3.0);
    let mut tet = [
        offset.add(Vec3::new(inv_s3, inv_s3, inv_s3)),
        offset.add(Vec3::new(inv_s3, -inv_s3, -inv_s3)),
        offset.add(Vec3::new(-inv_s3, inv_s3, -inv_s3)),
        offset.add(Vec3::new(-inv_s3, -inv_s3, inv_s3)),
    ];
    let (s2, sup2) = minimum_enclosing_ball(&mut tet, rng);
    if sup2 != 4 || s2.center.sub(offset).norm2() > 1e-12 || (s2.r2 - 1.0).abs() > 1e-9 {
        return false;
    }

    // KAT 3: Collinear points [-5..11] on diagonal -> midpoint (3, 3, 3)
    let mut line = Vec::new();
    for k in -5..=11 {
        let t = k as f64;
        line.push(Vec3::new(t, t, t));
    }
    let (s3, _) = minimum_enclosing_ball(&mut line, rng);
    let expected_c = Vec3::new(3.0, 3.0, 3.0);
    let expected_r2 = 3.0 * 64.0;
    if s3.center.sub(expected_c).norm2() > 1e-12 || (s3.r2 - expected_r2).abs() > 1e-9 {
        return false;
    }

    // KAT 4: Coplanar obtuse triangle + equilateral triangle check
    let mut tri = [
        Vec3::new(0.0, 0.0, 4.0),
        Vec3::new(6.0, 0.0, 4.0),
        Vec3::new(3.0, 1.0, 4.0), // inside diameter [0..6]
    ];
    let (s4, _) = minimum_enclosing_ball(&mut tri, rng);
    if s4.center.sub(Vec3::new(3.0, 0.0, 4.0)).norm2() > 1e-12 || (s4.r2 - 9.0).abs() > 1e-9 {
        return false;
    }

    true
}

fn generate_cloud(kind: u32, n: usize, rng: &mut ChaCha8Rng) -> Vec<Vec3> {
    let mut pts = Vec::with_capacity(n);
    match kind % 4 {
        0 => {
            // Anisotropic Gaussian-like cluster (sum of 3 uniforms) + outliers
            let shift = Vec3::new(
                rand_f64_signed(rng) * 20.0,
                rand_f64_signed(rng) * 20.0,
                rand_f64_signed(rng) * 20.0,
            );
            for i in 0..n {
                let x = (rand_f64_signed(rng) + rand_f64_signed(rng) + rand_f64_signed(rng)) * 8.0;
                let y = (rand_f64_signed(rng) + rand_f64_signed(rng) + rand_f64_signed(rng)) * 4.0;
                let z = (rand_f64_signed(rng) + rand_f64_signed(rng) + rand_f64_signed(rng)) * 12.0;
                let scale = if i % 97 == 0 { 2.5 } else { 1.0 };
                pts.push(shift.add(Vec3::new(x * scale, y * scale, z * scale)));
            }
        }
        1 => {
            // Points on an ellipsoid shell via rational stereographic parameterization
            for _ in 0..n {
                let u = rand_f64_signed(rng) * 2.0;
                let v = rand_f64_signed(rng) * 2.0;
                let d = 1.0 + u * u + v * v;
                let nx = (2.0 * u) / d;
                let ny = (2.0 * v) / d;
                let nz = (u * u + v * v - 1.0) / d;
                let r = 10.0 + rand_f64_signed(rng) * 0.25;
                pts.push(Vec3::new(nx * r * 1.4, ny * r * 0.8, nz * r * 1.1));
            }
        }
        2 => {
            // Coplanar tilted disk (tests degenerate 4th-dimension rank drop)
            for _ in 0..n {
                let a = rand_f64_signed(rng) * 15.0;
                let b = rand_f64_signed(rng) * 15.0;
                pts.push(Vec3::new(a, b, 0.5 * a - 0.3 * b + 7.0));
            }
        }
        _ => {
            // 3D spiral helix
            for i in 0..n {
                let t = (i as f64) / (n as f64);
                let ang_r = 5.0 + 10.0 * t;
                let u = (i as f64 * 0.37) % 4.0 - 2.0;
                let denom = 1.0 + u * u;
                let cx = (1.0 - u * u) / denom;
                let cy = (2.0 * u) / denom;
                pts.push(Vec3::new(ang_r * cx, ang_r * cy, (t - 0.5) * 30.0));
            }
        }
    }
    pts
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut rng = ChaCha8Rng::seed_from_u64(0x2026_1218_AABB_CCDD);
    if !verify_kats(&mut rng) {
        return 0xDEAD_0001;
    }

    let mut digest_buf: Vec<u8> = Vec::with_capacity(2048);

    for cloud_idx in 0..48u32 {
        let n = 250 + ((cloud_idx as usize * 73) % 750);
        let mut pts = generate_cloud(cloud_idx, n, &mut rng);
        let (ball, support): (Sphere, usize) = minimum_enclosing_ball(&mut pts, &mut rng);

        // Verify strict containment of every input point
        for &p in &pts {
            if !ball.contains(p) {
                return 0xDEAD_0002;
            }
        }

        let r = ball.radius();
        digest_buf.extend_from_slice(&(support as u32).to_le_bytes());
        digest_buf.extend_from_slice(&((ball.center.x * 1e6) as i64).to_le_bytes());
        digest_buf.extend_from_slice(&((ball.center.y * 1e6) as i64).to_le_bytes());
        digest_buf.extend_from_slice(&((ball.center.z * 1e6) as i64).to_le_bytes());
        digest_buf.extend_from_slice(&((r * 1e6) as i64).to_le_bytes());
    }

    xxh3_64(&digest_buf)
}
