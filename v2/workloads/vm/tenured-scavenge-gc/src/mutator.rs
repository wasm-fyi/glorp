use crate::heap::*;
use crate::scavenge::{alloc_young, minor_scavenge};

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

// Simulates a realistic mutator creating long-lived tenured registries,
// ephemeral AST/closure garbage in Eden, and cross-generational write barriers.
pub fn run_mutator_workload(heap: &mut GcHeap) -> u64 {
    let mut rng: u64 = 0x243f6a8885a308d3;
    let mut checksum: u64 = 14695981039346656037;

    // Build 32 persistent root nodes (each with 4 slots)
    for i in 0..32usize {
        let node = alloc_young(heap, 4, (i as u32) + 1, splitmix64(&mut rng));
        heap.roots.push(node);
    }

    // Warmup cycles to tenure the persistent spine into Old space
    for cycle in 0..5u64 {
        for r_idx in 0..32usize {
            let root = heap.roots[r_idx];
            let leaf = alloc_young(heap, 2, 100 + (r_idx as u32), cycle ^ splitmix64(&mut rng));
            heap.write_slot(root, (cycle as usize) & 3, leaf);
        }
        // Allocate ephemeral nursery garbage that dies immediately
        for g in 0..320u64 {
            let _dead = alloc_young(heap, 3, 999, g ^ splitmix64(&mut rng));
        }
        minor_scavenge(heap);
    }

    // Main allocation + cross-generational mutation phase (48 episodes)
    for ep in 0..48u64 {
        // Build temporary mini-DAGs in Eden; attach some to long-lived Old roots
        for k in 0..280u64 {
            let r = splitmix64(&mut rng);
            let nslots = ((r & 3) as u8) + 1;
            let obj = alloc_young(heap, nslots, ((r >> 4) & 0xFF) as u32, r);

            if (k & 7) == 0 {
                let child = alloc_young(heap, 2, 55, r.rotate_left(13));
                heap.write_slot(obj, 0, child);
            }

            // Cross-generational write barrier: Old root -> Young child
            if (k % 19) == 0 {
                let root_idx = ((r >> 12) as usize) % heap.roots.len();
                let root = heap.roots[root_idx];
                let slot = ((r >> 20) as usize) & 3;
                heap.write_slot(root, slot, obj);
            }
        }

        // Periodically replace a root or verify reachable graph payloads
        if (ep & 3) == 3 {
            let idx = (ep as usize) % heap.roots.len();
            let old_root = heap.roots[idx];
            let p = heap.read_payload(old_root);
            checksum = checksum.wrapping_mul(1099511628211) ^ p;
            let new_child = alloc_young(heap, 2, 777, p ^ ep);
            heap.write_slot(old_root, 1, new_child);
        }
    }

    minor_scavenge(heap);

    // Traverse all live roots + 1-hop children to verify integrity
    for i in 0..heap.roots.len() {
        let r = heap.roots[i];
        checksum = checksum.wrapping_mul(1099511628211) ^ heap.read_payload(r);
        for s in 0..4usize {
            let c = heap.read_slot(r, s);
            if c != NULL_REF {
                checksum = checksum.wrapping_mul(1099511628211) ^ heap.read_payload(c);
            }
        }
    }

    checksum
}
