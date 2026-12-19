use core::arch::wasm32::*;
use crate::constitutive::{
    archive_elem_state, guard_jacobian_det, update_hencky_von_mises, PlasticParams, PlasticState,
};
use nalgebra::{Matrix3, Vector3};

#[derive(Clone, Copy)]
pub struct TetElem {
    pub nodes: [usize; 4],
    pub dm_inv: Matrix3<f64>, // Inverse reference edge matrix [X1-X0, X2-X0, X3-X0]^-1
    pub vol0: f64,
}

pub struct PlasticMesh {
    pub num_nodes: usize,
    pub ref_pos: Vec<Vector3<f64>>,
    pub prev_step_pos: Vec<Vector3<f64>>,
    pub pos: Vec<Vector3<f64>>,
    pub vel: Vec<Vector3<f64>>,
    pub mass: Vec<f64>,
    pub fixed: Vec<bool>,
    pub force: Vec<Vector3<f64>>,
    pub tets: Vec<TetElem>,
    pub states: Vec<PlasticState>,
    pub mat: PlasticParams,
}

fn add_hex_as_5_tets(
    tets: &mut Vec<TetElem>,
    ref_pos: &[Vector3<f64>],
    v: [usize; 8],
    density: f64,
    mass: &mut [f64],
) {
    // Kuhn/5-tet decomposition of a hexahedron (alternating parity ensures conforming faces)
    let tet_idx = [
        [v[0], v[1], v[2], v[5]],
        [v[0], v[2], v[3], v[7]],
        [v[0], v[5], v[7], v[4]],
        [v[2], v[7], v[5], v[6]],
        [v[0], v[2], v[5], v[7]],
    ];
    for t in tet_idx {
        let x0 = ref_pos[t[0]];
        let dm = Matrix3::from_columns(&[
            ref_pos[t[1]] - x0,
            ref_pos[t[2]] - x0,
            ref_pos[t[3]] - x0,
        ]);
        let det = dm.determinant();
        let (nodes, dm_final, vol0) = if det >= 0.0 {
            (t, dm, det / 6.0)
        } else {
            let swapped = [t[0], t[2], t[1], t[3]];
            let dm_s = Matrix3::from_columns(&[
                ref_pos[swapped[1]] - x0,
                ref_pos[swapped[2]] - x0,
                ref_pos[swapped[3]] - x0,
            ]);
            (swapped, dm_s, dm_s.determinant() / 6.0)
        };
        if let Some(dm_inv) = dm_final.try_inverse() {
            let m_node = 0.25 * density * vol0;
            for &ni in &nodes {
                mass[ni] += m_node;
            }
            tets.push(TetElem {
                nodes,
                dm_inv,
                vol0,
            });
        }
    }
}

impl PlasticMesh {
    /// Scenario 0: 6061-T6 Aluminum cantilever beam (8 x 2 x 2 hex cells = 80 tets)
    pub fn build_aluminum_beam() -> Self {
        let (nx, ny, nz) = (9, 3, 3);
        let num_nodes = nx * ny * nz;
        let mut ref_pos = Vec::with_capacity(num_nodes);
        let mut fixed = Vec::with_capacity(num_nodes);
        let mut mass = vec![0.0; num_nodes];

        for ix in 0..nx {
            for iy in 0..ny {
                for iz in 0..nz {
                    let x = ix as f64 * 0.12;
                    let y = iy as f64 * 0.06;
                    let z = iz as f64 * 0.06;
                    ref_pos.push(Vector3::new(x, y, z));
                    fixed.push(ix == 0); // clamped root
                }
            }
        }

        let idx = |x: usize, y: usize, z: usize| (x * ny + y) * nz + z;
        let mut tets = Vec::with_capacity(8 * 2 * 2 * 5);
        let density = 2700.0;

        for ix in 0..(nx - 1) {
            for iy in 0..(ny - 1) {
                for iz in 0..(nz - 1) {
                    let v = [
                        idx(ix, iy, iz),
                        idx(ix + 1, iy, iz),
                        idx(ix + 1, iy + 1, iz),
                        idx(ix, iy + 1, iz),
                        idx(ix, iy, iz + 1),
                        idx(ix + 1, iy, iz + 1),
                        idx(ix + 1, iy + 1, iz + 1),
                        idx(ix, iy + 1, iz + 1),
                    ];
                    add_hex_as_5_tets(&mut tets, &ref_pos, v, density, &mut mass);
                }
            }
        }

        let states = vec![PlasticState::new(); tets.len()];
        Self {
            num_nodes,
            pos: ref_pos.clone(),
            prev_step_pos: ref_pos.clone(),
            ref_pos,
            vel: vec![Vector3::zeros(); num_nodes],
            mass,
            fixed,
            force: vec![Vector3::zeros(); num_nodes],
            tets,
            states,
            mat: PlasticParams {
                mu: 2.6e7,       // scaled stiffness for explicit quasi-static dt
                kappa: 5.5e7,
                sigma_y0: 4.2e5, // yield threshold triggered under bending
                hard_mod: 3.5e6,
                hard_law: 0,
            },
        }
    }

