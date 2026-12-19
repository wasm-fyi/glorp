mod ice;
mod stun;

use ice::run_ice_session;
use xxhash_rust::xxh64::xxh64;

#[inline(never)]
fn run_session_chain(idx: u32, acc: u64) -> u64 {
    if idx >= 4 {
        return acc;
    }
    let seed = 0x57A1_1CE0_0000_0001u64.wrapping_add(u64::from(idx) * 0x9E37_79B9_7F4A_7C15);
    let res = run_ice_session(seed, 3 + (idx as usize % 2));
    let summary = [
        res.digest,
        (u64::from(res.pairs_total) << 32) | u64::from(res.pairs_succeeded),
        (u64::from(res.pairs_failed) << 32) | u64::from(res.checks_sent),
        res.nominated_pair.unwrap_or(usize::MAX) as u64,
    ];
    let mut bytes = [0u8; 32];
    for (k, &w) in summary.iter().enumerate() {
        bytes[k * 8..(k + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    let next_acc = xxh64(&bytes, acc ^ u64::from(idx + 1));
    run_session_chain(idx + 1, next_acc)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    run_session_chain(0, 0xCBF2_9CE4_8422_2325)
}
