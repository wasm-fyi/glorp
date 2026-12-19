mod simd_ops;
mod solver;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    solver::run_circulant_suite()
}
