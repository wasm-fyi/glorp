mod constitutive;
mod fem_mesh;
mod svd3;

use crate::constitutive::{archive_digest, plastic_v3_reset};
use crate::fem_mesh::PlasticMesh;
use xxhash_rust::xxh64::Xxh64;

#[inline]
fn q_f64(v: f64, scale: f64) -> i64 {
    let s = v * scale;
    if s >= 0.0 {
        (s + 0.5) as i64
    } else {
        (s - 0.5) as i64
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { plastic_v3_reset() };

    let mut hasher = Xxh64::new(0x564F_4E4D_4953_4553);
    let dt = 0.00018;

    // 1. Aluminum cantilever beam: progressive bend past Von Mises yield, then unload (springback)
    let mut beam = PlasticMesh::build_aluminum_beam();
    for step in 0..40 {
        let load = if step < 26 {
            -12000.0 * ((step + 1) as f64 / 26.0)
        } else {
            0.0 // Unload to measure permanent plastic bend vs elastic springback
        };
        let (ma, mv) = beam.step_elastoplastic(load, 0.0, dt, 0);
        if (step & 7) == 7 || step == 39 {
            hasher.update(&q_f64(ma, 1e6).to_le_bytes());
            hasher.update(&q_f64(mv, 1.0).to_le_bytes());
        }
    }
    for p in &beam.pos {
        hasher.update(&q_f64(p.x, 1e5).to_le_bytes());
        hasher.update(&q_f64(p.y, 1e5).to_le_bytes());
        hasher.update(&q_f64(p.z, 1e5).to_le_bytes());
    }

    // 2. Sheet-metal circular punch denting + springback
    let mut plate = PlasticMesh::build_sheet_plate();
    for step in 0..36 {
        let punch = if step < 24 {
            -18000.0 * ((step + 1) as f64 / 24.0)
        } else {
            0.0
        };
        let (ma, mv) = plate.step_elastoplastic(0.0, punch, dt, 300);
        if (step & 7) == 7 || step == 35 {
            hasher.update(&q_f64(ma, 1e6).to_le_bytes());
            hasher.update(&q_f64(mv, 1.0).to_le_bytes());
        }
    }
    for p in &plate.pos {
        hasher.update(&q_f64(p.x, 1e5).to_le_bytes());
        hasher.update(&q_f64(p.y, 1e5).to_le_bytes());
        hasher.update(&q_f64(p.z, 1e5).to_le_bytes());
    }

    let arch_h = unsafe { archive_digest((beam.tets.len() + plate.tets.len()) as i32) };
    hasher.update(&arch_h.to_le_bytes());
    hasher.digest()
}
