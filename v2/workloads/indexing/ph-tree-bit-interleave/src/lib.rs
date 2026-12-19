mod ph_tree;

use ph_tree::{dist_sq_point, PhTree, Point};
use rustc_hash::FxHashMap;
use xxhash_rust::xxh3::xxh3_64;

#[inline]
fn fnv64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211u64)
}

#[inline]
fn xorshift32(s: &mut u32) -> u32 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    x
}

fn make_point(rng: &mut u32, cluster: u32) -> Point {
    let cx = ((cluster * 131071) & 0xFFFFF) as u32;
    let cy = ((cluster * 262139) & 0xFFFFF) as u32;
    let cz = ((cluster * 393209) & 0xFFFFF) as u32;
    let ct = ((cluster * 524287) & 0xFFFFF) as u32;

    let spread = if (cluster & 3) == 0 { 4096u32 } else { 65536u32 };
    [
        cx.wrapping_add(xorshift32(rng) % spread) & 0x00FFFFFF,
        cy.wrapping_add(xorshift32(rng) % spread) & 0x00FFFFFF,
        cz.wrapping_add(xorshift32(rng) % spread) & 0x00FFFFFF,
        ct.wrapping_add(xorshift32(rng) % spread) & 0x00FFFFFF,
    ]
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = 0x20261218u32;
    let mut tree = PhTree::new();
    let mut ref_map: FxHashMap<Point, u64> = FxHashMap::default();

    const N_POINTS: usize = 2048;
    let mut pts: Vec<(Point, u64)> = Vec::with_capacity(N_POINTS);

    for i in 0..N_POINTS {
        let cluster = (i % 16) as u32;
        let pt = make_point(&mut rng, cluster);
        let mut raw = [0u8; 20];
        raw[0..4].copy_from_slice(&pt[0].to_le_bytes());
        raw[4..8].copy_from_slice(&pt[1].to_le_bytes());
        raw[8..12].copy_from_slice(&pt[2].to_le_bytes());
        raw[12..16].copy_from_slice(&pt[3].to_le_bytes());
        raw[16..20].copy_from_slice(&(i as u32).to_le_bytes());
        let val = xxh3_64(&raw);

        tree.insert(pt, val);
        ref_map.insert(pt, val);
        pts.push((pt, val));
    }

    if tree.len() != ref_map.len() {
        return 0xDEAD0001u64;
    }

    let mut h = 14695981039346656037u64;
    h = fnv64(h, tree.len() as u64);
    h = fnv64(h, tree.node_count() as u64);

    // 1. Exact point lookup verification
    for (pt, expected) in &ref_map {
        match tree.get(*pt) {
            Some(v) if v == *expected => {
                h = fnv64(h, v);
            }
            _ => return 0xDEAD0002u64,
        }
    }

    // 2. Hyper-rectangle window queries cross-checked against linear scan
    let mut hits = Vec::new();
    for q in 0..32u32 {
        let center = pts[(q as usize * 61) % pts.len()].0;
        let half = 12000u32 + (q % 5) * 8000u32;
        let q_min = [
            center[0].saturating_sub(half),
            center[1].saturating_sub(half),
            center[2].saturating_sub(half),
            center[3].saturating_sub(half),
        ];
        let q_max = [
            center[0].saturating_add(half),
            center[1].saturating_add(half),
            center[2].saturating_add(half),
            center[3].saturating_add(half),
        ];

        tree.range_query(q_min, q_max, &mut hits);
        let mut tree_xor = 0u64;
        for &(_, v) in &hits {
            tree_xor ^= v;
        }

        let mut ref_cnt = 0usize;
        let mut ref_xor = 0u64;
        for (pt, &v) in &ref_map {
            if pt[0] >= q_min[0]
                && pt[0] <= q_max[0]
                && pt[1] >= q_min[1]
                && pt[1] <= q_max[1]
                && pt[2] >= q_min[2]
                && pt[2] <= q_max[2]
                && pt[3] >= q_min[3]
                && pt[3] <= q_max[3]
            {
                ref_cnt += 1;
                ref_xor ^= v;
            }
        }

        if hits.len() != ref_cnt || tree_xor != ref_xor {
            return 0xDEAD0003u64 | (q as u64);
        }
        h = fnv64(h, hits.len() as u64);
        h = fnv64(h, tree_xor);
    }

    // 3. 4D K-Nearest Neighbor queries (k = 8) cross-checked against brute-force distances
    for q in 0..16u32 {
        let center = make_point(&mut rng, q % 16);
        let knn = tree.knn_query(center, 8);
        let mut ref_dists: Vec<u128> = ref_map
            .keys()
            .map(|&pt| dist_sq_point(center, pt))
            .collect();
        ref_dists.sort_unstable();

        if knn.len() != 8 {
            return 0xDEAD0004u64 | (q as u64);
        }
        for i in 0..8 {
            if knn[i].0 != ref_dists[i] {
                return 0xDEAD0005u64 | (q as u64);
            }
            h = fnv64(h, knn[i].0 as u64);
            h = fnv64(h, knn[i].2);
        }
    }

    // 4. Delete 256 points and verify structural collapse + remaining lookups
    let mut del_keys: Vec<Point> = ref_map.keys().copied().take(256).collect();
    del_keys.sort_unstable();
    for pt in &del_keys {
        let old = ref_map.remove(pt);
        if tree.remove(*pt) != old {
            return 0xDEAD0006u64;
        }
    }
    for pt in &del_keys {
        if tree.get(*pt).is_some() {
            return 0xDEAD0007u64;
        }
    }
    for (pt, expected) in &ref_map {
        if tree.get(*pt) != Some(*expected) {
            return 0xDEAD0008u64;
        }
    }
    h = fnv64(h, tree.len() as u64);
    h = fnv64(h, tree.node_count() as u64);

    h
}
