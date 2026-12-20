pub const N: usize = 64;
pub const GRID_LEN: usize = N * N;

pub struct AllenCahnGrid {
    pub phi: [f64; GRID_LEN],
    pub next: [f64; GRID_LEN],
    pub eps2: f64,
    pub dt: f64,
}

impl AllenCahnGrid {
    pub const fn new(eps: f64, dt: f64) -> Self {
        Self {
            phi: [0.0; GRID_LEN],
            next: [0.0; GRID_LEN],
            eps2: eps * eps,
            dt,
        }
    }

    pub fn init_circular_grain(&mut self, r0: f64, eps: f64) {
        let inv_w = 1.0 / (libm::sqrt(2.0) * eps);
        let cx = (N as f64) * 0.5;
        let cy = (N as f64) * 0.5;
        for y in 0..N {
            let dy = (y as f64) + 0.5 - cy;
            for x in 0..N {
                let dx = (x as f64) + 0.5 - cx;
                let r = libm::sqrt(dx * dx + dy * dy);
                self.phi[y * N + x] = libm::tanh((r0 - r) * inv_w);
            }
        }
    }

    pub fn init_polycrystal(&mut self, eps: f64) {
        let mut rng: u64 = 0xA11E_C447_2026_0001;
        let inv_w = 1.0 / (libm::sqrt(2.0) * eps);
        // 12 deterministic grain nuclei
        let mut seeds_x = [0.0f64; 12];
        let mut seeds_y = [0.0f64; 12];
        let mut seeds_r = [0.0f64; 12];
        let mut seeds_s = [1.0f64; 12];
        for i in 0..12 {
            rng = splitmix64(rng);
            seeds_x[i] = ((rng & 0xFFFF) as f64 / 65536.0) * (N as f64);
            rng = splitmix64(rng);
            seeds_y[i] = ((rng & 0xFFFF) as f64 / 65536.0) * (N as f64);
            rng = splitmix64(rng);
            seeds_r[i] = 5.0 + ((rng & 0xFFFF) as f64 / 65536.0) * 7.5;
            seeds_s[i] = if (i & 1) == 0 { 1.0 } else { -1.0 };
        }

        for y in 0..N {
            for x in 0..N {
                let px = (x as f64) + 0.5;
                let py = (y as f64) + 0.5;
                let mut val = -0.25 + 0.12 * libm::sin(px * 0.25) * libm::cos(py * 0.25);
                for i in 0..12 {
                    let mut dx = px - seeds_x[i];
                    let mut dy = py - seeds_y[i];
                    if dx > (N as f64) * 0.5 { dx -= N as f64; }
                    if dx < -(N as f64) * 0.5 { dx += N as f64; }
                    if dy > (N as f64) * 0.5 { dy -= N as f64; }
                    if dy < -(N as f64) * 0.5 { dy += N as f64; }
                    let r = libm::sqrt(dx * dx + dy * dy);
                    let contrib = 0.5 * (1.0 + libm::tanh((seeds_r[i] - r) * inv_w));
                    val += seeds_s[i] * contrib;
                }
                if val > 1.0 { val = 1.0; }
                if val < -1.0 { val = -1.0; }
                self.phi[y * N + x] = val;
            }
        }
    }

    pub fn step(&mut self) {
        let eps2 = self.eps2;
        let dt = self.dt;
        for y in 0..N {
            let ym = if y == 0 { N - 1 } else { y - 1 };
            let yp = if y + 1 == N { 0 } else { y + 1 };
            let row = y * N;
            let row_m = ym * N;
            let row_p = yp * N;
            for x in 0..N {
                let xm = if x == 0 { N - 1 } else { x - 1 };
                let xp = if x + 1 == N { 0 } else { x + 1 };

                let c = self.phi[row + x];
                let card = self.phi[row + xm]
                    + self.phi[row + xp]
                    + self.phi[row_m + x]
                    + self.phi[row_p + x];
                let diag = self.phi[row_m + xm]
                    + self.phi[row_m + xp]
                    + self.phi[row_p + xm]
                    + self.phi[row_p + xp];

                // Isotropic 9-point Mehrstellen Laplacian (dx = 1)
                let lap = (4.0 * card + diag - 20.0 * c) * (1.0 / 6.0);
                // Double-well derivative W'(phi) = phi^3 - phi
                let reaction = c * c * c - c;
                self.next[row + x] = c + dt * (eps2 * lap - reaction);
            }
        }
        self.phi.copy_from_slice(&self.next);
    }

    pub fn free_energy(&self) -> f64 {
        let mut energy = 0.0;
        let half_eps2 = 0.5 * self.eps2;
        for y in 0..N {
            let yp = if y + 1 == N { 0 } else { y + 1 };
            let row = y * N;
            let row_p = yp * N;
            for x in 0..N {
                let xp = if x + 1 == N { 0 } else { x + 1 };
                let c = self.phi[row + x];
                let gx = self.phi[row + xp] - c;
                let gy = self.phi[row_p + x] - c;
                let well = 0.25 * (c * c - 1.0) * (c * c - 1.0);
                energy += well + half_eps2 * (gx * gx + gy * gy);
            }
        }
        energy
    }

    pub fn positive_area(&self) -> f64 {
        let mut area = 0.0;
        for i in 0..GRID_LEN {
            if self.phi[i] > 0.0 {
                area += 1.0;
            }
        }
        area
    }
}

#[inline(always)]
fn splitmix64(mut x: u64) -> u64 {
    x = x.wrapping_add(0x9e37_79b9_7f4a_7c15);
    x = (x ^ (x >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    x = (x ^ (x >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    x ^ (x >> 31)
}
