//! Long-Term Predictor (Adaptive Pitch Codebook) with open-loop estimation
//! and closed-loop integer/subframe pitch lag search + gain quantization.

use crate::lpc::SUBFRAME_LEN;
use crate::perceptual::dot_rsimd;

pub const EXC_HIST_LEN: usize = 160;
pub const MIN_PITCH: usize = 20;
pub const MAX_PITCH: usize = 143;

/// Open-loop pitch period estimation across `exc_buf[EXC_HIST_LEN .. EXC_HIST_LEN + frame_len]`.
pub fn open_loop_pitch(exc_buf: &[f32], offset: usize, len: usize) -> usize {
    let cur = &exc_buf[offset..offset + len];
    let mut best_lag = 60usize;
    let mut best_score = -1.0f32;

    for lag in (MIN_PITCH..=MAX_PITCH).step_by(2) {
        let past = &exc_buf[(offset - lag)..(offset - lag + len)];
        let corr = dot_rsimd(cur, past);
        let energy = dot_rsimd(past, past) + 1.0;
        let score = (corr * corr.abs()) / energy;
        if score > best_score {
            best_score = score;
            best_lag = lag;
        }
    }
    best_lag
}

/// Closed-loop adaptive codebook search around `open_lag +/- 6` in the weighted
/// target domain `target[0..40]` using weighted synthesis impulse response `h[0..40]`.
/// Returns `(best_lag, quantized_gp, filtered_ltp, adaptive_exc)`.
pub fn closed_loop_ltp(
    exc_buf: &[f32],
    exc_pos: usize,
    open_lag: usize,
    h: &[f32; SUBFRAME_LEN],
    target: &[f32; SUBFRAME_LEN],
) -> (usize, f32, [f32; SUBFRAME_LEN], [f32; SUBFRAME_LEN]) {
    let lo = open_lag.saturating_sub(6).max(MIN_PITCH);
    let hi = (open_lag + 6).min(MAX_PITCH);

    let mut best_lag = lo;
    let mut best_gain = 0.0f32;
    let mut best_metric = -1.0f32;
    let mut best_y = [0.0f32; SUBFRAME_LEN];
    let mut best_v = [0.0f32; SUBFRAME_LEN];

    let mut v = [0.0f32; SUBFRAME_LEN];
    let mut y = [0.0f32; SUBFRAME_LEN];

    for lag in lo..=hi {
        // Adaptive excitation vector (wrap if lag < SUBFRAME_LEN)
        for n in 0..SUBFRAME_LEN {
            let idx = n % lag;
            v[n] = exc_buf[exc_pos - lag + idx];
        }
        // Zero-state convolution y = v * h
        for n in 0..SUBFRAME_LEN {
            let mut acc = 0.0f32;
            for k in 0..=n {
                acc += v[k] * h[n - k];
            }
            y[n] = acc;
        }

        let xy = dot_rsimd(target, &y);
        let yy = dot_rsimd(&y, &y) + 1e-4;
        let gp = (xy / yy).clamp(0.0, 1.2);
        let metric = xy * gp;
        if metric > best_metric {
            best_metric = metric;
            best_lag = lag;
            best_gain = gp;
            best_y = y;
            best_v = v;
        }
    }

    // 4-bit uniform scalar quantization of LTP pitch gain in [0.0, 1.2]
    let q_idx = ((best_gain / 1.2) * 15.0 + 0.5) as i32;
    let q_gp = (q_idx.clamp(0, 15) as f32 / 15.0) * 1.2;

    (best_lag, q_gp, best_y, best_v)
}
