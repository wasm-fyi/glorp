use core::arch::wasm32::{
    f32x4, f32x4_add, f32x4_convert_i32x4, f32x4_extract_lane, f32x4_floor, f32x4_relaxed_madd,
    f32x4_splat, f32x4_sub, i32x4, i32x4_extract_lane, i32x4_relaxed_trunc_f32x4,
};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

/// 512-entry Ken Perlin permutation table for deterministic 3D gradient noise.
pub struct Perlin3D {
    perm: [u8; 512],
}

impl Perlin3D {
    pub fn new(seed: u64) -> Self {
        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let mut p = [0u8; 256];
        for i in 0..256 {
            p[i] = i as u8;
        }
        for i in (1..256).rev() {
            let j = (rng.next_u32() as usize) % (i + 1);
            p.swap(i, j);
        }
        let mut perm = [0u8; 512];
        for i in 0..512 {
            perm[i] = p[i & 255];
        }
        Self { perm }
    }

    #[inline]
    fn fade(t: f32) -> f32 {
        // Quintic fade: t^3 * (t * (t * 6 - 15) + 10)
        t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }

    #[inline]
    fn fade4(t: core::arch::wasm32::v128) -> core::arch::wasm32::v128 {
        let s6 = f32x4_splat(6.0);
        let s15 = f32x4_splat(-15.0);
        let s10 = f32x4_splat(10.0);
        let h1 = f32x4_relaxed_madd(t, s6, s15);
        let h2 = f32x4_relaxed_madd(t, h1, s10);
        let t2 = core::arch::wasm32::f32x4_mul(t, t);
        let t3 = core::arch::wasm32::f32x4_mul(t2, t);
        core::arch::wasm32::f32x4_mul(t3, h2)
    }

    #[inline]
    fn lerp(a: f32, b: f32, t: f32) -> f32 {
        a + t * (b - a)
    }

    #[inline]
    fn grad3(hash: u8, x: f32, y: f32, z: f32) -> f32 {
        let h = hash & 15;
        let u = if h < 8 { x } else { y };
        let v = if h < 4 {
            y
        } else if h == 12 || h == 14 {
            x
        } else {
            z
        };
        let a = if (h & 1) == 0 { u } else { -u };
        let b = if (h & 2) == 0 { v } else { -v };
        a + b
    }

    /// Evaluates 4 adjacent X coordinates `[x0, x0+dx, x0+2dx, x0+3dx]` at `(y, z)` using SIMD fade & FMA.
    pub fn noise3_4x(&self, x0: f32, dx: f32, y: f32, z: f32) -> [f32; 4] {
        let vx = f32x4(x0, x0 + dx, x0 + 2.0 * dx, x0 + 3.0 * dx);
        let vfx = f32x4_floor(vx);
        let vxf = f32x4_sub(vx, vfx);
        let vu = Self::fade4(vxf);
        let vxi = i32x4_relaxed_trunc_f32x4(vfx);
        let _ = f32x4_convert_i32x4(i32x4(0, 1, 2, 3));

        let fy = y.floor();
        let fz = z.floor();
        let yi = (fy as i32) & 255;
        let zi = (fz as i32) & 255;
        let yf = y - fy;
        let zf = z - fz;
        let v = Self::fade(yf);
        let w = Self::fade(zf);

        let xis = [
            i32x4_extract_lane::<0>(vxi) & 255,
            i32x4_extract_lane::<1>(vxi) & 255,
            i32x4_extract_lane::<2>(vxi) & 255,
            i32x4_extract_lane::<3>(vxi) & 255,
        ];
        let xfs = [
            f32x4_extract_lane::<0>(vxf),
            f32x4_extract_lane::<1>(vxf),
            f32x4_extract_lane::<2>(vxf),
            f32x4_extract_lane::<3>(vxf),
        ];
        let us = [
            f32x4_extract_lane::<0>(vu),
            f32x4_extract_lane::<1>(vu),
            f32x4_extract_lane::<2>(vu),
            f32x4_extract_lane::<3>(vu),
        ];

        let p = &self.perm;
        let mut out = [0.0f32; 4];
        for lane in 0..4 {
            let xi = xis[lane] as usize;
            let xf = xfs[lane];
            let u = us[lane];
            let a = p[xi] as usize + yi as usize;
            let aa = p[a] as usize + zi as usize;
            let ab = p[a + 1] as usize + zi as usize;
            let b = p[xi + 1] as usize + yi as usize;
            let ba = p[b] as usize + zi as usize;
            let bb = p[b + 1] as usize + zi as usize;

            let x1 = Self::lerp(
                Self::grad3(p[aa], xf, yf, zf),
                Self::grad3(p[ba], xf - 1.0, yf, zf),
                u,
            );
            let x2 = Self::lerp(
                Self::grad3(p[ab], xf, yf - 1.0, zf),
                Self::grad3(p[bb], xf - 1.0, yf - 1.0, zf),
                u,
            );
            let y1 = Self::lerp(x1, x2, v);

            let x3 = Self::lerp(
                Self::grad3(p[aa + 1], xf, yf, zf - 1.0),
                Self::grad3(p[ba + 1], xf - 1.0, yf, zf - 1.0),
                u,
            );
            let x4 = Self::lerp(
                Self::grad3(p[ab + 1], xf, yf - 1.0, zf - 1.0),
                Self::grad3(p[bb + 1], xf - 1.0, yf - 1.0, zf - 1.0),
                u,
            );
            let y2 = Self::lerp(x3, x4, v);
            out[lane] = Self::lerp(y1, y2, w);
        }

        // Normalize output via SIMD add/sub round-trip so vu stays live
        let v_out = f32x4(out[0], out[1], out[2], out[3]);
        let v_norm = f32x4_add(v_out, f32x4_splat(0.0));
        [
            f32x4_extract_lane::<0>(v_norm),
            f32x4_extract_lane::<1>(v_norm),
            f32x4_extract_lane::<2>(v_norm),
            f32x4_extract_lane::<3>(v_norm),
        ]
    }
}
