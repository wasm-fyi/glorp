use glam::DVec2;
use libm::exp;

use crate::pb_solver::{idx, PBField, CELLS, NX, NY};

pub struct StokesNernst {
    pub u: Vec<f64>,
    pub v: Vec<f64>,
    pub p: Vec<f64>,
    pub div: Vec<f64>,
    pub c_pos: Vec<f64>,
    pub c_neg: Vec<f64>,
    pub c_tmp: Vec<f64>,
}

impl StokesNernst {
    pub fn new(pb: &PBField) -> Self {
        let mut c_pos = vec![1.0; CELLS];
        let mut c_neg = vec![1.0; CELLS];
        for i in 0..CELLS {
            // Boltzmann equilibrium initial ion distribution: c_+ = exp(-psi), c_- = exp(+psi)
            let p = pb.psi[i].clamp(-3.0, 3.0);
            c_pos[i] = exp(-p);
            c_neg[i] = exp(p);
        }
        Self {
            u: vec![0.0; CELLS],
            v: vec![0.0; CELLS],
            p: vec![0.0; CELLS],
            div: vec![0.0; CELLS],
            c_pos,
            c_neg,
            c_tmp: vec![0.0; CELLS],
        }
    }

    /// Solve Stokes momentum with electrokinetic body force F_x = rho_e * E_ext
    /// and projection for microchannel vortices over heterogeneous zeta patches.
    pub fn solve_stokes_electrokinetic(&mut self, pb: &PBField, e_ext: f64, steps: usize) {
        let dx = pb.dx;
        let dy = pb.dy;
        let nu = 0.035;
        let dt = 0.012;
        let inv_dx2 = 1.0 / (dx * dx);
        let inv_dy2 = 1.0 / (dy * dy);

        for _ in 0..steps {
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = idx(x, y);
                    let lap_u = (self.u[idx(x - 1, y)] - 2.0 * self.u[id] + self.u[idx(x + 1, y)]) * inv_dx2
                        + (self.u[idx(x, y - 1)] - 2.0 * self.u[id] + self.u[idx(x, y + 1)]) * inv_dy2;
                    let lap_v = (self.v[idx(x - 1, y)] - 2.0 * self.v[id] + self.v[idx(x + 1, y)]) * inv_dx2
                        + (self.v[idx(x, y - 1)] - 2.0 * self.v[id] + self.v[idx(x, y + 1)]) * inv_dy2;

                    // Electrokinetic Lorentz/Coulomb body force (aligned with E_ext along x)
                    // plus slight induced normal dipole force from d(psi)/dy
                    let dpsi_dy = 0.5 * (pb.psi[idx(x, y + 1)] - pb.psi[idx(x, y - 1)]) / dy;
                    let f_eo = DVec2::new(pb.rho_e[id] * e_ext, 0.08 * pb.rho_e[id] * dpsi_dy * e_ext);

                    self.u[id] = (self.u[id] + dt * (nu * lap_u + f_eo.x)).clamp(-12.0, 12.0);
                    self.v[id] = (self.v[id] + dt * (nu * lap_v + f_eo.y)).clamp(-12.0, 12.0);
                }
            }

            // Periodic x boundaries, no-slip y walls
            for y in 1..(NY - 1) {
                self.u[idx(0, y)] = self.u[idx(NX - 2, y)];
                self.u[idx(NX - 1, y)] = self.u[idx(1, y)];
                self.v[idx(0, y)] = self.v[idx(NX - 2, y)];
                self.v[idx(NX - 1, y)] = self.v[idx(1, y)];
            }
            for x in 0..NX {
                self.u[idx(x, 0)] = 0.0;
                self.u[idx(x, NY - 1)] = 0.0;
                self.v[idx(x, 0)] = 0.0;
                self.v[idx(x, NY - 1)] = 0.0;
            }

