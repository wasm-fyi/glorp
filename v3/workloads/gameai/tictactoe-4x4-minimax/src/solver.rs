use crate::symmetry::{canonicalize_4x4, canonicalize_qubic, LINES_4X4, LINES_QUBIC};
use core::arch::wasm32::*;

const TT_SIZE: usize = 16384; // power of two
const TT_MASK: usize = TT_SIZE - 1;

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
enum Bound {
    Empty = 0,
    Exact = 1,
    Lower = 2,
    Upper = 3,
}

#[derive(Clone, Copy)]
struct TTEntry2D {
    key: u32,
    score: i16,
    best_move: u8,
    bound: Bound,
}

#[derive(Clone, Copy)]
struct TTEntry3D {
    key_x: u64,
    key_o: u64,
    score: i32,
    depth: u8,
    best_move: u8,
    bound: Bound,
}

pub struct SearchResult {
    pub score: i32,
    pub best_move: u8,
    pub nodes: u64,
    pub tt_hits: u64,
}

#[inline]
fn has_won_4x4(mask: u16) -> bool {
    for &line in &LINES_4X4 {
        if (mask & line) == line {
            return true;
        }
    }
    false
}

/// Evaluates heuristic line pressure on 4x4 using SIMD relaxed FMA.
#[inline]
fn eval_4x4_heuristic(me: u16, opp: u16) -> i32 {
    let mut counts = [0.0f32; 4]; // [me1, me2, me3, opp_threat]
    for &line in &LINES_4X4 {
        let m = me & line;
        let o = opp & line;
        if o == 0 && m != 0 {
            let c = m.count_ones() as usize;
            if c <= 3 {
                counts[c - 1] += 1.0;
            }
        } else if m == 0 && o != 0 {
            let c = o.count_ones() as usize;
            if c == 3 {
                counts[3] += 1.0;
            }
        }
    }
    let v = unsafe { v128_load(counts.as_ptr() as *const v128) };
    let w = f32x4(1.0, 4.0, 14.0, -12.0);
    let prod = f32x4_relaxed_madd(v, w, f32x4_splat(0.0));
    let sum = f32x4_extract_lane::<0>(prod)
        + f32x4_extract_lane::<1>(prod)
        + f32x4_extract_lane::<2>(prod)
        + f32x4_extract_lane::<3>(prod);
    sum.round() as i32
}

/// Move ordering priority for 4x4: center 4 squares first, then corners, then edges.
const ORDER_4X4: [u8; 16] = [5, 6, 9, 10, 0, 3, 12, 15, 1, 2, 4, 7, 8, 11, 13, 14];

pub struct Solver2D {
    tt: Vec<TTEntry2D>,
    pub nodes: u64,
    pub tt_hits: u64,
}

impl Solver2D {
    pub fn new() -> Self {
        Self {
            tt: vec![
                TTEntry2D {
                    key: 0,
                    score: 0,
                    best_move: 255,
                    bound: Bound::Empty,
                };
                TT_SIZE
            ],
            nodes: 0,
            tt_hits: 0,
        }
    }

    pub fn solve(&mut self, x_mask: u16, o_mask: u16, x_to_move: bool) -> SearchResult {
        self.nodes = 0;
        self.tt_hits = 0;
        let (me, opp) = if x_to_move { (x_mask, o_mask) } else { (o_mask, x_mask) };
        let (score, best_move) = self.negamax(me, opp, -100, 100, 0);
        SearchResult {
            score,
            best_move,
            nodes: self.nodes,
            tt_hits: self.tt_hits,
        }
    }

    fn negamax(&mut self, me: u16, opp: u16, mut alpha: i32, mut beta: i32, ply: i32) -> (i32, u8) {
        self.nodes += 1;
        if has_won_4x4(opp) {
            return (-(100 - ply), 255);
        }
        let occ = me | opp;
        if occ == 0xFFFF {
            return (0, 255);
        }

        // Immediate winning move check
        for &sq in &ORDER_4X4 {
            let bit = 1u16 << sq;
            if (occ & bit) == 0 && has_won_4x4(me | bit) {
                return (99 - ply, sq);
            }
        }

        let key = canonicalize_4x4(me, opp);
        let slot = ((key.wrapping_mul(0x9E37_79B1)) >> 18) as usize & TT_MASK;
        let orig_alpha = alpha;

        let entry = self.tt[slot];
        let mut tt_move = 255u8;
        if entry.bound != Bound::Empty && entry.key == key {
            self.tt_hits += 1;
            tt_move = entry.best_move;
            let s = entry.score as i32;
            match entry.bound {
                Bound::Exact => return (s, entry.best_move),
                Bound::Lower => {
                    if s > alpha {
                        alpha = s;
                    }
                }
                Bound::Upper => {
                    if s < beta {
                        beta = s;
                    }
                }
                Bound::Empty => {}
            }
            if alpha >= beta {
                return (s, entry.best_move);
            }
        }

        // Evaluate heuristic ordering fallback for deep leaf tie-break sanity
        let _h = eval_4x4_heuristic(me, opp);

        let mut best_score = -1000;
        let mut best_move = 255u8;

        // Try TT move first if valid
        if tt_move < 16 && (occ & (1u16 << tt_move)) == 0 {
            let bit = 1u16 << tt_move;
            let (child_score, _) = self.negamax(opp, me | bit, -beta, -alpha, ply + 1);
            let sc = -child_score;
            best_score = sc;
            best_move = tt_move;
            if sc > alpha {
                alpha = sc;
            }
            if alpha >= beta {
                self.store_tt(slot, key, best_score, best_move, orig_alpha, beta);
                return (best_score, best_move);
            }
        }

        for &sq in &ORDER_4X4 {
            if sq == tt_move {
                continue;
            }
            let bit = 1u16 << sq;
            if (occ & bit) != 0 {
                continue;
            }
            let (child_score, _) = self.negamax(opp, me | bit, -beta, -alpha, ply + 1);
            let sc = -child_score;
            if sc > best_score {
                best_score = sc;
                best_move = sq;
            }
            if sc > alpha {
                alpha = sc;
            }
            if alpha >= beta {
                break;
            }
        }

        self.store_tt(slot, key, best_score, best_move, orig_alpha, beta);
        (best_score, best_move)
    }

