use crate::board::{NibbleBoard, GOAL_BOARD, NEIGHBORS, OPPOSITE_DIR};
use crate::pdb::{manhattan_linear_conflict, Pdb663};

pub const MAX_PATH: usize = 80;
const TT_SIZE: usize = 65_536;
const TT_MASK: usize = TT_SIZE - 1;

#[derive(Clone, Copy)]
struct TtEntry {
    board: u64,
    failed_rem: u8,
    next_rem: u8,
}

pub struct SolveResult {
    pub optimal_len: u8,
    pub nodes_expanded: u64,
    pub moves: [u8; MAX_PATH],
}

enum SearchStatus {
    Found(u8),
    NextBound(u8),
}

struct SearchCtx<'a> {
    pdb: &'a Pdb663,
    bound: u8,
    nodes_expanded: u64,
    path: [u8; MAX_PATH],
    tt: Vec<TtEntry>,
}

fn dfs(
    ctx: &mut SearchCtx<'_>,
    board: NibbleBoard,
    blank: u8,
    tile_pos: &mut [u8; 16],
    g: u8,
    prev_dir: usize,
) -> SearchStatus {
    let h = ctx.pdb.heuristic(tile_pos);
    let f = g + h;
    if f > ctx.bound {
        return SearchStatus::NextBound(f);
    }
    if board.0 == GOAL_BOARD {
        return SearchStatus::Found(g);
    }

    let rem = ctx.bound - g;
    let tt_idx = (board.0.wrapping_mul(0x9e37_79b9_7f4a_7c15) >> 48) as usize & TT_MASK;
    let entry = ctx.tt[tt_idx];
    if entry.board == board.0 && entry.failed_rem == rem {
        return SearchStatus::NextBound(g + entry.next_rem);
    }

    ctx.nodes_expanded += 1;

    let nbs = NEIGHBORS[blank as usize];
    let mut min_next = u8::MAX;

    for dir in 0..4 {
        if prev_dir < 4 && dir == OPPOSITE_DIR[prev_dir] {
            continue;
        }
        let nb = nbs[dir];
        if nb == 0xFF {
            continue;
        }
        let (next_board, moved_tile) = board.move_blank(blank, nb);
        tile_pos[moved_tile as usize] = blank;
        tile_pos[0] = nb;
        ctx.path[g as usize] = dir as u8;

        match dfs(ctx, next_board, nb, tile_pos, g + 1, dir) {
            SearchStatus::Found(len) => return SearchStatus::Found(len),
            SearchStatus::NextBound(b) => {
                if b < min_next {
                    min_next = b;
                }
            }
        }

        tile_pos[moved_tile as usize] = nb;
        tile_pos[0] = blank;
    }

    ctx.tt[tt_idx] = TtEntry {
        board: board.0,
        failed_rem: rem,
        next_rem: min_next.saturating_sub(g),
    };

    SearchStatus::NextBound(min_next)
}

pub fn solve_ida_star(pdb: &Pdb663, start: NibbleBoard) -> SolveResult {
    let mut tile_pos = start.extract_tile_positions();
    let blank = tile_pos[0];
    let mut bound = pdb
        .heuristic(&tile_pos)
        .max(manhattan_linear_conflict(start));

    let mut ctx = SearchCtx {
        pdb,
        bound,
        nodes_expanded: 0,
        path: [0u8; MAX_PATH],
        tt: vec![
            TtEntry {
                board: 0,
                failed_rem: 0,
                next_rem: 0,
            };
            TT_SIZE
        ],
    };

    loop {
        ctx.bound = bound;
        match dfs(&mut ctx, start, blank, &mut tile_pos, 0, 4) {
            SearchStatus::Found(len) => {
                return SolveResult {
                    optimal_len: len,
                    nodes_expanded: ctx.nodes_expanded,
                    moves: ctx.path,
                };
            }
            SearchStatus::NextBound(next_b) => {
                bound = next_b;
            }
        }
    }
}

/// Generates a deterministic, guaranteed-solvable scramble by applying `steps`
/// non-backtracking random blank moves from the goal state.
pub fn generate_scramble(seed: u64, steps: usize) -> NibbleBoard {
    let mut rng = seed;
    let mut board = NibbleBoard(GOAL_BOARD);
    let mut blank = 15u8;
    let mut prev_dir = 4usize;

    for _ in 0..steps {
        let nbs = NEIGHBORS[blank as usize];
        let mut valid_dirs = [0usize; 4];
        let mut cnt = 0usize;
        for d in 0..4 {
            if prev_dir < 4 && d == OPPOSITE_DIR[prev_dir] {
                continue;
            }
            if nbs[d] != 0xFF {
                valid_dirs[cnt] = d;
                cnt += 1;
            }
        }
        rng = rng.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = rng;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^= z >> 31;

        let chosen = valid_dirs[(z as usize) % cnt];
        let nb = nbs[chosen];
        let (next_b, _) = board.move_blank(blank, nb);
        board = next_b;
        blank = nb;
        prev_dir = chosen;
    }

    board
}

/// Verifies an optimal move sequence replays cleanly from `start` to `GOAL_BOARD`.
pub fn verify_solution(start: NibbleBoard, moves: &[u8]) -> bool {
    let mut board = start;
    let mut blank = board.extract_tile_positions()[0];
    for &d in moves {
        let nb = NEIGHBORS[blank as usize][d as usize];
        if nb == 0xFF {
            return false;
        }
        let (next_b, _) = board.move_blank(blank, nb);
        board = next_b;
        blank = nb;
    }
    board.0 == GOAL_BOARD
}
