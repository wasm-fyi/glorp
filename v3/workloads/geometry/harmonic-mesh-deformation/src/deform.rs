use crate::laplacian::{assemble_biharmonic, BiharmonicPartition};
use crate::mesh::{TriMesh, VertexRole};
use crate::solver::{dot_pair_simd, PrefactoredBiharmonicSolver};
use glam::{DQuat, DVec3};

#[allow(dead_code)]
pub struct DeformStats {
    pub free_dofs: usize,
    pub bandwidth: usize,
    pub max_rel_residual: f64,
    pub total_energy: f64,
    pub deformed_area_sum: f64,
    pub deformed_vol_sum: f64,
    pub coord_bytes: Vec<u8>,
}

/// Solves a 3D handle displacement edit using the prefactored bi-harmonic Cholesky solver,
/// verifies linear solve residual, and evaluates C1 smoothness bending energy.
fn solve_keyframe(
    mesh: &TriMesh,
    part: &BiharmonicPartition,
    solver: &PrefactoredBiharmonicSolver,
    handle_disp: &[DVec3],
) -> Result<(Vec<DVec3>, f64, f64), &'static str> {
    let nf = part.free_vertices.len();
    let nc = part.constrained_vertices.len();

    let mut uc_x = vec![0.0_f64; nc];
    let mut uc_y = vec![0.0_f64; nc];
    let mut uc_z = vec![0.0_f64; nc];

    for (ci, &v) in part.constrained_vertices.iter().enumerate() {
        let d = handle_disp[v];
        uc_x[ci] = d.x;
        uc_y[ci] = d.y;
        uc_z[ci] = d.z;
    }

    let mut rhs_x = vec![0.0_f64; nf];
    let mut rhs_y = vec![0.0_f64; nf];
    let mut rhs_z = vec![0.0_f64; nf];

    for fi in 0..nf {
        let mut sx = 0.0;
        let mut sy = 0.0;
        let mut sz = 0.0;
        for &(cj, val) in &part.k_fc_rows[fi] {
            sx -= val * uc_x[cj];
            sy -= val * uc_y[cj];
            sz -= val * uc_z[cj];
        }
        rhs_x[fi] = sx;
        rhs_y[fi] = sy;
        rhs_z[fi] = sz;
    }

    let uf_x = solver.solve(&rhs_x);
    let uf_y = solver.solve(&rhs_y);
    let uf_z = solver.solve(&rhs_z);

    // Verify residual ||K_FF * u_F - rhs|| / ||rhs|| using SIMD dot products
    let ax = part.k_ff.mul_vec(&uf_x);
    let ay = part.k_ff.mul_vec(&uf_y);
    let az = part.k_ff.mul_vec(&uf_z);

    let mut err2 = 0.0;
    let mut rhs2 = 0.0;
    for i in 0..nf {
        let rx = ax[i] - rhs_x[i];
        let ry = ay[i] - rhs_y[i];
        let rz = az[i] - rhs_z[i];
        err2 += rx * rx + ry * ry + rz * rz;
        rhs2 += rhs_x[i] * rhs_x[i] + rhs_y[i] * rhs_y[i] + rhs_z[i] * rhs_z[i];
    }
    let rel_res = if rhs2 > 1e-20 {
        (err2 / rhs2).sqrt()
    } else {
        err2.sqrt()
    };
    if rel_res > 1e-6 || !rel_res.is_finite() {
        return Err("biharmonic solve residual exceeded tolerance");
    }

    // Bending energy u_F^T * rhs (SIMD)
    let energy = dot_pair_simd(&uf_x, &rhs_x).abs()
        + dot_pair_simd(&uf_y, &rhs_y).abs()
        + dot_pair_simd(&uf_z, &rhs_z).abs();

    let mut deformed = mesh.positions.clone();
    for (fi, &v) in part.free_vertices.iter().enumerate() {
        deformed[v] += DVec3::new(uf_x[fi], uf_y[fi], uf_z[fi]);
    }
    for &v in &part.constrained_vertices {
        deformed[v] += handle_disp[v];
    }

    Ok((deformed, rel_res, energy))
}

pub fn deform_mesh_suite(mesh: &TriMesh, keyframes: &[(&str, f64, f64, f64)]) -> Result<DeformStats, &'static str> {
    let part = assemble_biharmonic(mesh);
    let solver = PrefactoredBiharmonicSolver::prefactor(&part)?;

    let mut max_rel_residual = 0.0_f64;
    let mut total_energy = 0.0_f64;
    let mut deformed_area_sum = 0.0_f64;
    let mut deformed_vol_sum = 0.0_f64;
    let mut coord_bytes = Vec::with_capacity(keyframes.len() * 64);

    let n = mesh.vertex_count();
    for &(_label, bend_x, twist_rad, lift_z) in keyframes {
        let mut disp = vec![DVec3::ZERO; n];
        let q_twist = DQuat::from_rotation_z(twist_rad);
        for (v, &role) in mesh.roles.iter().enumerate() {
            let p = mesh.positions[v];
            match role {
                VertexRole::Free | VertexRole::Clamped => {}
                VertexRole::Handle(0) => {
                    let rotated = q_twist * p;
                    disp[v] = (rotated - p) + DVec3::new(bend_x, 0.25 * bend_x, lift_z);
                }
                VertexRole::Handle(_) => {
                    disp[v] = DVec3::new(-0.35 * bend_x, 0.45 * bend_x, 0.15 * lift_z);
                }
            }
        }

        let (deformed_pos, rel_res, energy) = solve_keyframe(mesh, &part, &solver, &disp)?;
        max_rel_residual = max_rel_residual.max(rel_res);
        total_energy += energy;

        let deformed_mesh = TriMesh {
            name: mesh.name,
            positions: deformed_pos,
            triangles: mesh.triangles.clone(),
            roles: mesh.roles.clone(),
            neighbors: Vec::new(),
        };
        deformed_area_sum += deformed_mesh.surface_area();
        deformed_vol_sum += deformed_mesh.signed_volume();

        // Fold quantized coordinates of all vertices
        for p in &deformed_mesh.positions {
            let qx = (p.x * 10000.0).round() as i64;
            let qy = (p.y * 10000.0).round() as i64;
            let qz = (p.z * 10000.0).round() as i64;
            coord_bytes.extend_from_slice(&qx.to_le_bytes());
            coord_bytes.extend_from_slice(&qy.to_le_bytes());
            coord_bytes.extend_from_slice(&qz.to_le_bytes());
        }
    }

    Ok(DeformStats {
        free_dofs: part.free_vertices.len(),
        bandwidth: solver.bandwidth,
        max_rel_residual,
        total_energy,
        deformed_area_sum,
        deformed_vol_sum,
        coord_bytes,
    })
}
