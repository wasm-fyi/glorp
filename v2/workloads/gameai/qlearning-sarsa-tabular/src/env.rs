use rand_chacha::rand_core::RngCore;
use rand_chacha::ChaCha8Rng;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum CellKind {
    Open,
    Wall,
    Cliff,
    Goal,
}

pub struct GridEnv {
    pub w: usize,
    pub h: usize,
    pub start: usize,
    pub goal: usize,
    pub slip_prob_pct: u32,
    pub wind_up: [i32; 16],
    pub cells: [CellKind; 128],
}

impl GridEnv {
    pub fn cliff_walking() -> Self {
        let mut cells = [CellKind::Open; 128];
        let w = 12;
        let h = 4;
        for x in 1..11 {
            cells[3 * w + x] = CellKind::Cliff;
        }
        cells[3 * w + 11] = CellKind::Goal;
        Self {
            w,
            h,
            start: 3 * w,
            goal: 3 * w + 11,
            slip_prob_pct: 5,
            wind_up: [0; 16],
            cells,
        }
    }

    pub fn windy_maze() -> Self {
        let mut cells = [CellKind::Open; 128];
        let w = 8;
        let h = 8;
        // Walls & hazards creating non-trivial stochastic navigation
        let walls = [
            (2, 1), (2, 2), (2, 3),
            (5, 3), (5, 4), (5, 5),
            (1, 5), (2, 5),
        ];
        for &(wx, wy) in &walls {
            cells[wy * w + wx] = CellKind::Wall;
        }
        let cliffs = [(3, 6), (4, 6), (4, 1)];
        for &(cx, cy) in &cliffs {
            cells[cy * w + cx] = CellKind::Cliff;
        }
        cells[6 * w + 7] = CellKind::Goal;
        let mut wind_up = [0i32; 16];
        wind_up[3] = 1;
        wind_up[4] = 1;
        wind_up[5] = 1;
        Self {
            w,
            h,
            start: 1 * w + 0,
            goal: 6 * w + 7,
            slip_prob_pct: 12,
            wind_up,
            cells,
        }
    }

    #[inline]
    pub fn num_states(&self) -> usize {
        self.w * self.h
    }

    pub fn step(&self, state: usize, action: usize, rng: Option<&mut ChaCha8Rng>) -> (usize, f32, bool) {
        // Actions: 0=Up, 1=Right, 2=Down, 3=Left
        let mut eff_action = action;
        if let Some(r) = rng {
            if self.slip_prob_pct > 0 && (r.next_u32() % 100) < self.slip_prob_pct {
                eff_action = if (r.next_u32() & 1) == 0 {
                    (action + 1) & 3
                } else {
                    (action + 3) & 3
                };
            }
        }

        let x = (state % self.w) as i32;
        let y = (state / self.w) as i32;
        let (dx, dy) = match eff_action {
            0 => (0, -1),
            1 => (1, 0),
            2 => (0, 1),
            _ => (-1, 0),
        };

        let wind = if (x as usize) < 16 { self.wind_up[x as usize] } else { 0 };
        let nx = (x + dx).clamp(0, (self.w - 1) as i32) as usize;
        let ny = (y + dy - wind).clamp(0, (self.h - 1) as i32) as usize;
        let next_s = ny * self.w + nx;

        match self.cells[next_s] {
            CellKind::Wall => (state, -1.5, false),
            CellKind::Cliff => (self.start, -100.0, false),
            CellKind::Goal => (next_s, 10.0, true),
            CellKind::Open => (next_s, -1.0, false),
        }
    }
}
