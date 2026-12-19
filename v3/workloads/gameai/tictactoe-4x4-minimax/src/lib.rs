mod solver;
mod symmetry;

use solver::{Solver2D, SolverQubic};
use symmetry::{canonicalize_4x4, canonicalize_qubic};
use xxhash_rust::xxh64::xxh64;

fn sq3(x: usize, y: usize, z: usize) -> u64 {
    1u64 << (z * 16 + y * 4 + x)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut words: Vec<u64> = Vec::with_capacity(128);

    // 1. Solve 8 midgame 4x4 Tic-Tac-Toe positions using D4 symmetry TT + alpha-beta
    let positions_2d: [(u16, u16, bool); 8] = [
        ((1 << 5) | (1 << 10) | (1 << 0), (1 << 6) | (1 << 9) | (1 << 15), true),
        ((1 << 5) | (1 << 6) | (1 << 1) | (1 << 12), (1 << 9) | (1 << 10) | (1 << 0) | (1 << 14), true),
        ((1 << 0) | (1 << 5) | (1 << 10) | (1 << 12), (1 << 3) | (1 << 6) | (1 << 9) | (1 << 15), true),
        ((1 << 5) | (1 << 9) | (1 << 2) | (1 << 13), (1 << 6) | (1 << 10) | (1 << 1) | (1 << 14), false),
        ((1 << 0) | (1 << 1) | (1 << 6) | (1 << 11), (1 << 5) | (1 << 9) | (1 << 10) | (1 << 3), true),
        ((1 << 5) | (1 << 10) | (1 << 3) | (1 << 8) | (1 << 14), (1 << 6) | (1 << 9) | (1 << 0) | (1 << 15), false),
        ((1 << 1) | (1 << 4) | (1 << 10) | (1 << 15) | (1 << 6), (1 << 5) | (1 << 9) | (1 << 12) | (1 << 2), false),
        ((1 << 0) | (1 << 2) | (1 << 5) | (1 << 13) | (1 << 10), (1 << 1) | (1 << 6) | (1 << 9) | (1 << 14), false),
    ];

    let mut solver2d = Solver2D::new();
    for (idx, &(xm, om, x_turn)) in positions_2d.iter().enumerate() {
        let canon = canonicalize_4x4(xm, om);
        let res = solver2d.solve(xm, om, x_turn);
        words.push(idx as u64);
        words.push(canon as u64);
        words.push(res.score as i64 as u64);
        words.push(res.best_move as u64);
        words.push(res.nodes);
        words.push(res.tt_hits);
    }

    // 2. Search 5 midgame 3D 4x4x4 Qubic positions (forced mates & tactical defense)
    let positions_3d: [(u64, u64, bool, u8); 5] = [
        // Puzzle 0: X has 3 on main diagonal + fork threat
        (
            sq3(0, 0, 0) | sq3(1, 1, 1) | sq3(2, 2, 2) | sq3(1, 2, 0),
            sq3(3, 3, 3) | sq3(0, 3, 0) | sq3(3, 0, 3) | sq3(2, 1, 2),
            true,
            5,
        ),
        // Puzzle 1: Balanced central cube battle
        (
            sq3(1, 1, 1) | sq3(2, 2, 2) | sq3(0, 0, 0) | sq3(1, 1, 2) | sq3(2, 1, 1),
            sq3(1, 2, 1) | sq3(2, 1, 2) | sq3(3, 3, 3) | sq3(2, 2, 1) | sq3(0, 3, 3),
            false,
            5,
        ),
        // Puzzle 2: Planar diagonal vs pillar crossfire
        (
            sq3(0, 1, 1) | sq3(1, 1, 1) | sq3(2, 1, 1) | sq3(1, 2, 2) | sq3(3, 0, 0),
            sq3(3, 1, 1) | sq3(1, 1, 0) | sq3(1, 1, 3) | sq3(2, 2, 1) | sq3(0, 3, 2),
            true,
            5,
        ),
        // Puzzle 3: Multi-layer fork tension
        (
            sq3(0, 0, 1) | sq3(1, 1, 1) | sq3(2, 2, 1) | sq3(1, 2, 2) | sq3(0, 3, 0),
            sq3(3, 3, 1) | sq3(2, 1, 2) | sq3(1, 1, 2) | sq3(2, 1, 1) | sq3(3, 0, 3),
            true,
            5,
        ),
        // Puzzle 4: Endgame Qubic depth-6 resolution
        (
            sq3(0, 0, 0) | sq3(1, 0, 0) | sq3(2, 0, 0) | sq3(1, 1, 1) | sq3(2, 2, 1) | sq3(3, 2, 2),
            sq3(3, 0, 0) | sq3(2, 1, 1) | sq3(1, 2, 1) | sq3(0, 3, 3) | sq3(2, 2, 2) | sq3(1, 1, 3),
            false,
            6,
        ),
    ];

    let mut solver3d = SolverQubic::new();
    for (idx, &(xm, om, x_turn, depth)) in positions_3d.iter().enumerate() {
        let (kx, ko) = canonicalize_qubic(xm, om);
        let res = solver3d.search(xm, om, x_turn, depth);
        words.push(100 + idx as u64);
        words.push(kx ^ ko.rotate_left(17));
        words.push(res.score as i64 as u64);
        words.push(res.best_move as u64);
        words.push(res.nodes);
        words.push(res.tt_hits);
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(
            words.as_ptr() as *const u8,
            words.len() * core::mem::size_of::<u64>(),
        )
    };
    xxh64(bytes, 0x5155_4249_4334_5834)
}
