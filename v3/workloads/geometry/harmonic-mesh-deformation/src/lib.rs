mod deform;
mod laplacian;
mod mesh;
mod solver;

use deform::deform_mesh_suite;
use mesh::{build_cantilever_beam, build_icosphere_shell, build_torus_ring};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn fold_quantized(buf: &mut Vec<u8>, v: f64, scale: f64) {
    let q = (v * scale).round() as i64;
    buf.extend_from_slice(&q.to_le_bytes());
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let beam = build_cantilever_beam();
    let ico = build_icosphere_shell();
    let torus = build_torus_ring();

    let beam_kf = [
        ("bend-twist", 1.15, 0.55, 0.20),
        ("s-curve", -0.85, -0.42, -0.35),
        ("stretch-twist", 0.60, 0.90, 0.75),
    ];
    let ico_kf = [
        ("stretch-pinch", 0.45, 0.30, 0.65),
        ("squash-twist", -0.35, -0.60, -0.40),
    ];
    let torus_kf = [
        ("saddle-warp", 0.55, 0.40, 0.50),
        ("arch-lift", -0.45, -0.35, 0.80),
    ];

    let mut digest_buf = Vec::with_capacity(4096);

    for (mesh, kfs) in [
        (&beam, &beam_kf[..]),
        (&ico, &ico_kf[..]),
        (&torus, &torus_kf[..]),
    ] {
        let stats = match deform_mesh_suite(mesh, kfs) {
            Ok(s) => s,
            Err(_) => return 0xDEAD_BEEF_0001_u64,
        };
        digest_buf.extend_from_slice(&(stats.free_dofs as u64).to_le_bytes());
        digest_buf.extend_from_slice(&(stats.bandwidth as u64).to_le_bytes());
        fold_quantized(&mut digest_buf, stats.total_energy, 1e3);
        fold_quantized(&mut digest_buf, stats.deformed_area_sum, 1e4);
        fold_quantized(&mut digest_buf, stats.deformed_vol_sum, 1e4);
        let coord_hash = xxh64(&stats.coord_bytes, 0xB14A_0001_2026_0001);
        digest_buf.extend_from_slice(&coord_hash.to_le_bytes());
    }

    xxh64(&digest_buf, 0x4A23_0B1C_DEFA_2026)
}
