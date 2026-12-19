pub const N: usize = 64;
pub const GRID_LEN: usize = N * N;

pub struct GrayScottGrid {
    pub u: [f64; GRID_LEN],
    pub v: [f64; GRID_LEN],
    pub u_next: [f64; GRID_LEN],
    pub v_next: [f64; GRID_LEN],
}

#[derive(Clone, Copy)]
pub struct RegimeConfig {
    pub feed_start: f64,
    pub kill_start: f64,
    pub feed_end: f64,
    pub kill_end: f64,
    pub du: f64,
    pub dv: f64,
    pub dt: f64,
    pub steps: usize,
}

impl GrayScottGrid {
    pub const fn new() -> Self {
        Self {
            u: [1.0; GRID_LEN],
            v: [0.0; GRID_LEN],
            u_next: [1.0; GRID_LEN],
            v_next: [0.0; GRID_LEN],
        }
    }

    pub fn seed_pattern(&mut self, variant: u32) {
        let mut state: u64 = 0x4752415953433030u64 ^ (variant as u64).wrapping_mul(0x9E3779B97F4A7C15);
        for i in 0..GRID_LEN {
            self.u[i] = 1.0;
            self.v[i] = 0.0;
        }

        // Place multiple localized Turing nucleation patches + subtle background noise
        let centers: [(isize, isize, isize); 5] = [
            (20, 20, 4),
            (44, 22, 3),
            (32, 36, 5),
            (18, 46, 3),
            (48, 48, 4),
        ];
        for (idx, &(cx, cy, rad)) in centers.iter().enumerate() {
            let ox = ((variant as isize * 5 + idx as isize * 3) % 7) - 3;
            let oy = ((variant as isize * 7 + idx as isize * 5) % 7) - 3;
            let px = (cx + ox).rem_euclid(N as isize);
            let py = (cy + oy).rem_euclid(N as isize);
            for dy in -rad..=rad {
                for dx in -rad..=rad {
                    if dx * dx + dy * dy <= rad * rad {
                        let x = (px + dx).rem_euclid(N as isize) as usize;
                        let y = (py + dy).rem_euclid(N as isize) as usize;
                        let cell = y * N + x;
                        self.u[cell] = 0.50;
                        self.v[cell] = 0.25;
                    }
                }
            }
        }

        for i in 0..GRID_LEN {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let jitter = ((state >> 40) as f64) * (1.0 / 16777216.0) - 0.5;
            self.u[i] = (self.u[i] + 0.015 * jitter).clamp(0.0, 1.0);
            self.v[i] = (self.v[i] + 0.015 * jitter).clamp(0.0, 1.0);
        }
    }

    /// Advances one time step using the 9-point isotropic Laplacian stencil:
    /// center = -1.0, cardinal neighbors = 0.20, diagonal neighbors = 0.05.
    #[inline(never)]
    pub fn step(&mut self, du: f64, dv: f64, feed: f64, kill: f64, dt: f64) {
        let mask = N - 1;
        for y in 0..N {
            let ym = ((y + N - 1) & mask) * N;
            let y0 = y * N;
            let yp = ((y + 1) & mask) * N;

            for x in 0..N {
                let xm = (x + N - 1) & mask;
                let xp = (x + 1) & mask;
                let c = y0 + x;

                let uc = self.u[c];
                let vc = self.v[c];

                let lap_u = 0.20
                    * (self.u[y0 + xm] + self.u[y0 + xp] + self.u[ym + x] + self.u[yp + x])
                    + 0.05
                        * (self.u[ym + xm]
                            + self.u[ym + xp]
                            + self.u[yp + xm]
                            + self.u[yp + xp])
                    - uc;

                let lap_v = 0.20
                    * (self.v[y0 + xm] + self.v[y0 + xp] + self.v[ym + x] + self.v[yp + x])
                    + 0.05
                        * (self.v[ym + xm]
                            + self.v[ym + xp]
                            + self.v[yp + xm]
                            + self.v[yp + xp])
                    - vc;

                let uvv = uc * vc * vc;
                let du_dt = du * lap_u - uvv + feed * (1.0 - uc);
                let dv_dt = dv * lap_v + uvv - (feed + kill) * vc;

                self.u_next[c] = (uc + dt * du_dt).clamp(0.0, 1.0);
                self.v_next[c] = (vc + dt * dv_dt).clamp(0.0, 1.0);
            }
        }

        self.u.copy_from_slice(&self.u_next);
        self.v.copy_from_slice(&self.v_next);
    }

    pub fn run_regime(&mut self, cfg: &RegimeConfig) {
        let denom = if cfg.steps > 1 { (cfg.steps - 1) as f64 } else { 1.0 };
        for s in 0..cfg.steps {
            let alpha = (s as f64) / denom;
            let feed = cfg.feed_start + alpha * (cfg.feed_end - cfg.feed_start);
            let kill = cfg.kill_start + alpha * (cfg.kill_end - cfg.kill_start);
            self.step(cfg.du, cfg.dv, feed, kill, cfg.dt);
        }
    }
}
