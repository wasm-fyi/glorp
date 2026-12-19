use core::arch::wasm32::*;
use core::f32::consts::PI;
use libm::{cosf, log1pf};
use microfft::real::rfft_1024;

pub const FFT_SIZE: usize = 1024;
pub const NUM_BINS: usize = FFT_SIZE / 2; // 512 positive frequency bins
pub const HOP_SIZE: usize = 256;
pub const MAX_FRAMES: usize = 260;
pub const MEDIAN_WINDOW: usize = 15; // +/- 7 frames around current frame

#[repr(align(16))]
pub struct AlignedF32<const N: usize>(pub [f32; N]);

pub struct OnsetTrackerState {
    pub hann: AlignedF32<FFT_SIZE>,
    pub frame: AlignedF32<FFT_SIZE>,
    pub mag_curr: AlignedF32<NUM_BINS>,
    pub mag_prev: AlignedF32<NUM_BINS>,
    pub flux: [f32; MAX_FRAMES],
    pub thresh: [f32; MAX_FRAMES],
    pub onset_frames: [u16; MAX_FRAMES],
    pub num_frames: usize,
    pub num_onsets: usize,
}

impl OnsetTrackerState {
    pub const fn new() -> Self {
        Self {
            hann: AlignedF32([0.0; FFT_SIZE]),
            frame: AlignedF32([0.0; FFT_SIZE]),
            mag_curr: AlignedF32([0.0; NUM_BINS]),
            mag_prev: AlignedF32([0.0; NUM_BINS]),
            flux: [0.0; MAX_FRAMES],
            thresh: [0.0; MAX_FRAMES],
            onset_frames: [0; MAX_FRAMES],
            num_frames: 0,
            num_onsets: 0,
        }
    }

    pub fn init(&mut self) {
        for (i, w) in self.hann.0.iter_mut().enumerate() {
            *w = 0.5 * (1.0 - cosf(2.0 * PI * (i as f32) / (FFT_SIZE as f32)));
        }
        self.mag_curr.0.fill(0.0);
        self.mag_prev.0.fill(0.0);
        self.flux.fill(0.0);
        self.thresh.fill(0.0);
        self.onset_frames.fill(0);
        self.num_frames = 0;
        self.num_onsets = 0;
    }
}

/// Apply Hann window to `samples` into `dst` using Wasm SIMD128.
#[inline]
fn apply_hann_simd(samples: &[f32], hann: &[f32; FFT_SIZE], dst: &mut [f32; FFT_SIZE]) {
    let mut i = 0;
    while i < FFT_SIZE {
        unsafe {
            let s = v128_load(samples.as_ptr().add(i) as *const v128);
            let w = v128_load(hann.as_ptr().add(i) as *const v128);
            v128_store(dst.as_mut_ptr().add(i) as *mut v128, f32x4_mul(s, w));
        }
        i += 4;
    }
}

/// Compute magnitude spectrum |X[k]| for 512 bins using Wasm SIMD128 (4 complex bins per iteration).
/// `spec` holds interleaved (re, im) pairs for bins 0..512 (packed as 512 Complex<f32>).
#[inline]
fn compute_magnitudes_simd(spec: &[microfft::Complex32; NUM_BINS], mag_out: &mut [f32; NUM_BINS]) {
    let ptr = spec.as_ptr() as *const f32;
    let out_ptr = mag_out.as_mut_ptr();
    let mut k = 0;
    while k < NUM_BINS {
        unsafe {
            // Load 4 Complex<f32> = 8 floats = 2 x v128:
            // v0 = [re0, im0, re1, im1], v1 = [re2, im2, re3, im3]
            let v0 = v128_load(ptr.add(k * 2) as *const v128);
            let v1 = v128_load(ptr.add(k * 2 + 4) as *const v128);
            let sq0 = f32x4_mul(v0, v0);
            let sq1 = f32x4_mul(v1, v1);
            // Deinterleave re^2 and im^2 into 4-wide vectors
            let re2 = i32x4_shuffle::<0, 2, 4, 6>(sq0, sq1);
            let im2 = i32x4_shuffle::<1, 3, 5, 7>(sq0, sq1);
            let mag = f32x4_sqrt(f32x4_add(re2, im2));
            v128_store(out_ptr.add(k) as *mut v128, mag);
        }
        k += 4;
    }
}

