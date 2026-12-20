use smallvec::SmallVec;

pub const HIST_BINS: usize = 256;
pub const WINDOW_SIZE: usize = 15;

/// Rolling 15-frame luma histogram & normalized Q24 CDF ring buffer.
pub struct RollingCdfBuffer {
    cdfs: [[i32; HIST_BINS]; WINDOW_SIZE],
    means: [f32; WINDOW_SIZE],
    head: usize,
    count: usize,
}

impl RollingCdfBuffer {
    pub fn new() -> Self {
        Self {
            cdfs: [[0; HIST_BINS]; WINDOW_SIZE],
            means: [0.0; WINDOW_SIZE],
            head: 0,
            count: 0,
        }
    }

    /// Computes normalized Q24 CDF (0 .. 1<<24) and mean luma for `y_plane` and pushes into ring.
    pub fn push_frame(&mut self, y_plane: &[u8]) -> ([i32; HIST_BINS], f32) {
        let mut hist = [0u32; HIST_BINS];
        let mut sum: u64 = 0;
        for &px in y_plane {
            hist[px as usize] += 1;
            sum += px as u64;
        }

        let n = y_plane.len() as u64;
        let mean = sum as f32 / n as f32;

        let mut cdf = [0i32; HIST_BINS];
        let mut acc: u64 = 0;
        for i in 0..HIST_BINS {
            acc += hist[i] as u64;
            cdf[i] = ((acc << 24) / n) as i32;
        }

        self.cdfs[self.head] = cdf;
        self.means[self.head] = mean;
        self.head = (self.head + 1) % WINDOW_SIZE;
        if self.count < WINDOW_SIZE {
            self.count += 1;
        }

        (cdf, mean)
    }

    /// Computes temporally smoothed target CDF across the active window using triangular weights.
    pub fn target_cdf(&self, cur_offset_from_head: usize) -> ([i32; HIST_BINS], f32) {
        let mut weights: SmallVec<[f32; WINDOW_SIZE]> = SmallVec::new();
        let active = self.count;
        let center = (active - 1) as i32 - cur_offset_from_head as i32;

        let mut w_sum = 0.0f32;
        for idx in 0..active {
            let dist = (idx as i32 - center).abs() as f32;
            let w = (WINDOW_SIZE as f32 - dist).max(1.0);
            weights.push(w);
            w_sum += w;
        }

        let mut out_cdf = [0i32; HIST_BINS];
        let oldest = (self.head + WINDOW_SIZE - self.count) % WINDOW_SIZE;
        let inv_w = 1.0f32 / w_sum;

        let mut mean_acc = 0.0f32;
        for k in 0..active {
            let slot = (oldest + k) % WINDOW_SIZE;
            mean_acc += self.means[slot] * weights[k] * inv_w;
        }

        for b in 0..HIST_BINS {
            let mut acc = 0.0f32;
            for k in 0..active {
                let slot = (oldest + k) % WINDOW_SIZE;
                acc += (self.cdfs[slot][b] as f32) * weights[k];
            }
            out_cdf[b] = libm::roundf(acc * inv_w) as i32;
        }
        out_cdf[HIST_BINS - 1] = 1 << 24;
        (out_cdf, mean_acc)
    }
}