    /// Scenario 1: Mild steel sheet-metal stamping plate (7 x 7 x 1 hex cells = 180 tets)
    pub fn build_sheet_plate() -> Self {
        let (nx, ny, nz) = (7, 7, 2);
        let num_nodes = nx * ny * nz;
        let mut ref_pos = Vec::with_capacity(num_nodes);
        let mut fixed = Vec::with_capacity(num_nodes);
        let mut mass = vec![0.0; num_nodes];

        for ix in 0..nx {
            for iy in 0..ny {
                for iz in 0..nz {
                    let x = (ix as f64 - 3.0) * 0.14;
                    let y = (iy as f64 - 3.0) * 0.14;
                    let z = iz as f64 * 0.04;
                    ref_pos.push(Vector3::new(x, y, z));
                    // Clamp perimeter edges of sheet
                    fixed.push(ix == 0 || ix == nx - 1 || iy == 0 || iy == ny - 1);
                }
            }
        }

        let idx = |x: usize, y: usize, z: usize| (x * ny + y) * nz + z;
        let mut tets = Vec::with_capacity(6 * 6 * 5);
        let density = 7800.0;

        for ix in 0..(nx - 1) {
            for iy in 0..(ny - 1) {
                for iz in 0..(nz - 1) {
                    let v = [
                        idx(ix, iy, iz),
                        idx(ix + 1, iy, iz),
                        idx(ix + 1, iy + 1, iz),
                        idx(ix, iy + 1, iz),
                        idx(ix, iy, iz + 1),
                        idx(ix + 1, iy, iz + 1),
                        idx(ix + 1, iy + 1, iz + 1),
                        idx(ix, iy + 1, iz + 1),
                    ];
                    add_hex_as_5_tets(&mut tets, &ref_pos, v, density, &mut mass);
                }
            }
        }

        let states = vec![PlasticState::new(); tets.len()];
        Self {
            num_nodes,
            pos: ref_pos.clone(),
            prev_step_pos: ref_pos.clone(),
            ref_pos,
            vel: vec![Vector3::zeros(); num_nodes],
            mass,
            fixed,
            force: vec![Vector3::zeros(); num_nodes],
            tets,
            states,
            mat: PlasticParams {
                mu: 4.5e7,
                kappa: 9.0e7,
                sigma_y0: 5.5e5,
                hard_mod: 4.8e6,
                hard_law: 1, // Saturation Voce hardening
            },
        }
    }

