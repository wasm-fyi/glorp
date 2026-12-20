#![no_std]

mod bayesian;
mod board;

use bayesian::BayesianHeatmap;
use board::{CellState, HiddenFleet, NUM_CELLS, NUM_SHIPS, ShotOutcome};
use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_bayesian_invariants() -> bool {
    // 1. Empty board prior: center (4,4) must strictly exceed corner (0,0)
    let empty_view = [CellState::Unknown; NUM_CELLS];
    let all_alive = [true; NUM_SHIPS];
    let hm = BayesianHeatmap::compute(&empty_view, &all_alive);
    if hm.weights[44] <= hm.weights[0] {
        return false;
    }

    // 2. Single hit at (4,4) concentrates max posterior on orthogonal neighbor, not corner
    let mut hit_view = [CellState::Unknown; NUM_CELLS];
    hit_view[44] = CellState::Hit;
    let hm_hit = BayesianHeatmap::compute(&hit_view, &all_alive);
    let max_orth = hm_hit.weights[34]
        .max(hm_hit.weights[54])
        .max(hm_hit.weights[43])
        .max(hm_hit.weights[45]);
    if max_orth <= hm_hit.weights[0] * 8 {
        return false;
    }

    // 3. Two horizontal hits at (4,4) & (4,5) -> extensions (4,3) or (4,6) dominate vertical (3,4)
    hit_view[45] = CellState::Hit;
    let hm_line = BayesianHeatmap::compute(&hit_view, &all_alive);
    if hm_line.weights[43] <= hm_line.weights[34] || hm_line.weights[46] <= hm_line.weights[34] {
        return false;
    }

    true
}

fn play_game(seed: u64, salvo_mode: bool, hasher: &mut Xxh64) -> (u32, u32) {
    let mut fleet = HiddenFleet::generate(seed);
    let mut view = [CellState::Unknown; NUM_CELLS];
    let mut alive = [true; NUM_SHIPS];
    let mut shots = 0u32;
    let mut rounds = 0u32;
    let mut targets = [0usize; NUM_SHIPS];

    while fleet.remaining_ships > 0 && shots < 100 {
        let hm = BayesianHeatmap::compute(&view, &alive);
        let salvo_k = if salvo_mode { fleet.remaining_ships } else { 1 };
        let k = hm.select_salvo(&view, salvo_k, &mut targets);
        if k == 0 {
            break;
        }
        rounds += 1;

        for ti in 0..k {
            let cell = targets[ti];
            let outcome = fleet.fire(cell, &mut view);
            shots += 1;
            let code: u64 = match outcome {
                ShotOutcome::Miss => 1,
                ShotOutcome::Hit => 2,
                ShotOutcome::Sunk(s_idx) => {
                    alive[s_idx] = false;
                    10 + s_idx as u64
                }
                ShotOutcome::AlreadyTried => 0,
            };
            let ev = ((rounds as u64) << 24)
                | ((cell as u64) << 12)
                | (code << 4)
                | ((hm.weights[cell] ^ hm.total_configs ^ (hm.active_hits as u64)) & 0xF);
            hasher.update(&ev.to_le_bytes());
        }
    }

    (shots, rounds)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_bayesian_invariants() {
        return 0xDEAD000700000001;
    }

    let mut hasher = Xxh64::new(0xBA771E541B000001);
    let mut total_shots = 0u64;

    // 16 single-shot Bayesian hunt/target games + 16 salvo games
    for g in 0u64..32 {
        let seed = 0x5EED_B477_1E54_0001u64.wrapping_add(g.wrapping_mul(0x9E37_79B9_7F4A_7C15));
        let salvo = (g & 1) == 1;
        let (shots, rounds) = play_game(seed, salvo, &mut hasher);
        if shots == 0 || shots > 100 {
            return 0xDEAD000700000002;
        }
        total_shots += shots as u64;
        hasher.update(&shots.to_le_bytes());
        hasher.update(&rounds.to_le_bytes());
    }

    hasher.update(&total_shots.to_le_bytes());
    hasher.digest()
}
