mod pb_solver;
mod stokes_nernst;

use pb_solver::{eof64_load_psi, PBField, CELLS, NX, NY};
use stokes_nernst::StokesNernst;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quant(v: f64, scale: f64) -> u32 {
    let s = (v * scale).clamp(-1.0e9, 1.0e9);
    (s as i32) as u32
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut pb = PBField::new();
    let pb_norm = pb.solve_nonlinear_pb(36);

    let mut flow = StokesNernst::new(&pb);
    let e_ext = 1.45;
    flow.solve_stokes_electrokinetic(&pb, e_ext, 18);
    flow.step_nernst_planck(&pb, e_ext, 14);

    // Compute volumetric electroosmotic flow rate & Stern-layer Memory64 spot-check
    let mut q_flux = 0.0;
    for y in 1..(NY - 1) {
        q_flux += flow.u[pb_solver::idx(NX / 2, y)] * pb.dy;
    }
    let psi_sample = unsafe { eof64_load_psi((CELLS / 2) as i64) };

    let mut words: Vec<u32> = Vec::with_capacity(CELLS + 16);
    words.push(quant(pb_norm, 1000.0));
    words.push(quant(q_flux, 100000.0));
    words.push(quant(psi_sample, 100000.0));

    let mut i = 0;
    while i < CELLS {
        words.push(quant(pb.psi[i], 10000.0));
        words.push(quant(flow.u[i], 10000.0));
        words.push(quant(flow.v[i], 10000.0));
        words.push(quant(flow.c_pos[i] - flow.c_neg[i], 10000.0));
        i += 4;
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(words.as_ptr() as *const u8, words.len() * 4)
    };
    xxh64(bytes, 0x9e37_79b9_7f4a_7c15)
}
