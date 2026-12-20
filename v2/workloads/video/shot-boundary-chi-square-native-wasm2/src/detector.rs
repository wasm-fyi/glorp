use smallvec::SmallVec;

pub const HSV_BINS: usize = 64; // 4 H x 4 S x 4 V
const WINDOW_CAP: usize = 8;

#[derive(Clone, Copy, Debug)]
pub struct ShotCut {
    pub frame_idx: u32,
    pub chi_q16: u32,
    pub thresh_q16: u32,
}

#[inline]
pub fn rgb_to_hsv_bin(r: u8, g: u8, b: u8) -> usize {
    let rf = r as i32;
    let gf = g as i32;
    let bf = b as i32;

    let max_c = rf.max(gf).max(bf);
    let min_c = rf.min(gf).min(bf);
    let delta = max_c - min_c;

    // 8 H x 4 S x 2 V = 64 bins
    let v_bin = if max_c >= 128 { 1usize } else { 0usize };

    let s_bin = if max_c == 0 {
        0
    } else {
        (((delta * 255) / max_c) >> 6).min(3) as usize
    };

    let h_bin = if delta == 0 {
        0
    } else {
        // Hue scaled to [0..240) where each 60-degree sector is 40 units
        let mut h_raw = if max_c == rf {
            (40 * (gf - bf)) / delta
        } else if max_c == gf {
            80 + (40 * (bf - rf)) / delta
        } else {
            160 + (40 * (rf - gf)) / delta
        };
        if h_raw < 0 {
            h_raw += 240;
        }
        ((h_raw * 8) / 240).clamp(0, 7) as usize
    };

    (h_bin << 3) | (s_bin << 1) | v_bin
}

pub fn compute_hsv_histogram(rgb: &[u8]) -> [u32; HSV_BINS] {
    let mut hist = [0u32; HSV_BINS];
    let mut i = 0;
    while i + 2 < rgb.len() {
        let bin = rgb_to_hsv_bin(rgb[i], rgb[i + 1], rgb[i + 2]);
        hist[bin] += 1;
        i += 3;
    }
    hist
}

/// Normalized symmetric chi-square histogram distance in [0.0, 1.0].
pub fn chi_square_distance(h1: &[u32; HSV_BINS], h2: &[u32; HSV_BINS]) -> f64 {
    let sum1: u64 = h1.iter().map(|&v| v as u64).sum();
    let sum2: u64 = h2.iter().map(|&v| v as u64).sum();
    if sum1 == 0 || sum2 == 0 {
        return 0.0;
    }
    let inv1 = 1.0 / (sum1 as f64);
    let inv2 = 1.0 / (sum2 as f64);

    let mut acc = 0.0f64;
    for i in 0..HSV_BINS {
        let p = (h1[i] as f64) * inv1;
        let q = (h2[i] as f64) * inv2;
        let denom = p + q;
        if denom > 1e-12 {
            let diff = p - q;
            acc += (diff * diff) / denom;
        }
    }
    0.5 * acc
}

#[inline]
fn sqrt_approx(x: f64) -> f64 {
    if x <= 0.0 {
        return 0.0;
    }
    let mut g = if x > 1.0 { x * 0.5 } else { 1.0 };
    for _ in 0..12 {
        g = 0.5 * (g + x / g);
    }
    g
}

pub struct SlidingWindowDetector {
    window: [f64; WINDOW_CAP],
    count: usize,
    head: usize,
    last_cut_frame: i32,
    pub min_threshold: f64,
    pub std_mult: f64,
    pub refractory_frames: i32,
}

impl SlidingWindowDetector {
    pub fn new(min_threshold: f64, std_mult: f64, refractory_frames: i32) -> Self {
        Self {
            window: [0.0; WINDOW_CAP],
            count: 0,
            head: 0,
            last_cut_frame: -100,
            min_threshold,
            std_mult,
            refractory_frames,
        }
    }

    pub fn current_threshold(&self) -> f64 {
        if self.count == 0 {
            return self.min_threshold;
        }
        let n = self.count as f64;
        let mut sum = 0.0;
        for i in 0..self.count {
            sum += self.window[i];
        }
        let mean = sum / n;
        let mut var = 0.0;
        for i in 0..self.count {
            let d = self.window[i] - mean;
            var += d * d;
        }
        let std = sqrt_approx(var / n);
        let adaptive = mean + self.std_mult * std;
        if adaptive > self.min_threshold {
            adaptive
        } else {
            self.min_threshold
        }
    }

    pub fn observe(&mut self, frame_idx: u32, dist: f64, cuts: &mut SmallVec<[ShotCut; 16]>) -> f64 {
        let thresh = self.current_threshold();
        let since_last = (frame_idx as i32) - self.last_cut_frame;
        let is_cut = dist > thresh && since_last >= self.refractory_frames;

        if is_cut {
            self.last_cut_frame = frame_idx as i32;
            cuts.push(ShotCut {
                frame_idx,
                chi_q16: (dist * 65536.0 + 0.5) as u32,
                thresh_q16: (thresh * 65536.0 + 0.5) as u32,
            });
        } else {
            // Only push non-cut baseline distances into sliding window so cuts don't inflate future thresholds
            self.window[self.head] = dist;
            self.head = (self.head + 1) % WINDOW_CAP;
            if self.count < WINDOW_CAP {
                self.count += 1;
            }
        }
        thresh
    }
}
