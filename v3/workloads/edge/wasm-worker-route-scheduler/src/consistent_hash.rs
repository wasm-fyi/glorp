use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_64_with_seed;
use xxhash_rust::xxh64::xxh64;

#[derive(Clone, Copy)]
pub struct PopNode {
    pub id: u16,
    pub region: u8,
    pub healthy: bool,
    pub weight: u16,
}

/// Google Jump Consistent Hash for uniform shard assignment.
pub fn jump_consistent_hash(mut key: u64, num_buckets: usize) -> usize {
    let mut b: i64 = -1;
    let mut j: i64 = 0;
    let n = num_buckets as i64;
    while j < n {
        b = j;
        key = key.wrapping_mul(2862933555777941757).wrapping_add(1);
        let denom = ((key >> 33) + 1) as f64;
        j = (((b + 1) as f64) * ((1i64 << 31) as f64) / denom) as i64;
    }
    b as usize
}

/// Rendezvous (Highest Random Weight) top-K candidate PoP selection with regional affinity.
pub fn select_hrw_candidates(
    pops: &[PopNode],
    tenant_id: u32,
    route_hash: u64,
    client_region: u8,
    k: usize,
) -> SmallVec<[(usize, u64); 6]> {
    let mut scored: SmallVec<[(usize, u64); 32]> = SmallVec::new();
    let mut key_buf = [0u8; 12];
    key_buf[0..4].copy_from_slice(&tenant_id.to_le_bytes());
    key_buf[4..12].copy_from_slice(&route_hash.to_le_bytes());
    let base_hash = xxh3_64_with_seed(&key_buf, 0x9e37_79b9_7f4a_7c15);

    for (idx, pop) in pops.iter().enumerate() {
        if !pop.healthy {
            continue;
        }
        let mut h = xxh64(&pop.id.to_le_bytes(), base_hash ^ ((pop.weight as u64) << 16));
        if pop.region == client_region {
            // Boost score for local-region PoP affinity
            h = h.saturating_add(0x2800_0000_0000_0000);
        }
        scored.push((idx, h));
    }

    // Partial selection sort for top-K without full sort allocation
    let limit = k.min(scored.len());
    for i in 0..limit {
        let mut best = i;
        for j in (i + 1)..scored.len() {
            if scored[j].1 > scored[best].1 {
                best = j;
            }
        }
        if best != i {
            scored.swap(i, best);
        }
    }

    let mut out: SmallVec<[(usize, u64); 6]> = SmallVec::new();
    for i in 0..limit {
        out.push(scored[i]);
    }
    out
}
