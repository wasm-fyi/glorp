#![no_std]

extern crate alloc;

mod alloc_arena;
mod env;
mod rl_agent;

use core::panic::PanicInfo;
use rand_chacha::rand_core::SeedableRng;
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh3::xxh3_64;

use alloc_arena::reset_heap;
use env::GridEnv;
use rl_agent::{train_qlearning, train_sarsa_lambda, QTable};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

fn hash_qtable(qt: &QTable, seed: u64) -> u64 {
    let mut buf = alloc::vec::Vec::with_capacity(qt.rows.len() * 16 + 8);
    buf.extend_from_slice(&seed.to_le_bytes());
    for row in &qt.rows {
        for &val in &row.a {
            let q = if val >= 0.0 {
                (val * 1000.0 + 0.5) as i32
            } else {
                (val * 1000.0 - 0.5) as i32
            };
            buf.extend_from_slice(&q.to_le_bytes());
        }
    }
    xxh3_64(&buf)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut rng_q1 = ChaCha8Rng::seed_from_u64(0x1122_3344_5566_7788);
    let mut rng_s1 = ChaCha8Rng::seed_from_u64(0x1122_3344_5566_7788);

    // 1. Classic Cliff Walking (4x12, 5% slip):
    //    Q-learning learns shorter cliff-edge policy; SARSA(lambda) learns safer upper route!
    let cliff = GridEnv::cliff_walking();
    let (qt_cliff, st_q_cliff) = train_qlearning(&cliff, 600, 0.15, 0.96, 10, &mut rng_q1);
    let (st_s_qt, st_s_cliff) = train_sarsa_lambda(&cliff, 600, 0.12, 0.96, 0.85, 10, &mut rng_s1);

    if !st_q_cliff.greedy_reached || !st_s_cliff.greedy_reached {
        return 0xDEAD_0001;
    }
    if st_q_cliff.greedy_steps > 15 {
        return 0xDEAD_0002;
    }
    // On-policy SARSA(lambda) must achieve higher training return under epsilon exploration than Q-learning
    if st_s_cliff.avg_last100_return <= st_q_cliff.avg_last100_return {
        return 0xDEAD_0003;
    }

    // 2. Stochastic Windy Treasure Maze (8x8, 12% slip, crosswind columns)
    let mut rng_q2 = ChaCha8Rng::seed_from_u64(0xDEAD_BEEF_CAFE_BABE);
    let mut rng_s2 = ChaCha8Rng::seed_from_u64(0xDEAD_BEEF_CAFE_BABE);
    let maze = GridEnv::windy_maze();
    let (qt_maze_q, st_q_maze) = train_qlearning(&maze, 800, 0.15, 0.97, 10, &mut rng_q2);
    let (qt_maze_s, st_s_maze) = train_sarsa_lambda(&maze, 800, 0.10, 0.97, 0.82, 10, &mut rng_s2);

    if !st_q_maze.greedy_reached || !st_s_maze.greedy_reached {
        return 0xDEAD_0004;
    }

    let mut h = 0x9E37_79B9_7F4A_7C15u64;
    h = hash_qtable(&qt_cliff, h ^ (st_q_cliff.greedy_steps as u64));
    h = hash_qtable(&st_s_qt, h ^ (st_s_cliff.peak_active_traces as u64));
    h = hash_qtable(&qt_maze_q, h ^ (st_q_maze.greedy_steps as u64));
    h = hash_qtable(&qt_maze_s, h ^ (st_s_maze.peak_active_traces as u64));

    let ret_summary = [
        (st_q_cliff.avg_last100_return * 100.0) as i32,
        (st_s_cliff.avg_last100_return * 100.0) as i32,
        (st_q_maze.avg_last100_return * 100.0) as i32,
        (st_s_maze.avg_last100_return * 100.0) as i32,
    ];
    let mut final_buf = [0u8; 24];
    final_buf[0..8].copy_from_slice(&h.to_le_bytes());
    for (i, &v) in ret_summary.iter().enumerate() {
        final_buf[8 + i * 4..12 + i * 4].copy_from_slice(&v.to_le_bytes());
    }
    xxh3_64(&final_buf)
}
