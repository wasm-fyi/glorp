mod executor;
mod network;
mod replica;
mod scenario;
mod types;

use xxhash_rust::xxh3::xxh3_64;

use crate::scenario::run_scenario;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // Scenario 1: N=5 geo-cluster, low contention -> predominantly 1-RTT fast-path commits
    let s1 = run_scenario(0xE9A0_0001_2026_0001, 5, 128, 120, false, 8, None);

    // Scenario 2: N=5 geo-cluster, intense hot-key Zipfian conflict storm -> dependency cycles & Tarjan SCCs
    let s2 = run_scenario(0xE9A0_0002_2026_0002, 5, 16, 150, true, 1, None);

    // Scenario 3: N=5 geo-cluster, Replica 0 crashes mid-flight -> Explicit Prepare recovery
    let s3 = run_scenario(0xE9A0_0003_2026_0003, 5, 24, 90, true, 3, Some(65));

    // Scenario 4: N=7 wide geo-cluster, mixed contention -> Q_fast=6, Q_slow=4
    let s4 = run_scenario(0xE9A0_0004_2026_0004, 7, 32, 110, true, 2, None);

    let reports = [&s1, &s2, &s3, &s4];

    // Strict consensus safety check: ALL healthy replicas MUST converge to identical KV state!
    for (idx, r) in reports.iter().enumerate() {
        if !r.converged {
            return 0xBAD0_0000_0000_0000u64 | (idx as u64 + 1);
        }
    }

    // Strict liveness & protocol coverage checks:
    // - fast-path commits occurred
    // - slow-path commits occurred under contention
    // - nontrivial Tarjan SCC cycles (size >= 2) were resolved
    // - crash recovery committed stalled instances
    let total_fast: u64 = reports.iter().map(|r| r.fast_commits).sum();
    let total_slow: u64 = reports.iter().map(|r| r.slow_commits).sum();
    let total_sccs: u64 = reports.iter().map(|r| r.nontrivial_sccs).sum();
    let total_rec: u64 = reports.iter().map(|r| r.recoveries_committed).sum();

    if total_fast == 0 || total_slow == 0 || total_sccs == 0 || total_rec == 0 {
        return 0xBAD1_0000_0000_0000u64
            | if total_fast == 0 { 1 } else { 0 }
            | if total_slow == 0 { 2 } else { 0 }
            | if total_sccs == 0 { 4 } else { 0 }
            | if total_rec == 0 { 8 } else { 0 };
    }

    let mut payload = Vec::with_capacity(reports.len() * 64);
    for r in reports {
        payload.extend_from_slice(&r.kv_hash.to_le_bytes());
        payload.extend_from_slice(&r.total_executed.to_le_bytes());
        payload.extend_from_slice(&r.fast_commits.to_le_bytes());
        payload.extend_from_slice(&r.slow_commits.to_le_bytes());
        payload.extend_from_slice(&r.recoveries_committed.to_le_bytes());
        payload.extend_from_slice(&r.nontrivial_sccs.to_le_bytes());
        payload.extend_from_slice(&(r.max_scc_size as u64).to_le_bytes());
        payload.extend_from_slice(&r.msgs_sent.to_le_bytes());
        payload.extend_from_slice(&r.read_checksum_xor.to_le_bytes());
    }
    xxh3_64(&payload)
}
