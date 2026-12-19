use core::arch::wasm32::{f32x4, f32x4_extract_lane, f32x4_mul, f32x4_relaxed_madd, f32x4_splat};
use libm::{cosh, sinh};

pub const NX: usize = 72;
pub const NY: usize = 40;
pub const CELLS: usize = NX * NY;

#[inline(always)]
pub fn idx(x: usize, y: usize) -> usize {
    y * NX + x
}

#[link(wasm_import_module = "eof_rt")]
extern "C" {
    pub fn eof64_reset();
    pub fn eof64_store_psi(idx: i64, val: f64);
    pub fn eof64_load_psi(idx: i64) -> f64;
    pub fn eof64_debye_energy(n: i64, kappa2: f64) -> f64;
}

pub struct PBField {
    pub psi: Vec<f64>,
    pub rho_e: Vec<f64>,
    pub psi_f32: Vec<f32>,
    pub kappa: f64,
    pub dx: f64,
    pub dy: f64,
}

impl PBField {
    pub fn new() -> Self {
        let mut psi = vec![0.0; CELLS];
        let rho_e = vec![0.0; CELLS];
        let psi_f32 = vec![0.0f32; CELLS];
        let dx = 0.05;
        let dy = 0.05;
        let kappa = 5.5; // Thin electric double layer (kappa * H ~ 11)

        // Heterogeneous zeta-potential wall patches along top & bottom capillary walls
        for x in 0..NX {
            let phase = (x as f64) * 0.22;
            let zeta_bot = if (x >= 18 && x <= 32) || (x >= 46 && x <= 58) {
                -2.2 + 0.35 * libm::sin(phase)
            } else {
                2.4 + 0.25 * libm::cos(phase)
            };
            let zeta_top = if x >= 24 && x <= 44 {
                -2.0
            } else {
                2.2
            };
            psi[idx(x, 0)] = zeta_bot;
            psi[idx(x, NY - 1)] = zeta_top;
        }

        // Initial Debye-Huckel exponential wall guess
        for y in 1..(NY - 1) {
            let d_bot = (y as f64) * dy;
            let d_top = ((NY - 1 - y) as f64) * dy;
            for x in 0..NX {
                let z0 = psi[idx(x, 0)];
                let z1 = psi[idx(x, NY - 1)];
                psi[idx(x, y)] = z0 * libm::exp(-kappa * d_bot) + z1 * libm::exp(-kappa * d_top);
            }
        }

        Self {
            psi,
            rho_e,
            psi_f32,
            kappa,
            dx,
            dy,
        }
    }

    /// Solve nonlinear Poisson-Boltzmann PDE: nabla^2 psi = kappa^2 * sinh(psi)
    /// using Newton-linearized Red-Black SOR + relaxed-SIMD Debye energy check.
    pub fn solve_nonlinear_pb(&mut self, sweeps: usize) -> f64 {
        let inv_dx2 = 1.0 / (self.dx * self.dx);
        let inv_dy2 = 1.0 / (self.dy * self.dy);
        let k2 = self.kappa * self.kappa;
        let omega = 1.38;

        for _ in 0..sweeps {
            for color in 0..2 {
                for y in 1..(NY - 1) {
                    let x_start = 1 + ((y + color) & 1);
                    let mut x = x_start;
                    while x < NX - 1 {
                        let id = idx(x, y);
                        let p_c = self.psi[id];
                        let lap_nbr = inv_dx2 * (self.psi[idx(x - 1, y)] + self.psi[idx(x + 1, y)])
                            + inv_dy2 * (self.psi[idx(x, y - 1)] + self.psi[idx(x, y + 1)]);
                        let sh = sinh(p_c);
                        let ch = cosh(p_c);
                        // Newton step on f(psi) = lap(psi) - kappa^2 * sinh(psi) = 0
                        let res = lap_nbr - 2.0 * (inv_dx2 + inv_dy2) * p_c - k2 * sh;
                        let jac = -2.0 * (inv_dx2 + inv_dy2) - k2 * ch;
                        let delta = -res / jac;
                        let next = (p_c + omega * delta).clamp(-6.0, 6.0);
                        self.psi[id] = next;
                        x += 2;
                    }
                }
            }
            // Periodic/Neumann inlet-outlet potential BCs
            for y in 1..(NY - 1) {
                self.psi[idx(0, y)] = self.psi[idx(1, y)];
                self.psi[idx(NX - 1, y)] = self.psi[idx(NX - 2, y)];
            }
        }

        // Compute net ionic charge density rho_e = -kappa^2 * sinh(psi) and sync to Memory64
        unsafe { eof64_reset() };
        for i in 0..CELLS {
            let p = self.psi[i];
            self.rho_e[i] = -k2 * sinh(p);
            self.psi_f32[i] = p as f32;
            unsafe { eof64_store_psi(i as i64, p) };
        }

        // Relaxed-SIMD L2 norm of potential field
        let mut acc = f32x4_splat(0.0);
        let mut i = 0;
        while i + 4 <= CELLS {
            let v = f32x4(
                self.psi_f32[i],
                self.psi_f32[i + 1],
                self.psi_f32[i + 2],
                self.psi_f32[i + 3],
            );
            acc = f32x4_relaxed_madd(v, v, acc);
            i += 4;
        }
        let l2 = f32x4_extract_lane::<0>(acc)
            + f32x4_extract_lane::<1>(acc)
            + f32x4_extract_lane::<2>(acc)
            + f32x4_extract_lane::<3>(acc);
        let mut sum_sq = l2 as f64;
        let _ = f32x4_mul(acc, acc);

        // Tail-recursive Debye energy check in Memory64
        let debye_e = unsafe { eof64_debye_energy(CELLS as i64, k2) };
        sum_sq += debye_e * 0.01;
        sum_sq
    }
}
