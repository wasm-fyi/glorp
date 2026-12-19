mod mbr;
mod split;
mod xtree;

use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::xxh64;

use mbr::{Mbr16, DIM};
use xtree::{XNode, XTree};

fn fnv_mix(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = ChaCha8Rng::seed_from_u64(0x5854_7265_6532_3036);
    let mut tree = XTree::new();

    const N_OBJS: usize = 720;
    let mut boxes = Vec::with_capacity(N_OBJS);

    // High-dimensional clustered + overlapping boxes designed to trigger X-Tree supernodes
    for id in 0..N_OBJS {
        let cluster = (id % 8) as f32;
        let mut lo = [0.0f32; DIM];
        let mut hi = [0.0f32; DIM];
        for d in 0..DIM {
            let u1 = (rng.next_u32() & 0xFFFF) as f32 / 65535.0;
            let u2 = (rng.next_u32() & 0xFFFF) as f32 / 65535.0;
            let center = if (id & 3) == 0 {
                cluster * 12.0 + u1 * 18.0
            } else {
                u1 * 100.0
            };
            let span = 2.0 + u2 * 14.0;
            lo[d] = center;
            hi[d] = center + span;
        }
        let m = Mbr16::from_bounds(lo, hi);
        boxes.push(m);
        tree.insert(m, id as u32);
    }

    let mut checksum = 14695981039346656037u64;
    checksum = fnv_mix(checksum, tree.supernode_expansions as u64);
    checksum = fnv_mix(checksum, tree.topo_splits as u64);
    checksum = fnv_mix(checksum, tree.regular_splits as u64);

    // Verify supernode existence & quantized SIMD digest across directory nodes
    let mut max_mult = 1usize;
    for node in &tree.nodes {
        if let XNode::Dir { entries, super_mult } = node {
            if *super_mult > max_mult {
                max_mult = *super_mult;
            }
            for e in entries {
                checksum = fnv_mix(checksum, e.mbr.quantized_digest() as u64);
            }
        }
    }
    checksum = fnv_mix(checksum, max_mult as u64);

    // 1. 16D Window Range Queries + exact linear scan cross-check
    let mut hits = Vec::new();
    for q in 0..48u32 {
        let mut qlo = [0.0f32; DIM];
        let mut qhi = [0.0f32; DIM];
        for d in 0..DIM {
            let base = ((rng.next_u32() & 0xFFFF) as f32 / 65535.0) * 80.0;
            qlo[d] = base;
            qhi[d] = base + 28.0;
        }
        let qmbr = Mbr16::from_bounds(qlo, qhi);
        hits.clear();
        tree.range_query(&qmbr, &mut hits);
        hits.sort_unstable();

        if q < 12 {
            let mut brute = Vec::new();
            for (id, b) in boxes.iter().enumerate() {
                if b.intersects(&qmbr) {
                    brute.push(id as u32);
                }
            }
            if hits != brute {
                return 0xDEAD0001u64 ^ (q as u64);
            }
        }

        let bytes = bytemuck::cast_slice::<u32, u8>(&hits);
        let h = xxh64(bytes, 0x9E3779B97F4A7C15 ^ (q as u64));
        checksum = fnv_mix(checksum, h);
    }

    // 2. 16D Best-First k-NN Queries + exact linear oracle check
    for q in 0..32u32 {
        let mut pt = [0.0f32; DIM];
        for d in 0..DIM {
            pt[d] = ((rng.next_u32() & 0xFFFF) as f32 / 65535.0) * 100.0;
        }
        let knn = tree.knn_query(&pt, 8);
        if knn.len() != 8 {
            return 0xDEAD0002u64;
        }
        if q < 8 {
            let mut all_d: Vec<(u32, f32)> = boxes
                .iter()
                .enumerate()
                .map(|(id, b)| (id as u32, b.mindist_sq(&pt)))
                .collect();
            all_d.sort_by(|a, b| a.1.total_cmp(&b.1).then_with(|| a.0.cmp(&b.0)));
            for i in 0..8 {
                if knn[i].0 != all_d[i].0 {
                    return 0xDEAD0003u64 ^ (q as u64);
                }
            }
        }
        for &(id, dist_sq) in &knn {
            checksum = fnv_mix(checksum, ((id as u64) << 32) | (dist_sq.to_bits() as u64));
        }
    }

    checksum
}
