use core::hash::BuildHasherDefault;
use alloc::vec::Vec;
use hashbrown::HashSet;
use smallvec::SmallVec;
use xxhash_rust::xxh64::Xxh64;

use crate::board::{BoardState, BoardTopo, HalmaMove, INVALID_CELL, MAX_CELLS};

/// Generates all legal single-step and multi-hop BFS jump-chain moves for `player`.
pub fn generate_moves(state: &BoardState, topo: &BoardTopo, player: u8) -> Vec<HalmaMove> {
    let mut moves = Vec::with_capacity(96);
    let progress_tbl = if player == 1 {
        &topo.p1_progress
    } else {
        &topo.p2_progress
    };
    let own_camp = player;
    let target_camp = if player == 1 { 2 } else { 1 };

    let mut queue = [0u8; MAX_CELLS];
    let mut parent = [INVALID_CELL; MAX_CELLS];
    let mut hop_cnt = [0u8; MAX_CELLS];

    for start in 0..topo.num_cells {
        if state.cells[start] != player {
            continue;
        }
        let start_u8 = start as u8;
        let start_prog = progress_tbl[start];

        // 1. Single-step adjacent moves.
        for d in 0..topo.num_dirs {
            let nbr = topo.step_nbr[start][d];
            if nbr != INVALID_CELL && state.cells[nbr as usize] == 0 {
                // Avoid moving backward out of target camp unless staying inside target camp.
                if topo.camp[start] == target_camp && topo.camp[nbr as usize] != target_camp {
                    continue;
                }
                let mut path = SmallVec::new();
                path.push(start_u8);
                path.push(nbr);
                moves.push(HalmaMove {
                    from: start_u8,
                    to: nbr,
                    hops: 0,
                    path,
                    delta_progress: progress_tbl[nbr as usize] - start_prog,
                });
            }
        }

        // 2. Multi-hop jump chains via BFS over empty cells reachable by jumping an occupied neighbor.
        let mut visited = [false; MAX_CELLS];
        visited[start] = true;
        parent[start] = INVALID_CELL;
        hop_cnt[start] = 0;

        let mut head = 0usize;
        let mut tail = 0usize;
        queue[tail] = start_u8;
        tail += 1;

        while head < tail {
            let cur = queue[head] as usize;
            head += 1;
            let cur_hops = hop_cnt[cur];

            for d in 0..topo.num_dirs {
                let mid = topo.step_nbr[cur][d];
                let land = topo.jump_nbr[cur][d];
                if mid == INVALID_CELL || land == INVALID_CELL {
                    continue;
                }
                // Mid cell must be occupied (by either player), landing cell must be empty.
                if state.cells[mid as usize] == 0 || state.cells[land as usize] != 0 {
                    continue;
                }
                let lu = land as usize;
                if visited[lu] {
                    continue;
                }
                visited[lu] = true;
                parent[lu] = cur as u8;
                hop_cnt[lu] = cur_hops + 1;
                queue[tail] = land;
                tail += 1;

                if topo.camp[start] == target_camp && topo.camp[lu] != target_camp {
                    continue;
                }
                // Never jump back into own camp from outside unless improving deeply.
                if topo.camp[start] != own_camp && topo.camp[lu] == own_camp {
                    continue;
                }

                // Reconstruct shortest hop chain from `start` to `land`.
                let mut rev = SmallVec::<[u8; 8]>::new();
                let mut p = land;
                while p != INVALID_CELL {
                    rev.push(p);
                    p = parent[p as usize];
                }
                rev.reverse();

                moves.push(HalmaMove {
                    from: start_u8,
                    to: land,
                    hops: hop_cnt[lu],
                    path: rev,
                    delta_progress: progress_tbl[lu] - start_prog,
                });
            }
        }
    }

    moves
}

