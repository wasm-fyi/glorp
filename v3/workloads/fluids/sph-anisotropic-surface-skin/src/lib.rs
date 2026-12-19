mod anisotropic_svd;
mod sph_splash;

use anisotropic_svd::{compute_anisotropic_ellipsoids, splat_and_extract_surface};
use sph_splash::generate_splashing_fluid;
use xxhash_rust::xxh64::Xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let particles = generate_splashing_fluid();
    let ellipsoids = compute_anisotropic_ellipsoids(&particles.pos);
    let (splat_hits, surf_cells, mm_dig) = splat_and_extract_surface(&ellipsoids);

    let mut hasher = Xxh64::new(0x59555455_524B33u64);
    for e in &ellipsoids {
        let qcx = (e.center.x * 8192.0) as i32;
        let qcy = (e.center.y * 8192.0) as i32;
        let qcz = (e.center.z * 8192.0) as i32;
        let qsr = (e.stretch_ratio * 1024.0) as i32;
        hasher.update(&qcx.to_le_bytes());
        hasher.update(&qcy.to_le_bytes());
        hasher.update(&qcz.to_le_bytes());
        hasher.update(&qsr.to_le_bytes());
    }
    hasher.update(&splat_hits.to_le_bytes());
    hasher.update(&surf_cells.to_le_bytes());

    hasher.digest() ^ mm_dig
}