/// Compute half-wave rectified spectral flux using Wasm SIMD128:
/// flux = sum_{k=0..511} max(0, cur[k] - prev[k])
/// and update `prev` = `cur` in-place.
#[inline]
fn spectral_flux_hwr_simd(cur: &[f32; NUM_BINS], prev: &mut [f32; NUM_BINS]) -> f32 {
    let zero = f32x4_splat(0.0);
    let mut acc = zero;
    let mut k = 0;
    while k < NUM_BINS {
        unsafe {
            let c = v128_load(cur.as_ptr().add(k) as *const v128);
            let p = v128_load(prev.as_ptr().add(k) as *const v128);
            let diff = f32x4_sub(c, p);
            let hwr = f32x4_max(diff, zero);
            acc = f32x4_add(acc, hwr);
            v128_store(prev.as_mut_ptr().add(k) as *mut v128, c);
        }
        k += 4;
    }
    f32x4_extract_lane::<0>(acc)
        + f32x4_extract_lane::<1>(acc)
        + f32x4_extract_lane::<2>(acc)
        + f32x4_extract_lane::<3>(acc)
}

/// Insertion sort on small fixed window for exact adaptive median computation.
#[inline]
fn window_median_and_mean(buf: &[f32], len: usize) -> (f32, f32) {
    let mut tmp = [0.0f32; MEDIAN_WINDOW];
    let mut sum = 0.0f32;
    for i in 0..len {
        let v = buf[i];
        tmp[i] = v;
        sum += v;
    }
    for i in 1..len {
        let key = tmp[i];
        let mut j = i;
        while j > 0 && tmp[j - 1] > key {
            tmp[j] = tmp[j - 1];
            j -= 1;
        }
        tmp[j] = key;
    }
    (tmp[len / 2], sum / (len as f32))
}

pub fn run_onset_detection(audio: &[f32], state: &mut OnsetTrackerState) {
    state.init();

    let mut frame_idx = 0usize;
    let mut offset = 0usize;
    while offset + FFT_SIZE <= audio.len() && frame_idx < MAX_FRAMES {
        apply_hann_simd(&audio[offset..offset + FFT_SIZE], &state.hann.0, &mut state.frame.0);

        let spec = rfft_1024(&mut state.frame.0);
        // Nyquist is packed in spec[0].im for microfft::real::rfft_1024; clear DC/Nyquist imaginary slot
        // and use standard log-magnitude compression log(1 + |X[k]|) for perceptual sensitivity.
        let nyquist = libm::fabsf(spec[0].im);
        spec[0].im = 0.0;

        compute_magnitudes_simd(spec, &mut state.mag_curr.0);
        for m in state.mag_curr.0.iter_mut() {
            *m = log1pf(*m);
        }

        let flux_val = if frame_idx == 0 {
            // Seed prev_mag on frame 0 without spiking onset flux
            state.mag_prev.0.copy_from_slice(&state.mag_curr.0);
            let _ = nyquist;
            0.0
        } else {
            let base_flux = spectral_flux_hwr_simd(&state.mag_curr.0, &mut state.mag_prev.0);
            (base_flux + 0.001 * log1pf(nyquist)) / (NUM_BINS as f32)
        };

        state.flux[frame_idx] = flux_val;
        frame_idx += 1;
        offset += HOP_SIZE;
    }
    state.num_frames = frame_idx;

    // 3-tap [0.25, 0.5, 0.25] zero-phase smoothing of the onset detection function
    // to suppress bin-wise stochastic noise ripple in percussive tails.
    let mut smoothed = [0.0f32; MAX_FRAMES];
    if state.num_frames >= 3 {
        smoothed[0] = state.flux[0];
        for t in 1..(state.num_frames - 1) {
            smoothed[t] = 0.25 * state.flux[t - 1] + 0.5 * state.flux[t] + 0.25 * state.flux[t + 1];
        }
        smoothed[state.num_frames - 1] = state.flux[state.num_frames - 1];
        state.flux[..state.num_frames].copy_from_slice(&smoothed[..state.num_frames]);
    }

    // Adaptive median + mean threshold + peak-picking with refractory period
    let half = MEDIAN_WINDOW / 2;
    let mut last_onset: isize = -100;
    const MIN_IOI_FRAMES: isize = 24; // ~139ms refractory window at 256/44100s hop
    const DELTA: f32 = 0.10;
    const MEDIAN_WEIGHT: f32 = 2.0;
    const MEAN_WEIGHT: f32 = 0.5;

    let mut win_buf = [0.0f32; MEDIAN_WINDOW];
    for t in 1..state.num_frames.saturating_sub(1) {
        let lo = t.saturating_sub(half);
        let hi = (t + half + 1).min(state.num_frames);
        let wlen = hi - lo;
        win_buf[..wlen].copy_from_slice(&state.flux[lo..hi]);

        let (med, mean) = window_median_and_mean(&win_buf, wlen);
        let th = DELTA + MEDIAN_WEIGHT * med + MEAN_WEIGHT * mean;
        state.thresh[t] = th;

        let cur = state.flux[t];
        if cur > th && cur >= state.flux[t - 1] && cur > state.flux[t + 1] {
            if (t as isize) - last_onset >= MIN_IOI_FRAMES {
                state.onset_frames[state.num_onsets] = t as u16;
                state.num_onsets += 1;
                last_onset = t as isize;
            }
        }
    }
}
