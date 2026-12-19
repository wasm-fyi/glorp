use alloc::vec;
use alloc::vec::Vec;
use crate::frame::{FramePair, HEIGHT, MB_H, MB_SIZE, MB_W, WIDTH};

pub const SEARCH_RANGE: i32 = 20;
const WIN_SPAN: usize = (SEARCH_RANGE as usize) * 2 + 1; // 41x41 search grid
const RING_CAP: usize = 64; // 16x16 macroblock SAD ring cache

// 9-point Large Diamond Search Pattern (LDSP)
const LDSP_OFFSETS: [(i32, i32); 9] = [
    (0, 0),
    (-2, 0),
    (-1, -1),
    (0, -2),
    (1, -1),
    (2, 0),
    (1, 1),
    (0, 2),
    (-1, 1),
];

// 5-point Small Diamond Search Pattern (SDSP)
const SDSP_OFFSETS: [(i32, i32); 5] = [
    (0, 0),
    (-1, 0),
    (0, -1),
    (1, 0),
    (0, 1),
];

#[derive(Clone, Copy, Default)]
pub struct MotionVector {
    pub x: i16,
    pub y: i16,
    pub sad: u32,
}

#[derive(Clone, Copy)]
struct SadRingEntry {
    dx: i16,
    dy: i16,
    sad: u32,
    cost: u32,
}

pub struct DiamondEstimator {
    visited: [u64; (WIN_SPAN * WIN_SPAN + 63) / 64],
    ring: [SadRingEntry; RING_CAP],
    ring_head: usize,
    ring_len: usize,
}

impl DiamondEstimator {
    pub fn new() -> Self {
        Self {
            visited: [0u64; (WIN_SPAN * WIN_SPAN + 63) / 64],
            ring: [SadRingEntry {
                dx: 0,
                dy: 0,
                sad: 0,
                cost: 0,
            }; RING_CAP],
            ring_head: 0,
            ring_len: 0,
        }
    }

    fn reset_mb_cache(&mut self) {
        self.visited.fill(0);
        self.ring_head = 0;
        self.ring_len = 0;
    }

    #[inline]
    fn grid_idx(dx: i32, dy: i32) -> usize {
        ((dy + SEARCH_RANGE) as usize) * WIN_SPAN + ((dx + SEARCH_RANGE) as usize)
    }

    fn lookup_ring(&self, dx: i32, dy: i32) -> Option<(u32, u32)> {
        let idx = Self::grid_idx(dx, dy);
        if (self.visited[idx >> 6] & (1u64 << (idx & 63))) == 0 {
            return None;
        }
        for i in 0..self.ring_len {
            let e = self.ring[i];
            if e.dx == dx as i16 && e.dy == dy as i16 {
                return Some((e.sad, e.cost));
            }
        }
        None
    }

    fn insert_ring(&mut self, dx: i32, dy: i32, sad: u32, cost: u32) {
        let idx = Self::grid_idx(dx, dy);
        self.visited[idx >> 6] |= 1u64 << (idx & 63);
        self.ring[self.ring_head] = SadRingEntry {
            dx: dx as i16,
            dy: dy as i16,
            sad,
            cost,
        };
        self.ring_head = (self.ring_head + 1) % RING_CAP;
        if self.ring_len < RING_CAP {
            self.ring_len += 1;
        }
    }

    fn macroblock_sad(
        cur: &[u8],
        ref_buf: &[u8],
        mb_px: i32,
        mb_py: i32,
        dx: i32,
        dy: i32,
    ) -> u32 {
        let mut sad: u32 = 0;
        let rx0 = mb_px + dx;
        let ry0 = mb_py + dy;

        if rx0 >= 0
            && ry0 >= 0
            && rx0 + MB_SIZE as i32 <= WIDTH as i32
            && ry0 + MB_SIZE as i32 <= HEIGHT as i32
        {
            for r in 0..MB_SIZE {
                let c_row = &cur[(mb_py as usize + r) * WIDTH + mb_px as usize..];
                let r_row = &ref_buf[(ry0 as usize + r) * WIDTH + rx0 as usize..];
                for c in 0..MB_SIZE {
                    sad += (c_row[c] as i32 - r_row[c] as i32).unsigned_abs();
                }
            }
        } else {
            for r in 0..MB_SIZE as i32 {
                let cy = (mb_py + r) as usize;
                let ry = (ry0 + r).clamp(0, HEIGHT as i32 - 1) as usize;
                for c in 0..MB_SIZE as i32 {
                    let cx = (mb_px + c) as usize;
                    let rx = (rx0 + c).clamp(0, WIDTH as i32 - 1) as usize;
                    sad += (cur[cy * WIDTH + cx] as i32 - ref_buf[ry * WIDTH + rx] as i32)
                        .unsigned_abs();
                }
            }
        }
        sad
    }

    #[inline]
    fn mv_cost(dx: i32, dy: i32, pred_x: i32, pred_y: i32) -> u32 {
        let rx = (dx - pred_x).unsigned_abs();
        let ry = (dy - pred_y).unsigned_abs();
        // Lightweight Exp-Golomb-like bit penalty (lambda = 4)
        let bx = if rx == 0 { 1 } else { 32 - rx.leading_zeros() };
        let by = if ry == 0 { 1 } else { 32 - ry.leading_zeros() };
        4 * (bx + by)
    }

