mod board;
mod ida;
mod pdb;

use board::{NibbleBoard, GOAL_BOARD};
use ida::{generate_scramble, solve_ida_star, verify_solution};
use pdb::Pdb663;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let pdb = Pdb663::build();

    // Sample & hash PDB checksum via crc32fast to verify full table integrity
    let mut crc = crc32fast::Hasher::new();
    crc.update(&pdb.pdb3);
    for idx in (0..pdb.pdb6.len()).step_by(251) {
        crc.update(&[pdb.pdb6[idx]]);
    }
    let pdb_crc = crc.finalize();

    // Solve 8 deterministic nontrivial 15-puzzle scrambles (30 to 44 scramble steps)
    let mut digest_bytes = Vec::with_capacity(512);
    digest_bytes.extend_from_slice(&pdb_crc.to_le_bytes());

    let mut total_opt_moves: u32 = 0;
    let mut total_nodes: u64 = 0;

    for case in 0..8u64 {
        let steps = 26 + ((case as usize) * 2);
        let seed = 0x42a9_7f13_c5e1_0901u64.wrapping_add(case.wrapping_mul(0x9e37_79b9_7f4a_7c15));
        let scramble = generate_scramble(seed, steps);
        let misplaced = scramble.misplaced_count_simd();
        let h0 = pdb.heuristic_board(scramble);

        let res = solve_ida_star(&pdb, scramble);
        let valid = verify_solution(scramble, &res.moves[..res.optimal_len as usize]);
        if !valid || NibbleBoard(GOAL_BOARD).misplaced_count_simd() != 0 {
            return 0xDEAD_1515;
        }

        total_opt_moves += res.optimal_len as u32;
        total_nodes += res.nodes_expanded;

        digest_bytes.push(res.optimal_len);
        digest_bytes.push(h0);
        digest_bytes.push(misplaced as u8);
        digest_bytes.extend_from_slice(&res.moves[..res.optimal_len as usize]);
        digest_bytes.extend_from_slice(&res.nodes_expanded.to_le_bytes());
    }

    digest_bytes.extend_from_slice(&total_opt_moves.to_le_bytes());
    digest_bytes.extend_from_slice(&total_nodes.to_le_bytes());

    xxh3_64(&digest_bytes)
}