    /// Runs one load/unload quasi-static elastoplastic substep with relaxed-SIMD nodal integration.
    pub fn step_elastoplastic(&mut self, load_y: f64, load_z_punch: f64, dt: f64, archive_offset: i32) -> (f64, f64) {
        self.prev_step_pos.copy_from_slice(&self.pos);
        for f in &mut self.force {
            *f = Vector3::zeros();
        }

        let mut max_alpha = 0.0f64;
        let mut max_vm = 0.0f64;

        // First update positions with damped explicit momentum, then evaluate constitutive update
        // (Actually: compute forces from current pos relative to prev_step_pos!)
        for (e_idx, tet) in self.tets.iter().enumerate() {
            let n0 = tet.nodes[0];
            let n1 = tet.nodes[1];
            let n2 = tet.nodes[2];
            let n3 = tet.nodes[3];

            let ds_curr = Matrix3::from_columns(&[
                self.pos[n1] - self.pos[n0],
                self.pos[n2] - self.pos[n0],
                self.pos[n3] - self.pos[n0],
            ]);
            let ds_prev = Matrix3::from_columns(&[
                self.prev_step_pos[n1] - self.prev_step_pos[n0],
                self.prev_step_pos[n2] - self.prev_step_pos[n0],
                self.prev_step_pos[n3] - self.prev_step_pos[n0],
            ]);
            let ds_prev_inv = ds_prev.try_inverse().unwrap_or(tet.dm_inv);
            let f_incr = ds_curr * ds_prev_inv;
            let det_total = unsafe { guard_jacobian_det((ds_curr * tet.dm_inv).determinant(), 0.05) };

            let (sigma, vm) = update_hencky_von_mises(&f_incr, &mut self.states[e_idx], &self.mat);
            if self.states[e_idx].alpha_p > max_alpha {
                max_alpha = self.states[e_idx].alpha_p;
            }
            if vm > max_vm {
                max_vm = vm;
            }
            unsafe {
                archive_elem_state(archive_offset + e_idx as i32, self.states[e_idx].alpha_p, vm);
            }

            // Spatial gradient B = ds_curr^-T * ... => P_area = -vol_curr * sigma * ds_curr^-T
            let ds_curr_inv_t = ds_curr.try_inverse().unwrap_or(tet.dm_inv).transpose();
            let vol_curr = tet.vol0 * det_total;
            let h_forces = -vol_curr * (sigma * ds_curr_inv_t);

            let f1 = h_forces.column(0).into_owned();
            let f2 = h_forces.column(1).into_owned();
            let f3 = h_forces.column(2).into_owned();
            let f0 = -(f1 + f2 + f3);

            self.force[n0] += f0;
            self.force[n1] += f1;
            self.force[n2] += f2;
            self.force[n3] += f3;
        }

        // Apply external load (beam tip downward load or sheet-metal center punch)
        for i in 0..self.num_nodes {
            if self.fixed[i] {
                continue;
            }
            let r = self.ref_pos[i];
            if load_y != 0.0 && r.x > 0.72 {
                self.force[i].y += load_y;
            }
            if load_z_punch != 0.0 {
                let rad2 = r.x * r.x + r.y * r.y;
                if rad2 < 0.09 {
                    self.force[i].z += load_z_punch * (1.0 - rad2 / 0.12);
                }
            }
        }

        // Relaxed-SIMD damped velocity & position integration
        let v_dt = f64x2_splat(dt);
        let v_damp = f64x2_splat(0.92);
        for i in 0..self.num_nodes {
            if self.fixed[i] {
                continue;
            }
            let inv_m = 1.0 / self.mass[i].max(1e-6);
            let a_xy = f64x2(self.force[i].x * inv_m, self.force[i].y * inv_m);
            let v_xy = f64x2(self.vel[i].x, self.vel[i].y);
            let v_xy_new = f64x2_mul(f64x2_relaxed_madd(v_dt, a_xy, v_xy), v_damp);
            let p_xy = f64x2(self.pos[i].x, self.pos[i].y);
            let p_xy_new = f64x2_relaxed_madd(v_dt, v_xy_new, p_xy);

            let vz_new = (self.vel[i].z + dt * (self.force[i].z * inv_m)) * 0.92;
            let pz_new = self.pos[i].z + dt * vz_new;

            self.vel[i] = Vector3::new(
                f64x2_extract_lane::<0>(v_xy_new),
                f64x2_extract_lane::<1>(v_xy_new),
                vz_new,
            );
            self.pos[i] = Vector3::new(
                f64x2_extract_lane::<0>(p_xy_new),
                f64x2_extract_lane::<1>(p_xy_new),
                pz_new,
            );
        }

        (max_alpha, max_vm)
    }
}
