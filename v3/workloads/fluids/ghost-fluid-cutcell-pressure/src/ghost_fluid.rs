use smallvec::SmallVec;

use crate::levelset::{idx, LevelSetGrid, CELLS, NX, NY};

#[link(wasm_import_module = "gfm_rt")]
extern "C" {
    pub fn gfm64_reset();
    pub fn gfm64_record_cutface(idx: i64, theta: f32, pjump: f32);
    pub fn gfm64_compute_theta(phi0: f32, phi1: f32) -> f32;
    pub fn gfm64_cutface_stress_sum(count: i64) -> f64;
}

pub struct GhostFluidSystem {
    pub aw: Vec<f32>,
    pub ae: Vec<f32>,
    pub as_: Vec<f32>,
    pub an: Vec<f32>,
    pub ap: Vec<f32>,
    pub rhs: Vec<f32>,
    pub p: Vec<f32>,
    pub cut_faces: i64,
    pub sigma: f32,
}

impl GhostFluidSystem {
    pub fn new(sigma: f32) -> Self {
        Self {
            aw: vec![0.0; CELLS],
            ae: vec![0.0; CELLS],
            as_: vec![0.0; CELLS],
            an: vec![0.0; CELLS],
            ap: vec![1.0; CELLS],
            rhs: vec![0.0; CELLS],
            p: vec![0.0; CELLS],
            cut_faces: 0,
            sigma,
        }
    }

    /// Assemble Gibou-Fedkiw symmetric second-order Ghost Fluid Poisson matrix
    /// with sub-cell interface fraction theta and Young-Laplace surface tension jump [p] = sigma * kappa.
    pub fn assemble(&mut self, grid: &LevelSetGrid, dt: f32) {
        let dx = grid.dx;
        let inv_dx2 = 1.0f32 / (dx * dx);
        let inv_dt_dx = 1.0f32 / (dt * dx);

        unsafe { gfm64_reset() };
        let mut face_count: i64 = 0;

        for y in 0..NY {
            for x in 0..NX {
                let id = idx(x, y);
                if x == 0 || x == NX - 1 || y == 0 || y == NY - 1 || grid.phi[id] > 0.0 {
                    // Air cell or domain wall: identity row
                    self.aw[id] = 0.0;
                    self.ae[id] = 0.0;
                    self.as_[id] = 0.0;
                    self.an[id] = 0.0;
                    self.ap[id] = 1.0;
                    self.rhs[id] = 0.0;
                    self.p[id] = 0.0;
                    continue;
                }

                let phi_c = grid.phi[id];
                let kap_c = grid.kappa[id];
                let mut diag = 0.0f32;
                let mut b = -0.5f32 * inv_dt_dx * (
                    (grid.u[idx(x + 1, y)] - grid.u[idx(x - 1, y)])
                    + (grid.v[idx(x, y + 1)] - grid.v[idx(x, y - 1)])
                );

                // Neighbor helper capturing symmetric off-diagonal vs cut-cell ghost Dirichlet jump
                let mut nbrs: SmallVec<[(usize, f32, usize); 4]> = SmallVec::new();
                if x > 1 { nbrs.push((idx(x - 1, y), grid.phi[idx(x - 1, y)], 0)); }
                if x < NX - 2 { nbrs.push((idx(x + 1, y), grid.phi[idx(x + 1, y)], 1)); }
                if y > 1 { nbrs.push((idx(x, y - 1), grid.phi[idx(x, y - 1)], 2)); }
                if y < NY - 2 { nbrs.push((idx(x, y + 1), grid.phi[idx(x, y + 1)], 3)); }

                self.aw[id] = 0.0;
                self.ae[id] = 0.0;
                self.as_[id] = 0.0;
                self.an[id] = 0.0;

                for (nid, phi_n, dir) in nbrs {
                    if phi_n <= 0.0 {
                        // Interior liquid-liquid face: symmetric weight inv_dx2
                        diag += inv_dx2;
                        match dir {
                            0 => self.aw[id] = inv_dx2,
                            1 => self.ae[id] = inv_dx2,
                            2 => self.as_[id] = inv_dx2,
                            _ => self.an[id] = inv_dx2,
                        }
                    } else {
                        // Cut-cell interface face: sub-cell theta and Young-Laplace jump
                        let theta = unsafe { gfm64_compute_theta(phi_c, phi_n) };
                        let kap_gamma = (1.0 - theta) * kap_c + theta * grid.kappa[nid];
                        let p_gamma = self.sigma * kap_gamma;
                        let w_cut = inv_dx2 / theta;
                        diag += w_cut;
                        b += w_cut * p_gamma;
                        unsafe { gfm64_record_cutface(face_count, theta, p_gamma) };
                        face_count += 1;
                    }
                }

                self.ap[id] = diag.max(inv_dx2);
                self.rhs[id] = b;
            }
        }
        self.cut_faces = face_count;
    }

    /// Project velocities using ghost-fluid pressure gradient across cut-cell faces.
    pub fn project_velocities(&self, grid: &mut LevelSetGrid, dt: f32) {
        let dx = grid.dx;
        let scale = dt / dx;
        for y in 1..(NY - 1) {
            for x in 1..(NX - 1) {
                let id = idx(x, y);
                if grid.phi[id] > 0.0 {
                    // Extrapolate damped air velocity smoothly
                    grid.u[id] *= 0.92;
                    grid.v[id] *= 0.92;
                    continue;
                }
                let pc = self.p[id];
                let phi_c = grid.phi[id];
                let kap_c = grid.kappa[id];

                let grad_x = self.face_grad(grid, x - 1, y, x + 1, y, phi_c, kap_c, pc);
                let grad_y = self.face_grad(grid, x, y - 1, x, y + 1, phi_c, kap_c, pc);

                grid.u[id] = (grid.u[id] - scale * 0.5 * grad_x).clamp(-8.0, 8.0);
                grid.v[id] = (grid.v[id] - scale * 0.5 * grad_y).clamp(-8.0, 8.0);
            }
        }
    }

    #[inline]
    fn face_grad(
        &self,
        grid: &LevelSetGrid,
        xm: usize,
        ym: usize,
        xp: usize,
        yp: usize,
        phi_c: f32,
        kap_c: f32,
        pc: f32,
    ) -> f32 {
        let im = idx(xm, ym);
        let ip = idx(xp, yp);
        let pm = if grid.phi[im] <= 0.0 {
            self.p[im]
        } else {
            let th = unsafe { gfm64_compute_theta(phi_c, grid.phi[im]) };
            let pg = self.sigma * ((1.0 - th) * kap_c + th * grid.kappa[im]);
            pc + (pg - pc) / th
        };
        let pp = if grid.phi[ip] <= 0.0 {
            self.p[ip]
        } else {
            let th = unsafe { gfm64_compute_theta(phi_c, grid.phi[ip]) };
            let pg = self.sigma * ((1.0 - th) * kap_c + th * grid.kappa[ip]);
            pc + (pg - pc) / th
        };
        pp - pm
    }
}
