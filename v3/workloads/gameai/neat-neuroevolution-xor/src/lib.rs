mod genome;
mod innovation;
mod phenotype;
mod species;

use species::{run_neat_task, TaskBatch};
use xxhash_rust::xxh64::xxh64;

#[inline]
fn hash_stats(acc: &mut Vec<u8>, st: &species::EvolutionStats) {
    let q_fit = (st.best_fitness * 10_000.0) as i64;
    let q_w = (st.best_weight_sum * 10_000.0) as i64;
    acc.extend_from_slice(&q_fit.to_le_bytes());
    acc.extend_from_slice(&st.best_nodes.to_le_bytes());
    acc.extend_from_slice(&st.best_enabled_conns.to_le_bytes());
    acc.extend_from_slice(&st.num_species.to_le_bytes());
    acc.extend_from_slice(&st.generations_run.to_le_bytes());
    acc.extend_from_slice(&st.total_innovations.to_le_bytes());
    acc.extend_from_slice(&q_w.to_le_bytes());
    for &p in &st.predictions {
        let qp = (p * 10_000.0) as i32;
        acc.extend_from_slice(&qp.to_le_bytes());
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest_buf: Vec<u8> = Vec::with_capacity(512);

    // Task 1: Classic 2-input XOR (4 truth-table patterns in 1 SIMD batch)
    let xor_in: [[[f32; 4]; 2]; 1] = [[
        [0.0, 0.0, 1.0, 1.0],
        [0.0, 1.0, 0.0, 1.0],
    ]];
    let xor_slices: [&[[f32; 4]]; 1] = [&xor_in[0]];
    let xor_tgt: [[f32; 4]; 1] = [[0.0, 1.0, 1.0, 0.0]];
    let xor_task = TaskBatch {
        inputs4: &xor_slices,
        targets4: &xor_tgt,
        max_score: 4.0,
    };
    let st1 = run_neat_task(2, 90, 45, 0x4E45_4154_584F_5231, &xor_task);
    hash_stats(&mut digest_buf, &st1);

    // Task 2: 3-input Even Parity (8 truth-table patterns in 2x4 SIMD batches)
    let par_in_b0: [[f32; 4]; 3] = [
        [0.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, 1.0, 1.0],
        [0.0, 1.0, 0.0, 1.0],
    ];
    let par_in_b1: [[f32; 4]; 3] = [
        [1.0, 1.0, 1.0, 1.0],
        [0.0, 0.0, 1.0, 1.0],
        [0.0, 1.0, 0.0, 1.0],
    ];
    let par_slices: [&[[f32; 4]]; 2] = [&par_in_b0, &par_in_b1];
    let par_tgt: [[f32; 4]; 2] = [[0.0, 1.0, 1.0, 0.0], [1.0, 0.0, 0.0, 1.0]];
    let par_task = TaskBatch {
        inputs4: &par_slices,
        targets4: &par_tgt,
        max_score: 8.0,
    };
    let st2 = run_neat_task(3, 110, 50, 0x5041_5249_5459_3033, &par_task);
    hash_stats(&mut digest_buf, &st2);

    // Task 3: 2-input Concentric Ring + Quadrant Nonlinear Classifier (12 samples in 3x4 batches)
    let ring_b0: [[f32; 4]; 2] = [[-0.8, -0.2, 0.2, 0.8], [-0.8, 0.2, -0.2, 0.8]];
    let ring_b1: [[f32; 4]; 2] = [[-0.7, 0.7, -0.1, 0.1], [0.7, -0.7, -0.1, 0.1]];
    let ring_b2: [[f32; 4]; 2] = [[0.0, 0.9, -0.9, 0.0], [0.9, 0.0, 0.0, -0.9]];
    let ring_slices: [&[[f32; 4]]; 3] = [&ring_b0, &ring_b1, &ring_b2];
    let ring_tgt: [[f32; 4]; 3] = [
        [1.0, 0.0, 0.0, 1.0],
        [1.0, 1.0, 0.0, 0.0],
        [1.0, 1.0, 1.0, 1.0],
    ];
    let ring_task = TaskBatch {
        inputs4: &ring_slices,
        targets4: &ring_tgt,
        max_score: 12.0,
    };
    let st3 = run_neat_task(2, 80, 35, 0x5249_4E47_434C_5332, &ring_task);
    hash_stats(&mut digest_buf, &st3);

    xxh64(&digest_buf, 0x4E45_4154_3230_3236)
}
