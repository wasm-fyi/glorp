use core::f32::consts::TAU;
use libm::{cosf, expf, sinf, sqrtf};
use nalgebra::Vector3;

pub const WATER_N: usize = 32;
pub const WATER_VERTS: usize = (WATER_N + 1) * (WATER_N + 1);
pub const WATER_EXTENT: f32 = 16.0;

#[derive(Clone, Copy)]
pub struct GerstnerWave {
    pub dir_x: f32,
    pub dir_z: f32,
    pub steepness: f32,
    pub wavelength: f32,
    pub speed: f32,
}

pub const OCEAN_WAVES: [GerstnerWave; 4] = [
    GerstnerWave { dir_x: 0.86, dir_z: 0.51, steepness: 0.24, wavelength: 6.2, speed: 1.4 },
    GerstnerWave { dir_x: 0.42, dir_z: -0.91, steepness: 0.18, wavelength: 3.8, speed: 1.8 },
    GerstnerWave { dir_x: -0.74, dir_z: 0.67, steepness: 0.14, wavelength: 2.3, speed: 2.1 },
    GerstnerWave { dir_x: -0.25, dir_z: -0.97, steepness: 0.10, wavelength: 1.4, speed: 2.6 },
];

#[derive(Clone, Copy)]
pub struct WaterVertex {
    pub pos: Vector3<f32>,
    pub norm: Vector3<f32>,
    pub seabed_y: f32,
    pub crest: f32,
}

impl WaterVertex {
    pub const fn zero() -> Self {
        Self {
            pos: Vector3::new(0.0, 0.0, 0.0),
            norm: Vector3::new(0.0, 0.0, 0.0),
            seabed_y: 0.0,
            crest: 0.0,
        }
    }
}

/// Evaluates coastal seabed height at world (x, z)
#[inline]
pub fn seabed_height(x: f32, z: f32) -> f32 {
    // Central volcanic island + flanking sandbar + outer reef
    let r1 = (x - 1.2) * (x - 1.2) + (z + 1.5) * (z + 1.5);
    let r2 = (x + 3.4) * (x + 3.4) + (z - 2.2) * (z - 2.2);
    let island = 3.2 * expf(-r1 * 0.13) + 1.9 * expf(-r2 * 0.18);
    let ripple = 0.18 * sinf(x * 0.8 + z * 0.5) * cosf(z * 0.7 - x * 0.4);
    island + ripple - 1.45
}

/// Evaluates 4-wave Gerstner displacement and analytical tangent/binormal/normal
pub fn eval_gerstner_ocean(verts: &mut [WaterVertex; WATER_VERTS], time: f32) {
    for iz in 0..=WATER_N {
        let vz = (iz as f32) / (WATER_N as f32);
        let z0 = (vz - 0.5) * 2.0 * WATER_EXTENT;
        for ix in 0..=WATER_N {
            let vx = (ix as f32) / (WATER_N as f32);
            let x0 = (vx - 0.5) * 2.0 * WATER_EXTENT;

            let mut px = x0;
            let mut py = 0.0f32;
            let mut pz = z0;

            let mut tang_x = Vector3::new(1.0, 0.0, 0.0);
            let mut tang_z = Vector3::new(0.0, 0.0, 1.0);
            let mut crest = 0.0f32;

            for w in OCEAN_WAVES.iter() {
                let k = TAU / w.wavelength;
                let c = sqrtf(9.81 / k) * w.speed;
                let d_len = sqrtf(w.dir_x * w.dir_x + w.dir_z * w.dir_z);
                let dx = w.dir_x / d_len;
                let dz = w.dir_z / d_len;

                let a = w.steepness / k;
                let f = k * (dx * x0 + dz * z0 - c * time);
                let sf = sinf(f);
                let cf = cosf(f);

                px += dx * (a * cf);
                py += a * sf;
                pz += dz * (a * cf);
                crest += w.steepness * sf;

                let wa_sf = w.steepness * sf;
                let wa_cf = w.steepness * cf;

                tang_x += Vector3::new(-dx * dx * wa_sf, dx * wa_cf, -dx * dz * wa_sf);
                tang_z += Vector3::new(-dx * dz * wa_sf, dz * wa_cf, -dz * dz * wa_sf);
            }

            let normal = tang_z.cross(&tang_x).normalize();
            let sb = seabed_height(px, pz);

            verts[iz * (WATER_N + 1) + ix] = WaterVertex {
                pos: Vector3::new(px, py, pz),
                norm: normal,
                seabed_y: sb,
                crest,
            };
        }
    }
}
