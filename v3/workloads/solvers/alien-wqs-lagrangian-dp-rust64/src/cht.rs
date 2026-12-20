use alloc::collections::VecDeque;

#[derive(Clone, Copy, Debug)]
pub struct Line {
    pub m: i64,
    pub b: i64,
    pub cnt: usize,
}

impl Line {
    #[inline]
    pub fn eval(self, x: i64) -> i128 {
        (self.m as i128) * (x as i128) + (self.b as i128)
    }
}

/// Monotone-slope lower-envelope Convex Hull Trick deque supporting
/// strictly decreasing slopes (`m`) and non-decreasing queries (`x`),
/// with deterministic tie-breaking on partition count (`min` or `max`).
pub struct MonotoneCht {
    lines: VecDeque<Line>,
    prefer_min_cnt: bool,
}

impl MonotoneCht {
    pub fn new(cap: usize, prefer_min_cnt: bool) -> Self {
        Self {
            lines: VecDeque::with_capacity(cap),
            prefer_min_cnt,
        }
    }

    #[inline]
    fn better_cnt(&self, a: usize, b: usize) -> bool {
        if self.prefer_min_cnt {
            a < b
        } else {
            a > b
        }
    }

    /// Returns true if line `l2` is strictly redundant given `l1` and `l3` (m1 > m2 > m3).
    #[inline]
    fn is_bad(l1: Line, l2: Line, l3: Line) -> bool {
        // x12 > x23 <=> (b2 - b1)/(m1 - m2) > (b3 - b2)/(m2 - m3)
        // Since m1 > m2 > m3, denominators are positive.
        let lhs = (l2.b as i128 - l1.b as i128) * (l1.m as i128 - l3.m as i128);
        let rhs = (l3.b as i128 - l1.b as i128) * (l1.m as i128 - l2.m as i128);
        lhs > rhs
    }

    pub fn add_line(&mut self, line: Line) {
        if let Some(&back) = self.lines.back() {
            if back.m == line.m {
                if line.b < back.b || (line.b == back.b && self.better_cnt(line.cnt, back.cnt)) {
                    self.lines.pop_back();
                } else {
                    return;
                }
            }
        }
        while self.lines.len() >= 2 {
            let len = self.lines.len();
            let l1 = self.lines[len - 2];
            let l2 = self.lines[len - 1];
            if Self::is_bad(l1, l2, line) {
                self.lines.pop_back();
            } else {
                break;
            }
        }
        self.lines.push_back(line);
    }

    pub fn query(&mut self, x: i64) -> (i64, usize) {
        while self.lines.len() >= 2 {
            let v0 = self.lines[0].eval(x);
            let v1 = self.lines[1].eval(x);
            if v1 < v0 {
                self.lines.pop_front();
            } else {
                break;
            }
        }
        let best_val = self.lines[0].eval(x);
        let mut best_cnt = self.lines[0].cnt;
        // Check any collinear ties at query x without discarding lines prematurely unless strictly beaten
        for line in self.lines.iter().skip(1) {
            if line.eval(x) != best_val {
                break;
            }
            if self.better_cnt(line.cnt, best_cnt) {
                best_cnt = line.cnt;
            }
        }
        (best_val as i64, best_cnt)
    }
}
