use glam::Vec2;
use libm::{cosf, fabsf, sqrtf};

pub const NX: usize = 64;
pub const NY: usize = 64;
pub const CELLS: usize = NX * NY;

#[inline(always)]
pub fn idx(x: usize, y: usize) -> usize {
    y * NX + x
}

pub struct LevelSetGrid {
    pub dx: f32,
    pub phi: Vec<f32>,
    pub phi_tmp: Vec<f32>,
    pub kappa: Vec<f32>,
    pub u: Vec<f32>,
    pub v: Vec<f32>,
    pub u_tmp: Vec<f32>,
    pub v_tmp: Vec<f32>,
}

impl LevelSetGrid {
    pub fn new() -> Self {
        let dx = 1.0f32 / (NX as f32);
        let mut phi = vec![0.0f32; CELLS];
        let phi_tmp = vec![0.0f32; CELLS];
        let kappa = vec![0.0f32; CELLS];
        let mut u = vec![0.0f32; CELLS];
        let mut v = vec![0.0f32; CELLS];
        let u_tmp = vec![0.0f32; CELLS];
        let v_tmp = vec![0.0f32; CELLS];

        // Initialize an oscillating elliptical capillary droplet + lower liquid pool
        // Negative phi = liquid, Positive phi = gas
        let c = Vec2::new(0.50, 0.56);
        for y in 0..NY {
            let py = (y as f32 + 0.5) * dx;
            for x in 0..NX {
                let px = (x as f32 + 0.5) * dx;
                let rx = (px - c.x) / 0.24;
                let ry = (py - c.y) / 0.16;
                let d_drop = (sqrtf(rx * rx + ry * ry) - 1.0) * 0.19;
                // Undulating capillary pool at the bottom y < 0.22
                let wave_h = 0.20 + 0.028 * cosf(2.0 * core::f32::consts::PI * px * 2.0);
                let d_pool = py - wave_h;
                let id = idx(x, y);
                phi[id] = d_drop.min(d_pool);

                // Initial velocity inside droplet driving surface-tension oscillation
                if phi[id] <= 0.0 {
                    u[id] = 0.18 * (px - c.x);
                    v[id] = -0.22 * (py - c.y);
                }
            }
        }

        Self {
            dx,
            phi,
            phi_tmp,
            kappa,
            u,
            v,
            u_tmp,
            v_tmp,
        }
    }

