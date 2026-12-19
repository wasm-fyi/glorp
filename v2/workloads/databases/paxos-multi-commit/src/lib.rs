mod acceptor;
mod ballot;
mod cluster;
mod proposer;

use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let h0 = match cluster::run_paxos_scenario(0x9e3779b97f4a7c15) {
        Ok(v) => v,
        Err(e) => return e,
    };
    let h1 = match cluster::run_paxos_scenario(0x243f6a8885a308d3) {
        Ok(v) => v,
        Err(e) => return e,
    };
    let mut buf = [0u8; 16];
    buf[0..8].copy_from_slice(&h0.to_le_bytes());
    buf[8..16].copy_from_slice(&h1.to_le_bytes());
    xxh3_64(&buf)
}
