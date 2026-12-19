//! Buffered Bε-Tree Storage Engine Benchmark Entrypoint (Wasm 3.0).

mod message;
mod node;
mod simd_ops;
mod tree;

use std::collections::BTreeMap;

use crate::tree::BeTree;
use xxhash_rust::xxh3::xxh3_64;

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline]
fn fnv_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211u64)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut tree = BeTree::new();
    let mut oracle: BTreeMap<u64, i64> = BTreeMap::new();
    let mut rng = 0xBE_72EE_2026_1218u64;

    // Phase 1: Bulk sequential + strided inserts (700 keys)
    for i in 0u64..700 {
        let k = (i.wrapping_mul(17) ^ (i >> 3)) & 0xFFFF;
        let v = (splitmix64(&mut rng) as i64) >> 16;
        tree.put(k, v);
        oracle.insert(k, v);
    }

    // Phase 2: Write-heavy workload with blind UpsertAdd deltas, random Puts, and Deletes (2800 ops)
    for step in 0u64..2800 {
        let r = splitmix64(&mut rng);
        let op_kind = r % 10;
        if op_kind < 4 {
            // Skewed hot-key blind UpsertAdd (exercises message composition without leaf reads!)
            let k = (r >> 8) % 256;
            let delta = ((r >> 24) as i64) & 0x0FFF;
            tree.upsert_add(k, delta);
            let entry = oracle.entry(k).or_insert(0);
            *entry = entry.wrapping_add(delta);
        } else if op_kind < 8 {
            // Random sparse Put
            let k = (r >> 12) % 2400;
            let v = (splitmix64(&mut rng) as i64) >> 16;
            tree.put(k, v);
            oracle.insert(k, v);
        } else {
            // Delete
            let k = (r >> 16) % 2400;
            tree.delete(k);
            oracle.remove(&k);
        }

        // Interleaved point lookup checks during active buffering!
        if (step & 63) == 63 {
            let probe = (r >> 4) % 2400;
            if tree.get(probe) != oracle.get(&probe).copied() {
                return 0xDEAD_0001_0000_0000u64 | step;
            }
        }
    }

    // Verify ALL keys in universe 0..2400 match the BTreeMap oracle bit-for-bit!
    let mut point_hash = 14695981039346656037u64;
    for k in 0u64..2400 {
        let actual = tree.get(k);
        let expected = oracle.get(&k).copied();
        if actual != expected {
            return 0xDEAD_0002_0000_0000u64 | k;
        }
        if let Some(v) = actual {
            point_hash = fnv_u64(point_hash, k);
            point_hash = fnv_u64(point_hash, v as u64);
        }
    }

    // Verify multiple range scans against oracle!
    let ranges = [(0u64, 300u64), (250u64, 950u64), (1100u64, 2399u64)];
    let mut range_hash = 14695981039346656037u64;
    for &(lo, hi) in &ranges {
        let got = tree.range_scan(lo, hi);
        let exp: Vec<(u64, i64)> = oracle.range(lo..=hi).map(|(&k, &v)| (k, v)).collect();
        if got != exp {
            return 0xDEAD_0003_0000_0000u64 | lo;
        }
        let mut raw = Vec::with_capacity(got.len() * 16);
        for (k, v) in got {
            raw.extend_from_slice(&k.to_le_bytes());
            raw.extend_from_slice(&v.to_le_bytes());
        }
        range_hash = fnv_u64(range_hash, xxh3_64(&raw));
    }

    let st = tree.collect_stats();
    if st.flushes == 0 || st.cascades == 0 || st.splits == 0 {
        return 0xDEAD_0004_0000_0000u64 | st.flushes;
    }

    let mut out = point_hash;
    out = fnv_u64(out, range_hash);
    out = fnv_u64(out, st.flushes);
    out = fnv_u64(out, st.cascades);
    out = fnv_u64(out, st.splits);
    out = fnv_u64(out, st.internal_nodes);
    out = fnv_u64(out, st.leaf_nodes);
    out = fnv_u64(out, st.total_entries);
    out = fnv_u64(out, st.buffered_msgs);
    out = fnv_u64(out, st.page_crc_xor as u64);
    out = fnv_u64(out, st.page_xxh3_xor);
    out = fnv_u64(out, st.simd_digest_xor as u64);
    out
}
