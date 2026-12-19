pub mod forest;
pub mod mem64;
pub mod search;
pub mod simd_dist;

use bytemuck::cast_slice;
use rand::{Rng, SeedableRng};
use rand_chacha::ChaCha8Rng;
use rustc_hash::FxHashSet;
use xxhash_rust::xxh64::xxh64;

use crate::forest::AnnoyForest;
use crate::mem64::DIM;
use crate::search::SearchScratch;
use crate::simd_dist::{normalize_in_place, sqdist_relaxed};

#[inline]
fn fnv_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

fn synth_normal(rng: &mut ChaCha8Rng) -> f32 {
    let a: f32 = rng.gen();
    let b: f32 = rng.gen();
    let c: f32 = rng.gen();
    let d: f32 = rng.gen();
    a + b + c + d - 2.0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    mem64::reset_slab();

    const NUM_VECS: usize = 3072;
    const NUM_CLUSTERS: usize = 24;
    const NUM_TREES: usize = 10;
    const NUM_QUERIES: usize = 100;

    let mut rng = ChaCha8Rng::seed_from_u64(0x2026_1218_A110_7001);

    let mut centroids = vec![[0.0f32; DIM]; NUM_CLUSTERS];
    for c in centroids.iter_mut() {
        for x in c.iter_mut() {
            *x = synth_normal(&mut rng);
        }
        normalize_in_place(c);
    }

    let mut vectors = vec![[0.0f32; DIM]; NUM_VECS];
    for (i, v) in vectors.iter_mut().enumerate() {
        let c = &centroids[i % NUM_CLUSTERS];
        for d in 0..DIM {
            v[d] = c[d] + 0.30 * synth_normal(&mut rng);
        }
        normalize_in_place(v);
        mem64::write_slot(i as i32, v);
    }

    let forest = AnnoyForest::build(&vectors, NUM_TREES, &mut rng);
    let mut scratch = SearchScratch::new(NUM_VECS);

    let mut digest = 14695981039346656037u64;
    digest = fnv_u64(digest, forest.leaf_count as u64);
    digest = fnv_u64(digest, forest.split_count as u64);
    digest = fnv_u64(digest, mem64::total_nodes() as u64);

    let mut total_cands = 0usize;
    let mut recall_hits = 0usize;

    for q in 0..NUM_QUERIES {
        let c = &centroids[q % NUM_CLUSTERS];
        let mut qvec = [0.0f32; DIM];
        for d in 0..DIM {
            qvec[d] = c[d] + 0.25 * synth_normal(&mut rng);
        }
        normalize_in_place(&mut qvec);

        let (hits, cands) = scratch.query_knn(&forest, &qvec, 10, 320);
        total_cands += cands;

        // Verify recall@10 against exact scan on first 16 queries
        if q < 16 {
            let mut exact: Vec<(f32, u32)> = vectors
                .iter()
                .enumerate()
                .map(|(idx, v)| (sqdist_relaxed(&qvec, v), idx as u32))
                .collect();
            exact.select_nth_unstable_by(10, |a, b| a.0.total_cmp(&b.0));
            let gt: FxHashSet<u32> = exact[..10].iter().map(|&(_, id)| id).collect();
            for h in &hits {
                if gt.contains(&h.id) {
                    recall_hits += 1;
                }
            }
        }

        let ids: Vec<u32> = hits.iter().map(|h| h.id).collect();
        let dists: Vec<f32> = hits.iter().map(|h| h.dist_sq).collect();
        let h_ids = xxh64(cast_slice(&ids), 0x414E_4E4F_5900 + q as u64);
        let h_dists = xxh64(cast_slice(&dists), 0x4449_5354_0000 + q as u64);
        digest = fnv_u64(digest, h_ids ^ h_dists ^ (cands as u64));
    }

    digest = fnv_u64(digest, total_cands as u64);
    digest = fnv_u64(digest, recall_hits as u64);
    digest
}
