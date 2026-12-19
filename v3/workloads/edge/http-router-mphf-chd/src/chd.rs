use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_128;
use xxhash_rust::xxh64::xxh64;

use crate::mem64;
use crate::routes::RouteEntry;

const FP_SEED: u64 = 0x9E37_79B9_7F4A_7C15;

#[derive(Clone, Copy)]
struct RouteHashes {
    g1: u32,
    g2: u32,
    fp64: u64,
    idx: u32,
}

#[inline]
fn hash_route(path: &[u8], num_buckets: u32, m: u32) -> (u32, u32, u32, u64) {
    let h128 = xxh3_128(path);
    let lo = h128 as u64;
    let hi = (h128 >> 64) as u64;
    let bucket = (lo % (num_buckets as u64)) as u32;
    let g1 = ((lo >> 32) % (m as u64)) as u32;
    // Guarantee 1 <= g2 < m so (g1 + d * g2) % m visits every slot when m is prime
    let g2 = 1 + ((hi % ((m - 1) as u64)) as u32);
    let fp64 = xxh64(path, FP_SEED);
    (bucket, g1, g2, fp64)
}

#[inline]
fn displace_slot(g1: u32, g2: u32, seed: u32, m: u32) -> u32 {
    // Split displacement into d0, d1 so single seed encodes two independent probe steps
    let d = seed as u64;
    let step = (d.wrapping_mul(g2 as u64)).wrapping_add((d >> 8).wrapping_mul(d & 0xFF));
    ((g1 as u64).wrapping_add(step) % (m as u64)) as u32
}

pub struct ChdRouter {
    pub num_routes: u32,
    pub num_buckets: u32,
    pub max_seed: u32,
    pub total_probes: u64,
}

impl ChdRouter {
    pub fn build(routes: &[RouteEntry], lambda: usize) -> Self {
        let m = routes.len() as u32;
        let num_buckets = ((routes.len() + lambda - 1) / lambda) as u32;
        mem64::reset();

        // 1. Group routes into B buckets
        let mut buckets: Vec<SmallVec<[RouteHashes; 6]>> = vec![SmallVec::new(); num_buckets as usize];
        for (idx, r) in routes.iter().enumerate() {
            let (b, g1, g2, fp64) = hash_route(r.path.as_bytes(), num_buckets, m);
            buckets[b as usize].push(RouteHashes {
                g1,
                g2,
                fp64,
                idx: idx as u32,
            });
        }

        // 2. Sort bucket IDs by descending bucket size (CHD core heuristic)
        let mut order: Vec<u32> = (0..num_buckets).collect();
        order.sort_unstable_by(|&a, &b| {
            buckets[b as usize]
                .len()
                .cmp(&buckets[a as usize].len())
                .then_with(|| a.cmp(&b))
        });

        // Occupancy bitset (using u64 words)
        let word_count = (m as usize + 63) / 64;
        let mut occupied = vec![0u64; word_count];
        let mut candidate_slots: SmallVec<[u32; 16]> = SmallVec::new();
        let mut max_seed: u32 = 0;
        let mut total_probes: u64 = 0;

        for &b_id in &order {
            let items = &buckets[b_id as usize];
            if items.is_empty() {
                mem64::store_seed(b_id, 0);
                continue;
            }

            let mut seed: u32 = 0;
            loop {
                total_probes += 1;
                candidate_slots.clear();
                let mut ok = true;

                for item in items.iter() {
                    let s = displace_slot(item.g1, item.g2, seed, m);
                    let w = (s >> 6) as usize;
                    let bit = 1u64 << (s & 63);
                    if (occupied[w] & bit) != 0 || candidate_slots.contains(&s) {
                        ok = false;
                        break;
                    }
                    candidate_slots.push(s);
                }

                if ok {
                    for (k, &s) in candidate_slots.iter().enumerate() {
                        let w = (s >> 6) as usize;
                        let bit = 1u64 << (s & 63);
                        occupied[w] |= bit;

                        let item = items[k];
                        let route = &routes[item.idx as usize];
                        mem64::store_slot(s, item.fp64, route.target_id, route.status_code);
                    }
                    mem64::store_seed(b_id, seed);
                    if seed > max_seed {
                        max_seed = seed;
                    }
                    break;
                }

                seed = seed.wrapping_add(1);
                if seed > 2_000_000 {
                    panic!("CHD displacement failed to find seed");
                }
            }
        }

        ChdRouter {
            num_routes: m,
            num_buckets,
            max_seed,
            total_probes,
        }
    }

    #[inline]
    pub fn lookup(&self, path: &[u8]) -> Option<(u32, u16)> {
        let (b, g1, g2, fp64) = hash_route(path, self.num_buckets, self.num_routes);
        let seed = mem64::load_seed(b);
        let slot = displace_slot(g1, g2, seed, self.num_routes);
        mem64::probe_slot(slot, fp64)
    }
}
