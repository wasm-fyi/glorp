use core::arch::wasm32::*;
use glam::Vec2;

pub const GRID_W: usize = 48;
pub const GRID_H: usize = 48;
pub const DOMAIN_SIZE: f32 = 100.0;

#[derive(Clone, Copy, Default)]
pub struct TensorSample {
    pub a: f32,
    pub b: f32,
    pub tone: f32,
}

pub struct TensorField {
    pub cells: Vec<TensorSample>,
    pub cell_size: f32,
}

impl TensorField {
    pub fn build_analytic() -> Self {
        let cell_size = DOMAIN_SIZE / (GRID_W as f32 - 1.0);
        let mut cells = vec![TensorSample::default(); GRID_W * GRID_H];

        // Basis tensor centers: 2 radial foci, 1 saddle, 1 spiral-bend guide
        let foci = [
            (Vec2::new(28.0, 32.0), 1.0f32, 0.4f32),
            (Vec2::new(72.0, 68.0), -1.0f32, 0.2f32),
            (Vec2::new(66.0, 26.0), 0.7f32, -0.5f32),
        ];

        for gy in 0..GRID_H {
            let y = gy as f32 * cell_size;
            for gx in 0..GRID_W {
                let x = gx as f32 * cell_size;
                let p = Vec2::new(x, y);

                // Base gentle diagonal curvature flow
                let base_ang = 0.35 + 0.008 * x - 0.006 * y;
                let mut a = (2.0 * base_ang).cos() * 0.45;
                let mut b = (2.0 * base_ang).sin() * 0.45;

                for &(center, strength, swirl) in &foci {
                    let d = p - center;
                    let r2 = d.length_squared() + 45.0;
                    let w = 160.0 / r2;
                    let dx = d.x;
                    let dy = d.y;
                    let ta = (dx * dx - dy * dy) / r2;
                    let tb = (2.0 * dx * dy) / r2;
                    a += strength * w * (ta - swirl * tb);
                    b += strength * w * (tb + swirl * ta);
                }

                // Analytic shading tone in [0, 1] for cross-hatching density threshold
                let cx = (x - 52.0) / 36.0;
                let cy = (y - 48.0) / 36.0;
                let tone = (0.55 - 0.42 * (cx * cx + cy * cy) + 0.15 * (x * 0.07).sin()).clamp(0.05, 1.0);

                cells[gy * GRID_W + gx] = TensorSample { a, b, tone };
            }
        }

        Self { cells, cell_size }
    }

    /// Bilinearly interpolate (a, b, tone) using Wasm 3.0 relaxed-SIMD FMA.
    #[inline]
    pub fn sample_relaxed(&self, p: Vec2) -> (f32, f32, f32) {
        let fx = (p.x / self.cell_size).clamp(0.0, (GRID_W - 2) as f32);
        let fy = (p.y / self.cell_size).clamp(0.0, (GRID_H - 2) as f32);
        let ix = fx as usize;
        let iy = fy as usize;
        let tx = fx - ix as f32;
        let ty = fy - iy as f32;

        let c00 = self.cells[iy * GRID_W + ix];
        let c10 = self.cells[iy * GRID_W + ix + 1];
        let c01 = self.cells[(iy + 1) * GRID_W + ix];
        let c11 = self.cells[(iy + 1) * GRID_W + ix + 1];

        let v00 = f32x4(c00.a, c00.b, c00.tone, 0.0);
        let v10 = f32x4(c10.a, c10.b, c10.tone, 0.0);
        let v01 = f32x4(c01.a, c01.b, c01.tone, 0.0);
        let v11 = f32x4(c11.a, c11.b, c11.tone, 0.0);

        let vtx = f32x4_splat(tx);
        let vty = f32x4_splat(ty);

        let top = f32x4_relaxed_madd(f32x4_sub(v10, v00), vtx, v00);
        let bot = f32x4_relaxed_madd(f32x4_sub(v11, v01), vtx, v01);
        let res = f32x4_relaxed_madd(f32x4_sub(bot, top), vty, top);

        (
            f32x4_extract_lane::<0>(res),
            f32x4_extract_lane::<1>(res),
            f32x4_extract_lane::<2>(res),
        )
    }

    #[inline]
    pub fn eigen_dir(&self, p: Vec2, prev_dir: Vec2, minor: bool) -> Option<(Vec2, f32)> {
        let (a, b, tone) = self.sample_relaxed(p);
        let mag2 = a * a + b * b;
        if mag2 < 1e-6 {
            return None;
        }
        let theta = 0.5 * b.atan2(a) + if minor { core::f32::consts::FRAC_PI_2 } else { 0.0 };
        let mut dir = Vec2::new(theta.cos(), theta.sin());
        if dir.dot(prev_dir) < 0.0 {
            dir = -dir;
        }
        Some((dir, tone))
    }
}
