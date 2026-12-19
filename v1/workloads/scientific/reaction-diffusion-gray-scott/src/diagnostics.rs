use crate::gray_scott::{GrayScottGrid, GRID_LEN, N};
use microfft::Complex32;

pub struct SpectralSummary {
    pub mean_v: f64,
    pub var_v: f64,
    pub grad_energy: f64,
    pub dominant_k: u32,
    pub peak_power: f64,
    pub spectral_entropy: f64,
}

pub struct SpectralScratch {
    pub grid: [Complex32; GRID_LEN],
    pub col: [Complex32; N],
    pub radial_pwr: [f64; N],
}

impl SpectralScratch {
    pub const fn new() -> Self {
        Self {
            grid: [Complex32 { re: 0.0, im: 0.0 }; GRID_LEN],
            col: [Complex32 { re: 0.0, im: 0.0 }; N],
            radial_pwr: [0.0; N],
        }
    }
}

pub fn analyze_pattern(gs: &GrayScottGrid, scratch: &mut SpectralScratch) -> SpectralSummary {
    let mut sum_v = 0.0f64;
    for i in 0..GRID_LEN {
        sum_v += gs.v[i];
    }
    let mean_v = sum_v / (GRID_LEN as f64);

    let mut var_v = 0.0f64;
    let mut grad_energy = 0.0f64;
    let mask = N - 1;

    for y in 0..N {
        let y0 = y * N;
        let yp = ((y + 1) & mask) * N;
        for x in 0..N {
            let xp = (x + 1) & mask;
            let c = y0 + x;
            let dv = gs.v[c] - mean_v;
            var_v += dv * dv;

            let dx = gs.v[y0 + xp] - gs.v[c];
            let dy = gs.v[yp + x] - gs.v[c];
            grad_energy += dx * dx + dy * dy;

            scratch.grid[c] = Complex32::new(dv as f32, 0.0);
        }
    }
    var_v /= GRID_LEN as f64;
    grad_energy /= GRID_LEN as f64;

    // 2D separable FFT via microfft::complex::cfft_64
    for y in 0..N {
        let row_start = y * N;
        let row_slice: &mut [Complex32; N] = (&mut scratch.grid[row_start..row_start + N])
            .try_into()
            .unwrap();
        let _ = microfft::complex::cfft_64(row_slice);
    }

    for x in 0..N {
        for y in 0..N {
            scratch.col[y] = scratch.grid[y * N + x];
        }
        let _ = microfft::complex::cfft_64(&mut scratch.col);
        for y in 0..N {
            scratch.grid[y * N + x] = scratch.col[y];
        }
    }

    // Radial power spectrum P(k) over integer frequency shells
    for k in 0..N {
        scratch.radial_pwr[k] = 0.0;
    }

    let nh = (N / 2) as isize;
    for ky in 0..N {
        let sky = if (ky as isize) <= nh {
            ky as isize
        } else {
            ky as isize - N as isize
        };
        for kx in 0..N {
            let skx = if (kx as isize) <= nh {
                kx as isize
            } else {
                kx as isize - N as isize
            };
            let c = scratch.grid[ky * N + kx];
            let pwr = (c.re as f64) * (c.re as f64) + (c.im as f64) * (c.im as f64);
            let kr = libm::sqrt((skx * skx + sky * sky) as f64);
            let bin = (kr + 0.5) as usize;
            if bin > 0 && bin < N {
                scratch.radial_pwr[bin] += pwr;
            }
        }
    }

    let mut total_pwr = 0.0f64;
    let mut dominant_k = 0u32;
    let mut peak_power = -1.0f64;
    for k in 1..(N / 2) {
        let p = scratch.radial_pwr[k];
        total_pwr += p;
        if p > peak_power {
            peak_power = p;
            dominant_k = k as u32;
        }
    }

    let mut entropy = 0.0f64;
    if total_pwr > 1e-18 {
        for k in 1..(N / 2) {
            let prob = scratch.radial_pwr[k] / total_pwr;
            if prob > 1e-15 {
                entropy -= prob * libm::log(prob);
            }
        }
    }

    SpectralSummary {
        mean_v,
        var_v,
        grad_energy,
        dominant_k,
        peak_power,
        spectral_entropy: entropy,
    }
}