/// Evaluates team formation progress, camp evacuation, cohesion, and jump-ladder potential.
pub fn evaluate_formation(state: &BoardState, topo: &BoardTopo, player: u8) -> i32 {
    let progress_tbl = if player == 1 {
        &topo.p1_progress
    } else {
        &topo.p2_progress
    };
    let own_camp = player;
    let target_camp = if player == 1 { 2 } else { 1 };

    let mut total_progress = 0i32;
    let mut straggler_penalty = 0i32;
    let mut min_prog = i32::MAX;
    let mut camp_occupied_penalty = 0i32;
    let mut goal_bonus = 0i32;
    let mut bridge_support = 0i32;

    for i in 0..topo.num_cells {
        if state.cells[i] != player {
            continue;
        }
        let p = progress_tbl[i];
        total_progress += p * 4;
        if p < min_prog {
            min_prog = p;
        }
        if topo.camp[i] == own_camp {
            camp_occupied_penalty += 35;
        } else if topo.camp[i] == target_camp {
            goal_bonus += 45;
        }

        // Count friendly neighbors that form jump bridges / cohesive lanes.
        for d in 0..topo.num_dirs {
            let nbr = topo.step_nbr[i][d];
            if nbr != INVALID_CELL && state.cells[nbr as usize] != 0 {
                let land = topo.jump_nbr[i][d];
                if land != INVALID_CELL && progress_tbl[land as usize] > p {
                    bridge_support += 3;
                }
            }
        }
    }

    if min_prog != i32::MAX {
        straggler_penalty = min_prog * 3;
    }

    total_progress + straggler_penalty + goal_bonus + bridge_support - camp_occupied_penalty
}

#[derive(Clone)]
struct BeamNode {
    state: BoardState,
    first_move: Option<HalmaMove>,
    score: i32,
    total_hops: u32,
}

pub struct BeamResult {
    pub best_move: Option<HalmaMove>,
    pub best_score: i32,
    pub expanded_nodes: u32,
    pub max_hops_seen: u8,
}

/// Runs fixed-width Beam Search over `depth` plies to select the strongest progressive formation move.
pub fn beam_search(
    root: &BoardState,
    topo: &BoardTopo,
    player: u8,
    depth: usize,
    beam_width: usize,
) -> BeamResult {
    let mut beam: Vec<BeamNode> = Vec::with_capacity(beam_width);
    beam.push(BeamNode {
        state: root.clone(),
        first_move: None,
        score: evaluate_formation(root, topo, player),
        total_hops: 0,
    });

    let mut expanded_nodes: u32 = 0;
    let mut max_hops_seen: u8 = 0;
    let mut seen: HashSet<u64, BuildHasherDefault<Xxh64>> =
        HashSet::with_capacity_and_hasher(beam_width * 16, BuildHasherDefault::default());

    for ply in 0..depth {
        let mut next_beam: Vec<BeamNode> = Vec::with_capacity(beam_width * 8);
        seen.clear();

        for node in &beam {
            let mut moves = generate_moves(&node.state, topo, player);
            // Pre-filter / order by move heuristic so beam expansion prioritizes strong forward jumps.
            moves.sort_unstable_by(|a, b| {
                let ka = a.delta_progress * 4 + (a.hops as i32) * 18;
                let kb = b.delta_progress * 4 + (b.hops as i32) * 18;
                kb.cmp(&ka)
            });

            let branch_cap = moves.len().min(14);
            for mv in moves.into_iter().take(branch_cap) {
                expanded_nodes += 1;
                if mv.hops > max_hops_seen {
                    max_hops_seen = mv.hops;
                }
                // Skip strictly backward 0-hop shuffles on ply 0 unless forced.
                if ply == 0 && mv.delta_progress < -20 && branch_cap > 3 {
                    continue;
                }
                let mut child = node.state.clone();
                child.apply_move(&mv);
                let h = child.hash64();
                if !seen.insert(h) {
                    continue;
                }
                let eval = evaluate_formation(&child, topo, player) + (mv.hops as i32) * 12;
                let first_move = match &node.first_move {
                    Some(fm) => Some(fm.clone()),
                    None => Some(mv.clone()),
                };
                next_beam.push(BeamNode {
                    state: child,
                    first_move,
                    score: eval,
                    total_hops: node.total_hops + mv.hops as u32,
                });
            }
        }

        if next_beam.is_empty() {
            break;
        }

        next_beam.sort_unstable_by(|a, b| {
            b.score
                .cmp(&a.score)
                .then_with(|| b.total_hops.cmp(&a.total_hops))
        });
        next_beam.truncate(beam_width);
        beam = next_beam;
    }

    if let Some(best) = beam.into_iter().next() {
        BeamResult {
            best_move: best.first_move,
            best_score: best.score,
            expanded_nodes,
            max_hops_seen,
        }
    } else {
        BeamResult {
            best_move: None,
            best_score: 0,
            expanded_nodes,
            max_hops_seen,
        }
    }
}
