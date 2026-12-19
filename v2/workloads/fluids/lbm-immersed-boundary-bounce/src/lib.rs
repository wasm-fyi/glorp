mod bouzidi;
mod lattice;
mod lbm;

use bouzidi::BoundaryMesh;
use lattice::{ObstacleGeometry, CELLS};
use lbm::LbmSolver;
use xxhash_rust::xxh3::xxh3_64;

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[inline]
fn quantize_f32(v: f32) -> u32 {
    let clean = if v == 0.0 { 0.0 } else { v };
    let clamped = clean.clamp(-64.0, 64.0);
    (clamped * 8192.0) as i32 as u32
}

fn run_lbm_scenario(geom: ObstacleGeometry, omega: f32, steps: usize, h_in: u64) -> u64 {
    let mesh = BoundaryMesh::build(geom);
    let mut solver = LbmSolver::new(omega, 0.08, &mesh);

    let mut h = h_in;
    let mut drag_acc = 0.0_f32;
    let mut lift_abs_acc = 0.0_f32;

    for step in 0..steps {
        solver.collide_simd();
        let (drag, lift) = solver.stream_and_bouzidi(&mesh);
        drag_acc += drag;
        lift_abs_acc += libm::fabsf(lift);

        if (step & 15) == 15 {
            h = fnv1a64(
                h,
                (quantize_f32(drag) as u64) | ((quantize_f32(lift) as u64) << 32),
            );
        }
    }

    if mesh.links.is_empty() || drag_acc <= 0.0 {
        return 0xDEAD1001;
    }

    // Final macroscopic field update
    solver.collide_simd();
    h = fnv1a64(h, mesh.links.len() as u64);
    h = fnv1a64(
        h,
        (quantize_f32(drag_acc) as u64) | ((quantize_f32(lift_abs_acc) as u64) << 32),
    );

    // Pack quantized rho, ux, uy into contiguous byte slice for XXH3 digest (triggers bulk-memory!)
    let mut buf = vec![0u8; CELLS * 12];
    for i in 0..CELLS {
        let off = i * 12;
        let q_rho = quantize_f32(solver.rho[i]).to_le_bytes();
        let q_ux = quantize_f32(solver.ux[i]).to_le_bytes();
        let q_uy = quantize_f32(solver.uy[i]).to_le_bytes();
        buf[off..off + 4].copy_from_slice(&q_rho);
        buf[off + 4..off + 8].copy_from_slice(&q_ux);
        buf[off + 8..off + 12].copy_from_slice(&q_uy);
    }
    let digest = xxh3_64(&buf);
    fnv1a64(h, digest)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h = 14695981039346656037_u64;
    // 1. Curved circular cylinder with Bouzidi sub-grid bounce-back (omega = 1.65)
    h = run_lbm_scenario(ObstacleGeometry::Cylinder, 1.65, 96, h);
    // 2. Tilted NACA-0018 airfoil at 14 deg AoA (omega = 1.72)
    h = run_lbm_scenario(ObstacleGeometry::TiltedAirfoil, 1.72, 80, h);
    h
}
