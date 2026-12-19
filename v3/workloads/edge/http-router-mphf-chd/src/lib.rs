pub mod chd;
pub mod mem64;
pub mod routes;

use crate::chd::ChdRouter;
use crate::routes::generate_cdn_routes;

#[inline]
fn fnv_mix(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(0x100000001b3)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let routes = generate_cdn_routes();
    // Build zero-collision minimal perfect hash table (lambda = 4 -> ~2,561 buckets for 10,243 routes)
    let router = ChdRouter::build(&routes, 4);

    let mut h: u64 = 0xcbf29ce484222325;
    h = fnv_mix(h, router.num_routes as u64);
    h = fnv_mix(h, router.num_buckets as u64);
    h = fnv_mix(h, router.max_seed as u64);
    h = fnv_mix(h, router.total_probes);

    // 1. Verify O(1) zero-collision lookup across all 10,243 static routes
    for r in &routes {
        match router.lookup(r.path.as_bytes()) {
            Some((tid, status)) => {
                if tid != r.target_id || status != r.status_code {
                    panic!("MPHF target mismatch");
                }
                h = fnv_mix(h, ((tid as u64) << 16) | (status as u64));
            }
            None => panic!("MPHF false negative"),
        }
    }

    // 2. Verify 2,048 non-existent routes return None (404) via 64-bit fingerprint check
    let mut misses: u64 = 0;
    for k in 0..2048u32 {
        let probe = format!("/unknown/edge/route-404-{:05}", k);
        if router.lookup(probe.as_bytes()).is_none() {
            misses += 1;
        }
    }
    if misses != 2048 {
        panic!("Unexpected 404 false positive");
    }

    h = fnv_mix(h, misses);
    h = fnv_mix(h, mem64::sum_slots(router.num_routes));
    h
}