    fn eval_point(
        &mut self,
        pair: &FramePair,
        mb_px: i32,
        mb_py: i32,
        dx: i32,
        dy: i32,
        pred_x: i32,
        pred_y: i32,
    ) -> (u32, u32) {
        if let Some(hit) = self.lookup_ring(dx, dy) {
            return hit;
        }
        let sad = Self::macroblock_sad(&pair.cur_luma, &pair.ref_luma, mb_px, mb_py, dx, dy);
        let cost = sad + Self::mv_cost(dx, dy, pred_x, pred_y);
        self.insert_ring(dx, dy, sad, cost);
        (sad, cost)
    }

    pub fn estimate_frame(
        &mut self,
        pair: &FramePair,
    ) -> (Vec<MotionVector>, u64, u64) {
        let mut mvs = vec![MotionVector::default(); MB_W * MB_H];
        let mut total_zero_sad: u64 = 0;
        let mut total_est_sad: u64 = 0;

        for my in 0..MB_H {
            for mx in 0..MB_W {
                self.reset_mb_cache();

                let mb_idx = my * MB_W + mx;
                let mb_px = (mx * MB_SIZE) as i32;
                let mb_py = (my * MB_SIZE) as i32;

                // Median predictor from left, top, top-right neighbors
                let (pred_x, pred_y) = median_mv(&mvs, mx, my);

                // Evaluate (0,0) and predicted MV start candidates
                let (sad0, cost0) =
                    self.eval_point(pair, mb_px, mb_py, 0, 0, pred_x, pred_y);
                total_zero_sad += sad0 as u64;

                let sx0 = pred_x.clamp(-SEARCH_RANGE, SEARCH_RANGE);
                let sy0 = pred_y.clamp(-SEARCH_RANGE, SEARCH_RANGE);
                let (sad_p, cost_p) =
                    self.eval_point(pair, mb_px, mb_py, sx0, sy0, pred_x, pred_y);

                let (mut cx, mut cy, mut best_sad, mut best_cost) = if cost_p < cost0 {
                    (sx0, sy0, sad_p, cost_p)
                } else {
                    (0, 0, sad0, cost0)
                };

                // 1. Greedy Large Diamond Search Pattern (LDSP)
                for _step in 0..24 {
                    let mut next_x = cx;
                    let mut next_y = cy;
                    let mut step_best_cost = best_cost;
                    let mut step_best_sad = best_sad;

                    for &(ox, oy) in LDSP_OFFSETS.iter() {
                        if ox == 0 && oy == 0 {
                            continue;
                        }
                        let nx = cx + ox;
                        let ny = cy + oy;
                        if nx.abs() > SEARCH_RANGE || ny.abs() > SEARCH_RANGE {
                            continue;
                        }
                        let (sad, cost) =
                            self.eval_point(pair, mb_px, mb_py, nx, ny, pred_x, pred_y);
                        if cost < step_best_cost {
                            step_best_cost = cost;
                            step_best_sad = sad;
                            next_x = nx;
                            next_y = ny;
                        }
                    }

                    if next_x == cx && next_y == cy {
                        break;
                    }
                    cx = next_x;
                    cy = next_y;
                    best_cost = step_best_cost;
                    best_sad = step_best_sad;
                }

                // 2. Refining Small Diamond Search Pattern (SDSP)
                let mut fin_x = cx;
                let mut fin_y = cy;
                let mut fin_sad = best_sad;
                let mut fin_cost = best_cost;
                for &(ox, oy) in SDSP_OFFSETS.iter() {
                    if ox == 0 && oy == 0 {
                        continue;
                    }
                    let nx = cx + ox;
                    let ny = cy + oy;
                    if nx.abs() > SEARCH_RANGE || ny.abs() > SEARCH_RANGE {
                        continue;
                    }
                    let (sad, cost) =
                        self.eval_point(pair, mb_px, mb_py, nx, ny, pred_x, pred_y);
                    if cost < fin_cost {
                        fin_cost = cost;
                        fin_sad = sad;
                        fin_x = nx;
                        fin_y = ny;
                    }
                }

                mvs[mb_idx] = MotionVector {
                    x: fin_x as i16,
                    y: fin_y as i16,
                    sad: fin_sad,
                };
                total_est_sad += fin_sad as u64;
            }
        }

        (mvs, total_zero_sad, total_est_sad)
    }
}

fn median3(a: i32, b: i32, c: i32) -> i32 {
    a.max(b.min(c)).min(b.max(c))
}

fn median_mv(mvs: &[MotionVector], mx: usize, my: usize) -> (i32, i32) {
    let left = if mx > 0 {
        Some(mvs[my * MB_W + (mx - 1)])
    } else {
        None
    };
    let top = if my > 0 {
        Some(mvs[(my - 1) * MB_W + mx])
    } else {
        None
    };
    let top_right = if my > 0 && mx + 1 < MB_W {
        Some(mvs[(my - 1) * MB_W + (mx + 1)])
    } else if my > 0 && mx > 0 {
        Some(mvs[(my - 1) * MB_W + (mx - 1)])
    } else {
        None
    };

    match (left, top, top_right) {
        (Some(a), Some(b), Some(c)) => (
            median3(a.x as i32, b.x as i32, c.x as i32),
            median3(a.y as i32, b.y as i32, c.y as i32),
        ),
        (Some(a), Some(b), None) => ((a.x as i32 + b.x as i32) / 2, (a.y as i32 + b.y as i32) / 2),
        (Some(a), None, _) => (a.x as i32, a.y as i32),
        (None, Some(b), _) => (b.x as i32, b.y as i32),
        _ => (0, 0),
    }
}