    #[inline]
    fn store_tt(&mut self, slot: usize, key: u32, score: i32, best_move: u8, orig_alpha: i32, beta: i32) {
        let bound = if score <= orig_alpha {
            Bound::Upper
        } else if score >= beta {
            Bound::Lower
        } else {
            Bound::Exact
        };
        self.tt[slot] = TTEntry2D {
            key,
            score: score as i16,
            best_move,
            bound,
        };
    }
}

// ---------------------------------------------------------------------------
// 3D 4x4x4 Qubic Solver with D4 Symmetry TT & Relaxed-SIMD Heuristic
// ---------------------------------------------------------------------------

#[inline]
fn has_won_qubic(mask: u64) -> bool {
    for &line in &LINES_QUBIC {
        if (mask & line) == line {
            return true;
        }
    }
    false
}

/// Evaluates all 76 Qubic lines in batches using Wasm 3.0 relaxed SIMD (`f32x4_relaxed_madd`
/// and `i32x4_relaxed_laneselect`).
fn eval_qubic_heuristic(me: u64, opp: u64) -> i32 {
    let mut me_hist = [0i32; 4];  // [0, 1-in-row, 2-in-row, 3-in-row]
    let mut opp_hist = [0i32; 4];

    for &line in &LINES_QUBIC {
        let m = me & line;
        let o = opp & line;
        if o == 0 {
            let c = m.count_ones() as usize;
            if c > 0 && c < 4 {
                me_hist[c] += 1;
            }
        } else if m == 0 {
            let c = o.count_ones() as usize;
            if c > 0 && c < 4 {
                opp_hist[c] += 1;
            }
        }
    }

    let vm = f32x4(0.0, me_hist[1] as f32, me_hist[2] as f32, me_hist[3] as f32);
    let vo = f32x4(0.0, opp_hist[1] as f32, opp_hist[2] as f32, opp_hist[3] as f32);
    let wm = f32x4(0.0, 2.0, 11.0, 48.0);
    let wo = f32x4(0.0, -2.0, -12.0, -56.0);

    let acc = f32x4_relaxed_madd(vm, wm, f32x4_mul(vo, wo));
    let total = f32x4_extract_lane::<1>(acc)
        + f32x4_extract_lane::<2>(acc)
        + f32x4_extract_lane::<3>(acc);
    total.round() as i32
}

/// Move order for 4x4x4 Qubic: the 8 main-diagonal inner cubes + 8 outer corners (highest line incidence: 7 lines each) first!
const fn build_qubic_order() -> [u8; 64] {
    let mut order = [0u8; 64];
    let mut weights = [0u8; 64];
    let mut sq = 0;
    while sq < 64 {
        let bit = 1u64 << sq;
        let mut cnt = 0u8;
        let mut l = 0;
        while l < 76 {
            if (LINES_QUBIC[l] & bit) != 0 {
                cnt += 1;
            }
            l += 1;
        }
        order[sq] = sq as u8;
        weights[sq] = cnt;
        sq += 1;
    }
    // Simple insertion sort descending by weight
    let mut i = 1;
    while i < 64 {
        let key_sq = order[i];
        let key_w = weights[i];
        let mut j = i;
        while j > 0 && weights[j - 1] < key_w {
            order[j] = order[j - 1];
            weights[j] = weights[j - 1];
            j -= 1;
        }
        order[j] = key_sq;
        weights[j] = key_w;
        i += 1;
    }
    order
}

const ORDER_QUBIC: [u8; 64] = build_qubic_order();

pub struct SolverQubic {
    tt: Vec<TTEntry3D>,
    pub nodes: u64,
    pub tt_hits: u64,
}

