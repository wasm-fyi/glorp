mod masstree;
mod node;

use crate::masstree::Masstree;
use std::collections::BTreeMap;
use xxhash_rust::xxh64::xxh64;

fn xorshift64(mut x: u64) -> u64 {
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    x
}

fn synth_keys() -> Vec<(Vec<u8>, u64)> {
    let mut out = Vec::with_capacity(1600);
    let mut rng = 0x517C_C1B7_2722_0A95u64;
    let buckets = ["tenant-alpha", "tenant-bravo", "tenant-charlie", "tenant-delta"];
    let paths = [
        "https://cdn.edge-prod.internal/v2/org-0012/assets/2026/12/cluster-west/shard-03/",
        "https://cdn.edge-prod.internal/v2/org-0012/assets/2026/12/cluster-east/shard-07/",
        "s3://lakehouse-analytics-warehouse/prod/events/year=2026/month=12/day=18/",
        "sql://catalog-primary/schema_orders/index_pk_customer_region_created_at/",
    ];

    // 1. Long shared-prefix URL / S3 / SQL catalog keys (40..96 bytes -> 5..12 layers)
    for i in 0..960usize {
        rng = xorshift64(rng);
        let p = paths[i & 3];
        let b = buckets[(rng as usize) & 3];
        let k = format!("{}{}/item-{:06}-{:08x}", p, b, i, (rng >> 16) as u32);
        out.push((k.into_bytes(), rng ^ (i as u64).wrapping_mul(0x9E3779B97F4A7C15)));
    }

    // 2. Strict prefix-chain keys (exact 8, 16, 24, 32-byte boundaries)
    for g in 0..40usize {
        let base = format!("pfx{:05}", g); // exactly 8 bytes!
        let chains = [
            base.clone(),
            format!("{}/partA", base),
            format!("{}/partA123", base), // 16 bytes!
            format!("{}/partA123/sub00001", base),
            format!("{}/partA123/sub00001/leafZ", base),
        ];
        for (j, s) in chains.iter().enumerate() {
            rng = xorshift64(rng);
            out.push((s.as_bytes().to_vec(), ((g as u64) << 16) | (j as u64) | (rng & 0xFFFF0000)));
        }
    }

    // 3. Short 1..8 byte inline keys & binary big-endian composite keys
    for i in 0..440usize {
        rng = xorshift64(rng);
        let len = 2 + (i % 7);
        let mut k = Vec::with_capacity(len);
        for b in 0..len {
            let ch = b'a' + (((rng >> (b * 5)) % 26) as u8);
            k.push(ch);
        }
        out.push((k, rng));
    }

    out
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let items = synth_keys();
    let mut tree = Masstree::new();
    let mut oracle: BTreeMap<Vec<u8>, u64> = BTreeMap::new();

    // Phase 1: Insert all keys
    for (k, v) in &items {
        let prev_t = tree.insert(k, *v);
        let prev_o = oracle.insert(k.clone(), *v);
        if prev_t != prev_o {
            return 0xDEAD_0001;
        }
    }
    if tree.len != oracle.len() {
        return 0xDEAD_0002;
    }

    // Phase 2: Overwrite 320 keys & remove 220 keys
    for i in (0..items.len()).step_by(5) {
        let k = &items[i].0;
        let new_v = items[i].1.rotate_left(19) ^ 0xA5A5_5A5A_1234_5678;
        let prev_t = tree.insert(k, new_v);
        let prev_o = oracle.insert(k.clone(), new_v);
        if prev_t != prev_o {
            return 0xDEAD_0003;
        }
    }
    for i in (2..items.len()).step_by(7) {
        let k = &items[i].0;
        let rm_t = tree.remove(k);
        let rm_o = oracle.remove(k);
        if rm_t != rm_o {
            return 0xDEAD_0004;
        }
    }
    if tree.len != oracle.len() {
        return 0xDEAD_0005;
    }

    // Phase 3: Point-lookup verify every single inserted key (live + deleted) + 128 absent keys
    let mut hash = 0xCBF2_9CE4_8422_2325u64;
    for (idx, (k, _)) in items.iter().enumerate() {
        let got = tree.get(k);
        let exp = oracle.get(k).copied();
        if got != exp {
            return 0xDEAD_1000 | (idx as u64);
        }
        hash ^= got.unwrap_or(0xBAD0_0000) ^ xxh64(k, 0x777);
        hash = hash.wrapping_mul(0x100_0000_01B3);
    }

    for m in 0..128u64 {
        let miss = format!("missing/prefix/key/{:08x}", m);
        if tree.get(miss.as_bytes()).is_some() {
            return 0xDEAD_2000 | m;
        }
    }

    // Phase 4: Lexicographic range scans cross-checked against BTreeMap::range
    let mut scan_buf = Vec::with_capacity(32);
    let probes: [&[u8]; 6] = [
        b"a",
        b"https://cdn.edge-prod.internal/v2/org-0012/assets/2026/12/cluster-east/",
        b"https://cdn.edge-prod.internal/v2/org-0012/assets/2026/12/cluster-west/",
        b"pfx00010",
        b"s3://lakehouse-analytics-warehouse/",
        b"sql://catalog-primary/",
    ];
    for (pi, start) in probes.iter().enumerate() {
        tree.scan_from(start, 24, &mut scan_buf);
        let expected: Vec<(Vec<u8>, u64)> = oracle
            .range(start.to_vec()..)
            .take(24)
            .map(|(k, v)| (k.clone(), *v))
            .collect();
        if scan_buf != expected {
            return 0xDEAD_3000 | (pi as u64);
        }
        for (k, v) in &scan_buf {
            hash ^= xxh64(k, *v);
            hash = hash.wrapping_mul(0x100_0000_01B3);
        }
    }

    hash ^= (tree.len as u64)
        ^ ((tree.layers_created as u64) << 16)
        ^ ((tree.splits as u64) << 32)
        ^ ((tree.nodes.len() as u64) << 48);
    hash
}
