mod iekf;
mod lie_se23;
mod sim_vio;

use xxhash_rust::xxh64::xxh64;

#[inline]
fn q64(v: f64) -> u64 {
    if v.is_nan() {
        return 0xDEAD_BEEF;
    }
    (libm::floor(v * 1e6 + 0.5) as i64) as u64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let summary = sim_vio::run_vio_simulation();
    let words = [
        q64(summary.final_pos_err),
        q64(summary.final_rot_err),
        q64(summary.final_vel_err),
        q64(summary.bias_err_norm),
        q64(summary.cov_trace),
        q64(summary.x_mat_checksum),
        summary.accepted_obs,
        summary.rejected_obs,
    ];
    let mut bytes = [0u8; 64];
    for (i, w) in words.iter().enumerate() {
        bytes[i * 8..(i + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    xxh64(&bytes, 0x5249_454B_4633_0001)
}
