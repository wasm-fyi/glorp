use core::arch::wasm32::{f32x4_add, f32x4_le, f32x4_splat, f32x4_sub, i32x4_bitmask, v128, v128_load};
use glam::Vec3A;

pub const NUM_BODIES: usize = 384;

#[derive(Clone, Copy)]
pub struct Body {
    pub pos: Vec3A,
    pub vel: Vec3A,
    pub radius: f32,
    pub inv_mass: f32,
    pub tier: u8,
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct Pair {
    pub a: u16,
    pub b: u16,
}

/// SIMD128 AABB-bounding sphere overlap test:
/// Returns true if |posA - posB|_inf <= rA + rB across X, Y, Z lanes simultaneously.
#[inline]
pub fn simd_aabb_overlap(a: &Body, b: &Body) -> bool {
    unsafe {
        let pa: v128 = v128_load((&a.pos as *const Vec3A) as *const v128);
        let pb: v128 = v128_load((&b.pos as *const Vec3A) as *const v128);
        let rsum = f32x4_splat(a.radius + b.radius);
        let lo = f32x4_sub(pa, rsum);
        let hi = f32x4_add(pa, rsum);
        let r_b = f32x4_splat(0.0);
        let _ = r_b;
        // Check (pa - (rA+rB) <= pb) && (pb <= pa + (rA+rB)) on lanes 0,1,2
        let m1 = i32x4_bitmask(f32x4_le(lo, pb));
        let m2 = i32x4_bitmask(f32x4_le(pb, hi));
        ((m1 & m2) & 0x7) == 0x7
    }
}

pub fn generate_multiscale_bodies() -> Vec<Body> {
    let mut seed: u32 = 0x517CC1B7;
    let mut next_f = || -> f32 {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        (seed >> 8) as f32 / 16777216.0
    };

    let mut bodies = Vec::with_capacity(NUM_BODIES);
    for i in 0..NUM_BODIES {
        // 4 distinct size tiers spanning >40x radius ratio:
        //   Tier 0 (50%): small pebbles r in [0.12, 0.22]
        //   Tier 1 (25%): medium debris r in [0.45, 0.85]
        //   Tier 2 (15%): large crates  r in [1.80, 3.20]
        //   Tier 3 (10%): giant boulders r in [5.00, 11.5]
        let (r, mass, tier) = if i % 10 == 0 {
            let rad = 5.0 + next_f() * 6.5;
            (rad, rad * rad * rad * 2.5, 3u8)
        } else if i % 20 < 3 {
            let rad = 1.8 + next_f() * 1.4;
            (rad, rad * rad * rad * 2.5, 2u8)
        } else if i % 4 == 1 {
            let rad = 0.45 + next_f() * 0.40;
            (rad, rad * rad * rad * 2.5, 1u8)
        } else {
            let rad = 0.12 + next_f() * 0.10;
            (rad, rad * rad * rad * 2.5, 0u8)
        };

        // Pack them moderately densely in [-28, 28]^3 so cross-tier overlaps occur frequently
        let px = (next_f() - 0.5) * 52.0;
        let py = (next_f() - 0.5) * 52.0;
        let pz = (next_f() - 0.5) * 52.0;

        let vx = (next_f() - 0.5) * 14.0;
        let vy = (next_f() - 0.5) * 14.0;
        let vz = (next_f() - 0.5) * 14.0;

        bodies.push(Body {
            pos: Vec3A::new(px, py, pz),
            vel: Vec3A::new(vx, vy, vz),
            radius: r,
            inv_mass: 1.0 / mass,
            tier,
        });
    }
    bodies
}
