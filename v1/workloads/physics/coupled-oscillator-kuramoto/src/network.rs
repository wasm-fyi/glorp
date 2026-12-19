use core::f64::consts::PI;

pub const N_OSC: usize = 256;
pub const DEGREE_LOCAL: usize = 6; // +3/-3 ring neighbors + 2 long-range shortcuts = 8 edges/node
pub const MAX_EDGES: usize = N_OSC * 10;

pub struct KuramotoNetwork {
    pub theta: [f64; N_OSC],
    pub omega: [f64; N_OSC],
    pub row_ptr: [u16; N_OSC + 1],
    pub col_idx: [u16; MAX_EDGES],
    pub weight: [f64; MAX_EDGES],
    pub lag: [f64; MAX_EDGES],
    pub degree_sum: [f64; N_OSC],
}

#[inline]
pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline]
fn rand_unit(state: &mut u64) -> f64 {
    let bits = splitmix64(state) >> 11;
    (bits as f64) * (1.0 / ((1u64 << 53) as f64))
}

impl KuramotoNetwork {
    pub const fn new() -> Self {
        Self {
            theta: [0.0; N_OSC],
            omega: [0.0; N_OSC],
            row_ptr: [0; N_OSC + 1],
            col_idx: [0; MAX_EDGES],
            weight: [0.0; MAX_EDGES],
            lag: [0.0; MAX_EDGES],
            degree_sum: [0.0; N_OSC],
        }
    }

    pub fn build_small_world(&mut self, seed: u64) {
        let mut rng = seed;

        // Deterministic bounded natural frequency distribution (zero-mean)
        let mut mean_w = 0.0;
        let mut i = 0;
        while i < N_OSC {
            // Sum of 3 uniforms minus 1.5 gives smooth quasi-Gaussian spread in [-1.5, 1.5]
            let u = rand_unit(&mut rng) + rand_unit(&mut rng) + rand_unit(&mut rng) - 1.5;
            self.omega[i] = u * 0.85;
            mean_w += self.omega[i];
            i += 1;
        }
        mean_w /= N_OSC as f64;
        i = 0;
        while i < N_OSC {
            self.omega[i] -= mean_w;
            i += 1;
        }

        // Build sparse CSR adjacency: ring k=+/-1..3 plus 2 deterministic small-world chords
        let mut edge_cursor: usize = 0;
        i = 0;
        while i < N_OSC {
            self.row_ptr[i] = edge_cursor as u16;
            let mut w_sum = 0.0;

            let half_deg = (DEGREE_LOCAL / 2) as isize;
            let mut off = -half_deg;
            while off <= half_deg {
                if off != 0 {
                    let nb = ((i as isize + off).rem_euclid(N_OSC as isize)) as usize;
                    let w = 0.70 + 0.60 * rand_unit(&mut rng);
                    let alpha = 0.04 * (rand_unit(&mut rng) - 0.5);
                    self.col_idx[edge_cursor] = nb as u16;
                    self.weight[edge_cursor] = w;
                    self.lag[edge_cursor] = alpha;
                    w_sum += w;
                    edge_cursor += 1;
                }
                off += 1;
            }

            // Two long-range modular shortcuts
            let sc1 = (i + 37 + ((splitmix64(&mut rng) as usize) & 31)) % N_OSC;
            let sc2 = (i + 113 + ((splitmix64(&mut rng) as usize) & 31)) % N_OSC;
            for &nb in &[sc1, sc2] {
                if nb != i {
                    let w = 0.90 + 0.50 * rand_unit(&mut rng);
                    self.col_idx[edge_cursor] = nb as u16;
                    self.weight[edge_cursor] = w;
                    self.lag[edge_cursor] = 0.02;
                    w_sum += w;
                    edge_cursor += 1;
                }
            }

            self.degree_sum[i] = if w_sum > 1e-9 { w_sum } else { 1.0 };
            i += 1;
        }
        self.row_ptr[N_OSC] = edge_cursor as u16;
    }

    pub fn reset_phases(&mut self, seed: u64) {
        let mut rng = seed;
        let mut i = 0;
        while i < N_OSC {
            self.theta[i] = (rand_unit(&mut rng) * 2.0 - 1.0) * PI;
            i += 1;
        }
    }
}