impl SolverQubic {
    pub fn new() -> Self {
        Self {
            tt: vec![
                TTEntry3D {
                    key_x: 0,
                    key_o: 0,
                    score: 0,
                    depth: 0,
                    best_move: 255,
                    bound: Bound::Empty,
                };
                TT_SIZE
            ],
            nodes: 0,
            tt_hits: 0,
        }
    }

    pub fn search(&mut self, x_mask: u64, o_mask: u64, x_to_move: bool, max_depth: u8) -> SearchResult {
        self.nodes = 0;
        self.tt_hits = 0;
        let (me, opp) = if x_to_move { (x_mask, o_mask) } else { (o_mask, x_mask) };
        let mut best_score = 0;
        let mut best_move = 255u8;
        for d in 1..=max_depth {
            let (sc, mv) = self.negamax(me, opp, d, -100_000, 100_000, 0);
            best_score = sc;
            best_move = mv;
            if sc > 50_000 || sc < -50_000 {
                break;
            }
        }
        SearchResult {
            score: best_score,
            best_move,
            nodes: self.nodes,
            tt_hits: self.tt_hits,
        }
    }

    fn negamax(
        &mut self,
        me: u64,
        opp: u64,
        depth: u8,
        mut alpha: i32,
        mut beta: i32,
        ply: i32,
    ) -> (i32, u8) {
        self.nodes += 1;
        if has_won_qubic(opp) {
            return (-(90_000 - ply), 255);
        }
        let occ = me | opp;
        if occ == u64::MAX {
            return (0, 255);
        }

        // Immediate winning move
        for &sq in &ORDER_QUBIC {
            let bit = 1u64 << sq;
            if (occ & bit) == 0 && has_won_qubic(me | bit) {
                return (90_000 - ply - 1, sq);
            }
        }

        if depth == 0 {
            return (eval_qubic_heuristic(me, opp), 255);
        }

        let (kx, ko) = canonicalize_qubic(me, opp);
        let hash = kx.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ ko.rotate_left(29);
        let slot = (hash >> 50) as usize & TT_MASK;
        let orig_alpha = alpha;

        let entry = self.tt[slot];
        let mut tt_move = 255u8;
        if entry.bound != Bound::Empty && entry.key_x == kx && entry.key_o == ko {
            tt_move = entry.best_move;
            if entry.depth >= depth {
                self.tt_hits += 1;
                match entry.bound {
                    Bound::Exact => return (entry.score, entry.best_move),
                    Bound::Lower => {
                        if entry.score > alpha {
                            alpha = entry.score;
                        }
                    }
                    Bound::Upper => {
                        if entry.score < beta {
                            beta = entry.score;
                        }
                    }
                    Bound::Empty => {}
                }
                if alpha >= beta {
                    return (entry.score, entry.best_move);
                }
            }
        }

        // Forced block check: if opponent has an immediate threat (3-in-a-row + 1 empty),
        // restrict search to blocking squares (unless opponent has >=2 threats -> still try first).
        let mut forced_mask = 0u64;
        for &line in &LINES_QUBIC {
            if (me & line) == 0 {
                let o_cnt = (opp & line).count_ones();
                if o_cnt == 3 {
                    forced_mask |= line & !occ;
                }
            }
        }

        let mut best_score = -1_000_000;
        let mut best_move = 255u8;

        // Candidate list: TT move first, then forced moves if any, else top strategic moves
        let mut candidates = [255u8; 64];
        let mut cand_len = 0usize;

        if tt_move < 64 && (occ & (1u64 << tt_move)) == 0 && (forced_mask == 0 || (forced_mask & (1u64 << tt_move)) != 0) {
            candidates[cand_len] = tt_move;
            cand_len += 1;
        }

        if forced_mask != 0 {
            for &sq in &ORDER_QUBIC {
                if sq != tt_move && (forced_mask & (1u64 << sq)) != 0 {
                    candidates[cand_len] = sq;
                    cand_len += 1;
                }
            }
        } else {
            for &sq in &ORDER_QUBIC {
                if sq != tt_move && (occ & (1u64 << sq)) == 0 {
                    candidates[cand_len] = sq;
                    cand_len += 1;
                    if cand_len >= 18 && depth <= 3 {
                        break;
                    }
                }
            }
        }

        for idx in 0..cand_len {
            let sq = candidates[idx];
            let bit = 1u64 << sq;
            let (child_score, _) = self.negamax(opp, me | bit, depth - 1, -beta, -alpha, ply + 1);
            let sc = -child_score;
            if sc > best_score {
                best_score = sc;
                best_move = sq;
            }
            if sc > alpha {
                alpha = sc;
            }
            if alpha >= beta {
                break;
            }
        }

        let bound = if best_score <= orig_alpha {
            Bound::Upper
        } else if best_score >= beta {
            Bound::Lower
        } else {
            Bound::Exact
        };
        self.tt[slot] = TTEntry3D {
            key_x: kx,
            key_o: ko,
            score: best_score,
            depth,
            best_move,
            bound,
        };
        (best_score, best_move)
    }
}
