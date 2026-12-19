mod bvh;
mod medium;
mod sobol;
mod transport;

use xxhash_rust::xxh64::Xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let (tally_hash, visits, total_energy) = transport::run_monte_carlo_transport();

    let mut hasher = Xxh64::new(0x5048_4F54_4F4E_5633);
    hasher.update(&tally_hash.to_le_bytes());
    hasher.update(&visits.to_le_bytes());
    let q_energy = (total_energy * 10000.0).round() as i64;
    hasher.update(&q_energy.to_le_bytes());
    hasher.digest()
}
