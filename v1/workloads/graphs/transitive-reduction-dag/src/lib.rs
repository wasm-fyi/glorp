#![no_std]

extern crate alloc;

mod alloc_bump;
mod dag_tr;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::dag_tr::{compute_transitive_reduction, Dag};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn build_transitive_tournament(n: usize) -> Dag {
    let mut dag = Dag::new(n);
    for u in 0..n {
        for v in (u + 1)..n {
            dag.add_edge(u, v);
        }
    }
    dag
}

fn build_divisor_poset(n: usize) -> Dag {
    // Nodes 0..n represent integers 1..=n; edge a -> b if (a+1) divides (b+1)
    let mut dag = Dag::new(n);
    for i in 1..=n {
        let mut m = i * 2;
        while m <= n {
            dag.add_edge(i - 1, m - 1);
            m += i;
        }
    }
    dag
}

fn build_random_dag(n: usize, avg_deg: usize, seed: u64) -> Dag {
    let mut rng = seed;
    let mut perm: Vec<usize> = (0..n).collect();
    for i in (1..n).rev() {
        let j = (splitmix64(&mut rng) as usize) % (i + 1);
        perm.swap(i, j);
    }
    let mut dag = Dag::new(n);
    for r in 0..(n - 1) {
        let u = perm[r];
        let rem = n - 1 - r;
        let deg = (1 + (splitmix64(&mut rng) as usize) % (avg_deg * 2)).min(rem);
        for _ in 0..deg {
            let rv = r + 1 + ((splitmix64(&mut rng) as usize) % rem);
            dag.add_edge(u, perm[rv]);
        }
    }
    dag
}

fn run_suite() -> u64 {
    let mut digest_buf = Vec::<u8>::with_capacity(8192);

    // 1. Transitive tournament K_64^DAG -> Hasse diagram must be exact 63-edge path
    let tour = build_transitive_tournament(64);
    let Some(t_res) = compute_transitive_reduction(&tour) else {
        return 0xDEAD_A001;
    };
    if !t_res.verified || t_res.reduced_edges != 63 {
        return 0xDEAD_A002;
    }
    digest_buf.extend_from_slice(&(t_res.orig_edges as u32).to_le_bytes());
    digest_buf.extend_from_slice(&(t_res.reduced_edges as u32).to_le_bytes());
    digest_buf.extend_from_slice(&(t_res.closure_pairs as u32).to_le_bytes());

    // 2. Divisor poset {1..128} -> Hasse edges are (a -> a*p) for primes p
    let div_dag = build_divisor_poset(128);
    let Some(d_res) = compute_transitive_reduction(&div_dag) else {
        return 0xDEAD_A003;
    };
    if !d_res.verified {
        return 0xDEAD_A004;
    }
    digest_buf.extend_from_slice(&(d_res.orig_edges as u32).to_le_bytes());
    digest_buf.extend_from_slice(&(d_res.reduced_edges as u32).to_le_bytes());
    digest_buf.extend_from_slice(&(d_res.closure_pairs as u32).to_le_bytes());
    for &w in &d_res.closure_words {
        digest_buf.extend_from_slice(&w.to_le_bytes());
    }

    // 3. Random sparse & dense DAGs (64, 128, 192, 256 nodes)
    let configs: [(usize, usize, u64); 4] = [
        (64, 6, 0x1010_2020_3030_4040),
        (128, 8, 0x5050_6060_7070_8080),
        (192, 9, 0x9090_A0A0_B0B0_C0C0),
        (256, 10, 0xD0D0_E0E0_F0F0_0101),
    ];

    for (idx, &(n, avg_deg, seed)) in configs.iter().enumerate() {
        let dag = build_random_dag(n, avg_deg, seed);
        let Some(res) = compute_transitive_reduction(&dag) else {
            return 0xDEAD_A100 | (idx as u64);
        };
        if !res.verified || res.reduced_edges >= res.orig_edges {
            return 0xDEAD_A200 | (idx as u64);
        }

        digest_buf.extend_from_slice(&(res.orig_edges as u32).to_le_bytes());
        digest_buf.extend_from_slice(&(res.reduced_edges as u32).to_le_bytes());
        digest_buf.extend_from_slice(&(res.closure_pairs as u32).to_le_bytes());
        for (u, nbrs) in res.reduced_adj.iter().enumerate() {
            digest_buf.extend_from_slice(&(u as u16).to_le_bytes());
            digest_buf.extend_from_slice(&(nbrs.len() as u16).to_le_bytes());
            for &v in nbrs {
                digest_buf.extend_from_slice(&(v as u16).to_le_bytes());
            }
        }
    }

    xxh3_64(&digest_buf)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    run_suite()
}
