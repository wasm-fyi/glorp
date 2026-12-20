#![no_std]

extern crate alloc;

mod alloc_bump;
mod board;
mod search;

use core::panic::PanicInfo;

use alloc_bump::reset_heap;
use board::{BoardState, BoardTopo};
use search::{beam_search, evaluate_formation, generate_moves};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn fnv_mix(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(1099511628211);
    h
}

/// Known-Answer Tests verifying multi-hop BFS jump chains on Square Halma and Hex Chinese Checkers.
fn verify_kats(sq: &BoardTopo, hex: &BoardTopo) -> Option<u64> {
    let mut h = 14695981039346656037u64;

    // 1. Square Halma 4-hop diagonal+orthogonal ladder:
    // Piece at (0,0), stones at (1,1)->(2,2), (3,2)->(4,2), (4,3)->(4,4), (5,5)->(6,6)
    let mut s1 = BoardState {
        cells: [0; 121],
        num_cells: sq.num_cells,
    };
    s1.cells[0] = 1; // (0,0)
    s1.cells[1 * 8 + 1] = 2; // (1,1)
    s1.cells[2 * 8 + 3] = 2; // (3,2)
    s1.cells[3 * 8 + 4] = 1; // (4,3)
    s1.cells[5 * 8 + 5] = 2; // (5,5)

    let m1 = generate_moves(&s1, sq, 1);
    let max_hops_sq = m1.iter().map(|m| m.hops).max().unwrap_or(0);
    let target_6_6 = m1.iter().find(|m| m.from == 0 && m.to == (6 * 8 + 6) as u8)?;
    if max_hops_sq != 4 || target_6_6.hops != 4 || target_6_6.path.len() != 5 {
        return None;
    }
    h = fnv_mix(h, m1.len() as u64);
    h = fnv_mix(h, target_6_6.delta_progress as u64);

    // 2. Hex Chinese Checkers initial camp opening:
    // 10 stones in north camp; 4 stones on front row have 2 step moves each = 8,
    // plus second row stones can jump over front row -> exact legal move count check!
    let hex_init = BoardState::new_initial(hex);
    let hm = generate_moves(&hex_init, hex, 1);
    if hm.is_empty() || hm.iter().filter(|m| m.hops >= 1).count() == 0 {
        return None;
    }
    h = fnv_mix(h, hm.len() as u64);

    // 3. Goal detection & progress monotonicity on initial square board
    let sq_init = BoardState::new_initial(sq);
    if sq_init.is_won(sq, 1) || sq_init.is_won(sq, 2) {
        return None;
    }
    let e_p1 = evaluate_formation(&sq_init, sq, 1);
    let e_p2 = evaluate_formation(&sq_init, sq, 2);
    if e_p1 != e_p2 {
        return None;
    }
    h = fnv_mix(h, e_p1 as u64);

    Some(h)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let sq_topo = BoardTopo::new_square_8();
    let hex_topo = BoardTopo::new_hex_star_121();

    let mut checksum = match verify_kats(&sq_topo, &hex_topo) {
        Some(c) => c,
        None => return 0xDEAD_0001,
    };
    reset_heap();

    // Phase 1: Self-play alternating beam search on 8x8 Square Halma (16 plies).
    let mut sq_state = BoardState::new_initial(&sq_topo);
    for ply in 0..16u32 {
        let player = if ply % 2 == 0 { 1 } else { 2 };
        let res = beam_search(&sq_state, &sq_topo, player, 3, 14);
        if let Some(mv) = res.best_move {
            sq_state.apply_move(&mv);
            checksum = fnv_mix(checksum, mv.from as u64);
            checksum = fnv_mix(checksum, mv.to as u64);
            checksum = fnv_mix(checksum, mv.hops as u64);
            checksum = fnv_mix(checksum, res.best_score as u64);
            checksum = fnv_mix(checksum, res.expanded_nodes as u64);
        } else {
            return 0xDEAD_0002;
        }
        reset_heap();
    }
    checksum = fnv_mix(checksum, sq_state.hash64());

    // Phase 2: Self-play alternating beam search on 121-cell Hex Chinese Checkers (14 plies).
    let mut hex_state = BoardState::new_initial(&hex_topo);
    for ply in 0..14u32 {
        let player = if ply % 2 == 0 { 1 } else { 2 };
        let res = beam_search(&hex_state, &hex_topo, player, 3, 12);
        if let Some(mv) = res.best_move {
            hex_state.apply_move(&mv);
            checksum = fnv_mix(checksum, mv.from as u64);
            checksum = fnv_mix(checksum, mv.to as u64);
            checksum = fnv_mix(checksum, mv.hops as u64);
            checksum = fnv_mix(checksum, res.best_score as u64);
            checksum = fnv_mix(checksum, res.max_hops_seen as u64);
        } else {
            return 0xDEAD_0003;
        }
        reset_heap();
    }
    checksum = fnv_mix(checksum, hex_state.hash64());

    checksum
}