    pub fn compute_curvature(&mut self) {
        let inv2dx = 0.5 / self.dx;
        let invdx2 = 1.0 / (self.dx * self.dx);
        let eps = 1.0e-5f32;
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let id = idx(x, y);
                let p_c = self.phi[id];
                let p_w = self.phi[idx(x - 1, y)];
                let p_e = self.phi[idx(x + 1, y)];
                let p_s = self.phi[idx(x, y - 1)];
                let p_n = self.phi[idx(x, y + 1)];
                let p_sw = self.phi[idx(x - 1, y - 1)];
                let p_se = self.phi[idx(x + 1, y - 1)];
                let p_nw = self.phi[idx(x - 1, y + 1)];
                let p_ne = self.phi[idx(x + 1, y + 1)];

                let px = (p_e - p_w) * inv2dx;
                let py = (p_n - p_s) * inv2dx;
                let pxx = (p_e - 2.0 * p_c + p_w) * invdx2;
                let pyy = (p_n - 2.0 * p_c + p_s) * invdx2;
                let pxy = 0.25 * (p_ne - p_nw - p_se + p_sw) * invdx2;

                let grad2 = px * px + py * py + eps;
                let grad32 = grad2 * sqrtf(grad2);
                let k = (pxx * py * py - 2.0 * px * py * pxy + pyy * px * px) / grad32;
                self.kappa[id] = k.clamp(-1.0 / self.dx, 1.0 / self.dx);
            }
        }
    }

    pub fn advect_fields(&mut self, dt: f32) {
        let inv_dx = 1.0 / self.dx;
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let id = idx(x, y);
                let bx = (x as f32 - dt * inv_dx * self.u[id]).clamp(0.5, (NX - 2) as f32 + 0.49);
                let by = (y as f32 - dt * inv_dx * self.v[id]).clamp(0.5, (NY - 2) as f32 + 0.49);
                self.phi_tmp[id] = sample_bilinear(&self.phi, bx, by);
                self.u_tmp[id] = sample_bilinear(&self.u, bx, by);
                self.v_tmp[id] = sample_bilinear(&self.v, bx, by) - 0.65 * dt; // Gravity
            }
        }
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let id = idx(x, y);
                self.phi[id] = self.phi_tmp[id];
                self.u[id] = self.u_tmp[id];
                self.v[id] = self.v_tmp[id];
            }
        }
        // Solid wall Neumann phi BCs
        for x in 0..NX {
            self.phi[idx(x, 0)] = self.phi[idx(x, 1)];
            self.phi[idx(x, NY - 1)] = self.phi[idx(x, NY - 2)];
        }
        for y in 0..NY {
            self.phi[idx(0, y)] = self.phi[idx(1, y)];
            self.phi[idx(NX - 1, y)] = self.phi[idx(NX - 2, y)];
        }
    }

    /// Fast-sweeping Eikonal reinitialization |grad phi| = 1
    pub fn reinitialize_fast_sweep(&mut self, sweeps: usize) {
        let dx = self.dx;
        for i in 0..CELLS {
            self.phi_tmp[i] = self.phi[i];
        }
        let dirs: [(isize, isize); 4] = [(1, 1), (-1, 1), (-1, -1), (1, -1)];
        for s in 0..sweeps {
            let (dx_dir, dy_dir) = dirs[s & 3];
            let x_range: Vec<usize> = if dx_dir > 0 { (1..(NX - 1)).collect() } else { (1..(NX - 1)).rev().collect() };
            let y_range: Vec<usize> = if dy_dir > 0 { (1..(NY - 1)).collect() } else { (1..(NY - 1)).rev().collect() };
            for &y in &y_range {
                for &x in &x_range {
                    let id = idx(x, y);
                    let orig = self.phi_tmp[id];
                    // Freeze interface cells to preserve exact sub-cell zero contour
                    let near_iface = (orig * self.phi_tmp[idx(x - 1, y)] <= 0.0)
                        || (orig * self.phi_tmp[idx(x + 1, y)] <= 0.0)
                        || (orig * self.phi_tmp[idx(x, y - 1)] <= 0.0)
                        || (orig * self.phi_tmp[idx(x, y + 1)] <= 0.0);
                    if near_iface {
                        continue;
                    }
                    let sign = if orig >= 0.0 { 1.0f32 } else { -1.0f32 };
                    let ax = fabsf(self.phi[idx(x - 1, y)]).min(fabsf(self.phi[idx(x + 1, y)]));
                    let ay = fabsf(self.phi[idx(x, y - 1)]).min(fabsf(self.phi[idx(x, y + 1)]));
                    let d_new = if fabsf(ax - ay) >= dx {
                        ax.min(ay) + dx
                    } else {
                        0.5 * (ax + ay + sqrtf((2.0 * dx * dx - (ax - ay) * (ax - ay)).max(0.0)))
                    };
                    if d_new < fabsf(self.phi[id]) {
                        self.phi[id] = sign * d_new;
                    }
                }
            }
        }
    }
}

#[inline]
fn sample_bilinear(f: &[f32], gx: f32, gy: f32) -> f32 {
    let x0 = gx as usize;
    let y0 = gy as usize;
    let sx = gx - x0 as f32;
    let sy = gy - y0 as f32;
    let c0 = f[idx(x0, y0)] + sx * (f[idx(x0 + 1, y0)] - f[idx(x0, y0)]);
    let c1 = f[idx(x0, y0 + 1)] + sx * (f[idx(x0 + 1, y0 + 1)] - f[idx(x0, y0 + 1)]);
    c0 + sy * (c1 - c0)
}