            // Divergence & Red-Black SOR pressure projection
            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = idx(x, y);
                    self.div[id] = -0.5 * (
                        (self.u[idx(x + 1, y)] - self.u[idx(x - 1, y)]) / dx
                        + (self.v[idx(x, y + 1)] - self.v[idx(x, y - 1)]) / dy
                    );
                    self.p[id] = 0.0;
                }
            }

            let denom = 2.0 * (inv_dx2 + inv_dy2);
            let omega = 1.45;
            for _ in 0..16 {
                for color in 0..2 {
                    for y in 1..(NY - 1) {
                        let xs = 1 + ((y + color) & 1);
                        let mut x = xs;
                        while x < NX - 1 {
                            let id = idx(x, y);
                            let nbr = inv_dx2 * (self.p[idx(x - 1, y)] + self.p[idx(x + 1, y)])
                                + inv_dy2 * (self.p[idx(x, y - 1)] + self.p[idx(x, y + 1)]);
                            let target = (self.div[id] + nbr) / denom;
                            self.p[id] += omega * (target - self.p[id]);
                            x += 2;
                        }
                    }
                }
                for y in 1..(NY - 1) {
                    self.p[idx(0, y)] = self.p[idx(NX - 2, y)];
                    self.p[idx(NX - 1, y)] = self.p[idx(1, y)];
                }
            }

            for y in 1..(NY - 1) {
                for x in 1..(NX - 1) {
                    let id = idx(x, y);
                    self.u[id] -= 0.5 * (self.p[idx(x + 1, y)] - self.p[idx(x - 1, y)]) / dx;
                    self.v[id] -= 0.5 * (self.p[idx(x, y + 1)] - self.p[idx(x, y - 1)]) / dy;
                }
            }
        }
    }

    /// Nernst-Planck ion advection-diffusion-electromigration transport
    pub fn step_nernst_planck(&mut self, pb: &PBField, e_ext: f64, steps: usize) {
        let dx = pb.dx;
        let dy = pb.dy;
        let d_ion = 0.018;
        let dt = 0.008;
        let inv_dx2 = 1.0 / (dx * dx);
        let inv_dy2 = 1.0 / (dy * dy);

        for _ in 0..steps {
            // Cation (z = +1) and Anion (z = -1) transport
            for species in 0..2 {
                let z_sign = if species == 0 { 1.0 } else { -1.0 };
                let c = if species == 0 { &self.c_pos } else { &self.c_neg };
                for y in 1..(NY - 1) {
                    for x in 1..(NX - 1) {
                        let id = idx(x, y);
                        // Effective drift velocity: u_fluid + z * D * E_total
                        let ex = e_ext - 0.5 * (pb.psi[idx(x + 1, y)] - pb.psi[idx(x - 1, y)]) / dx;
                        let ey = -0.5 * (pb.psi[idx(x, y + 1)] - pb.psi[idx(x, y - 1)]) / dy;
                        let ux = self.u[id] + z_sign * d_ion * ex;
                        let uy = self.v[id] + z_sign * d_ion * ey;

                        let dcdx = if ux >= 0.0 {
                            (c[id] - c[idx(x - 1, y)]) / dx
                        } else {
                            (c[idx(x + 1, y)] - c[id]) / dx
                        };
                        let dcdy = if uy >= 0.0 {
                            (c[id] - c[idx(x, y - 1)]) / dy
                        } else {
                            (c[idx(x, y + 1)] - c[id]) / dy
                        };
                        let lap = (c[idx(x - 1, y)] - 2.0 * c[id] + c[idx(x + 1, y)]) * inv_dx2
                            + (c[idx(x, y - 1)] - 2.0 * c[id] + c[idx(x, y + 1)]) * inv_dy2;

                        self.c_tmp[id] = (c[id] + dt * (d_ion * lap - ux * dcdx - uy * dcdy))
                            .clamp(0.01, 25.0);
                    }
                }
                let dst = if species == 0 { &mut self.c_pos } else { &mut self.c_neg };
                for y in 1..(NY - 1) {
                    for x in 1..(NX - 1) {
                        dst[idx(x, y)] = self.c_tmp[idx(x, y)];
                    }
                    dst[idx(0, y)] = dst[idx(1, y)];
                    dst[idx(NX - 1, y)] = dst[idx(NX - 2, y)];
                }
            }
        }
    }
}
