mod consistent_hash;
mod lru_pool;

use consistent_hash::{jump_consistent_hash, select_hrw_candidates, PopNode};
use crc32fast::Hasher as Crc32Hasher;
use lru_pool::PopIsolatePool;
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "env")]
extern "C" {
    fn sched_find_slot_tail(slots_ptr: i32, num_slots: i32, tenant_id: i32) -> i32;
    fn sched_select_pop_tail(cand_ptr: i32, num_cands: i32, req_mem: i32) -> i32;
}

#[repr(C)]
#[derive(Clone, Copy)]
struct CandidateEval {
    pop_id: i32,
    free_mem: i32,
    warm_flag: i32,
}

#[derive(Clone, Copy)]
struct TenantSpec {
    id: i32,
    mem_kb: u32,
    cold_boot_us: u32,
    exec_us: u32,
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    const NUM_POPS: usize = 32;
    const NUM_TENANTS: usize = 512;
    const NUM_REQUESTS: usize = 20_000;

    let mut rng: u64 = 0x517c_c1b7_2722_0a95;

    let mut pops: Vec<PopNode> = (0..NUM_POPS)
        .map(|i| PopNode {
            id: (i + 1) as u16,
            region: (i % 4) as u8,
            healthy: true,
            weight: 100 + ((i % 5) as u16) * 20,
        })
        .collect();

    let mut pools: Vec<PopIsolatePool> = (0..NUM_POPS)
        .map(|i| {
            // Heterogeneous PoP memory budgets: 128 MiB .. 256 MiB
            let cap_mb = 128 + (i % 4) * 42;
            PopIsolatePool::new((cap_mb * 1024) as u32)
        })
        .collect();

    let tenants: Vec<TenantSpec> = (0..NUM_TENANTS)
        .map(|i| {
            let r = splitmix64(&mut rng);
            let mem_kb = 2048 + ((r % 24) as u32) * 2048; // 2 MiB .. 50 MiB
            let cold_boot_us = 1200 + ((r >> 12) % 6000) as u32;
            let exec_us = 150 + ((r >> 24) % 900) as u32;
            TenantSpec {
                id: (i + 1) as i32,
                mem_kb,
                cold_boot_us,
                exec_us,
            }
        })
        .collect();

    let mut crc = Crc32Hasher::new();
    let mut total_latency_us: u64 = 0;
    let mut spilled_routes: u64 = 0;
    let mut rejected_routes: u64 = 0;

    let mut cands_buf = [CandidateEval {
        pop_id: 0,
        free_mem: 0,
        warm_flag: 0,
    }; 6];

    for tick in 1..=(NUM_REQUESTS as u64) {
        // Simulate transient PoP drain / recovery waves
        if tick == 6000 {
            pops[3].healthy = false;
            pops[17].healthy = false;
        } else if tick == 12000 {
            pops[3].healthy = true;
            pops[17].healthy = true;
            pops[9].healthy = false;
        } else if tick == 16000 {
            pops[9].healthy = true;
        }

        // Periodic idle TTL sweep
        if tick % 500 == 0 {
            for pool in &mut pools {
                pool.sweep_idle(tick, 1800);
            }
        }

        let r = splitmix64(&mut rng);
        // Zipf-like skew: 75% hot tenants (0..64), 25% long tail (0..512)
        let tenant_idx = if (r & 3) != 0 {
            ((r >> 8) as usize) % 64
        } else {
            ((r >> 8) as usize) % NUM_TENANTS
        };
        let t = tenants[tenant_idx];
        let client_region = ((r >> 20) & 3) as u8;
        let route_key = jump_consistent_hash(r, 1024) as u64;

        let hrw = select_hrw_candidates(&pops, t.id as u32, route_key, client_region, 6);
        let n_cands = hrw.len();
        let mut warm_slots = [-1i32; 6];

        for (ci, &(pop_idx, _score)) in hrw.iter().enumerate() {
            let pool = &pools[pop_idx];
            let slot = if pool.resident_ids.is_empty() {
                -1
            } else {
                unsafe {
                    sched_find_slot_tail(
                        pool.resident_ids.as_ptr() as i32,
                        pool.resident_ids.len() as i32,
                        t.id,
                    )
                }
            };
            warm_slots[ci] = slot;
            cands_buf[ci] = CandidateEval {
                pop_id: pop_idx as i32,
                free_mem: pool.free_kb() as i32,
                warm_flag: if slot >= 0 { 1 } else { 0 },
            };
        }

        let packed = unsafe {
            sched_select_pop_tail(
                cands_buf.as_ptr() as i32,
                n_cands as i32,
                t.mem_kb as i32,
            )
        };
        let chosen_ci = (packed & 0xff) as usize;
        let chosen_pop = hrw[chosen_ci].0;
        let chosen_slot = warm_slots[chosen_ci];
        if chosen_ci > 0 {
            spilled_routes += 1;
        }

        if chosen_slot >= 0 {
            pools[chosen_pop].touch_slot(chosen_slot as usize, tick);
            total_latency_us += t.exec_us as u64;
        } else if pools[chosen_pop].admit_isolate(t.id, t.mem_kb, tick) {
            total_latency_us += (t.cold_boot_us + t.exec_us) as u64;
        } else {
            rejected_routes += 1;
        }

        if (tick & 63) == 0 {
            let rec = ((chosen_pop as u32) << 16) | (t.id as u32);
            crc.update(&rec.to_le_bytes());
        }
    }

    let mut summary = Vec::with_capacity(NUM_POPS * 4 + 4);
    for pool in &pools {
        assert!(pool.used_kb <= pool.cap_kb);
        let active_sum: u64 = pool
            .entries
            .iter()
            .filter(|e| e.active)
            .map(|e| (e.tenant_id as u64).wrapping_mul(e.hits as u64))
            .sum();
        summary.push(pool.warm_hits);
        summary.push(pool.cold_boots);
        summary.push(pool.evictions);
        summary.push((pool.used_kb as u64) ^ active_sum);
    }
    summary.push(total_latency_us);
    summary.push(spilled_routes);
    summary.push(rejected_routes);
    summary.push(crc.finalize() as u64);

    let bytes = unsafe {
        core::slice::from_raw_parts(summary.as_ptr() as *const u8, summary.len() * 8)
    };
    xxh64(bytes, 0x243f_6a88_85a3_08d3)
}
