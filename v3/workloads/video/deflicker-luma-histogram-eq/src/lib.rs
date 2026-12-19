mod histogram;

use histogram::{RollingCdfBuffer, HIST_BINS, WINDOW_SIZE};
use libm::{cosf, fabsf, sinf};
use xxhash_rust::xxh64::xxh64;

const FRAME_W: usize = 96;
const FRAME_H: usize = 64;
const FRAME_PIX: usize = FRAME_W * FRAME_H;
const NUM_FRAMES: usize = 24;

extern "C" {
    fn deflicker_cdf_match_tail(src_cdf_ptr: i32, tgt_cdf_ptr: i32, lut_ptr: i32);
    fn deflicker_remap_frame_tail(y_ptr: i32, lut_ptr: i32, n: i32, blend_q8: i32) -> i64;
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[inline]
fn mix64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

/// Synthesizes a 96x64 timelapse luma frame with sky gradient, horizon buildings,
/// moving cloud shadow, and strong fluorescent + exposure-step luminance flicker.
fn synth_flicker_frame(y_out: &mut [u8; FRAME_PIX], frame_idx: usize, rng: &mut u64) {
    let tf = frame_idx as f32;
    // Fluorescent beat (60Hz vs shutter) + sudden timelapse aperture flicker
    let flicker_gain = 1.0 + 0.28 * sinf(tf * 1.45) + if (frame_idx % 5) == 2 { -0.22 } else { 0.08 };
    let flicker_bias = 12.0 * cosf(tf * 1.9);

    let cloud_x = 18.0 + tf * 2.6;

    for y in 0..FRAME_H {
        let yf = y as f32;
        for x in 0..FRAME_W {
            let xf = x as f32;
            let mut base = if y < 28 {
                // Smooth sky gradient with drifting cloud
                let d_cloud = fabsf(xf - cloud_x) + fabsf(yf - 14.0) * 1.8;
                let cloud = if d_cloud < 14.0 { 28.0 * (1.0 - d_cloud / 14.0) } else { 0.0 };
                155.0 - yf * 1.4 + cloud
            } else if y < 44 {
                // Horizon skyline blocks
                let bldg = ((x / 12) * 29 + 17) % 45;
                if y > 28 + (bldg % 12) {
                    58.0 + ((x ^ y) & 15) as f32
                } else {
                    126.0 - yf * 0.6
                }
            } else {
                // Textured foreground street/foliage
                78.0 + ((x * 3 + y * 5 + frame_idx * 2) & 31) as f32
            };

            let grain = ((splitmix64(rng) >> 60) as i32 - 8) as f32 * 0.75;
            base = (base + grain) * flicker_gain + flicker_bias;
            let clamped = if base < 4.0 {
                4
            } else if base > 250.0 {
                250
            } else {
                base as u8
            };
            y_out[y * FRAME_W + x] = clamped;
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut frames = [[0u8; FRAME_PIX]; NUM_FRAMES];
    let mut rng = 0xD3F1_1C4E_2026_0001u64;

    for f in 0..NUM_FRAMES {
        synth_flicker_frame(&mut frames[f], f, &mut rng);
    }

    let mut ring = RollingCdfBuffer::new();
    let mut src_cdfs = [[0i32; HIST_BINS]; NUM_FRAMES];
    let mut orig_means = [0.0f32; NUM_FRAMES];
    let mut lut = [0u8; HIST_BINS];

    // Pre-fill first half-window so temporal neighborhood covers past + future frames
    let half_win = WINDOW_SIZE / 2;
    let mut prefill = 0usize;
    while prefill < half_win && prefill < NUM_FRAMES {
        let (cdf, mean) = ring.push_frame(&frames[prefill]);
        src_cdfs[prefill] = cdf;
        orig_means[prefill] = mean;
        prefill += 1;
    }

    let mut digest = 14695981039346656037u64;
    let mut raw_mean_var_acc = 0.0f32;
    let mut out_mean_var_acc = 0.0f32;
    let mut prev_out_mean = 0.0f32;

    for f in 0..NUM_FRAMES {
        let lookahead = f + half_win;
        if lookahead < NUM_FRAMES && lookahead >= prefill {
            let (cdf, mean) = ring.push_frame(&frames[lookahead]);
            src_cdfs[lookahead] = cdf;
            orig_means[lookahead] = mean;
        }

        let cur_offset = if f + half_win < NUM_FRAMES {
            half_win
        } else {
            NUM_FRAMES - 1 - f
        };

        let (tgt_cdf, tgt_mean) = ring.target_cdf(cur_offset);
        let src_cdf = &src_cdfs[f];

        unsafe {
            deflicker_cdf_match_tail(
                src_cdf.as_ptr() as i32,
                tgt_cdf.as_ptr() as i32,
                lut.as_mut_ptr() as i32,
            );
        }

        // Apply 88% deflicker blend (225/256) to preserve local contrast while eliminating flicker
        let sum_after = unsafe {
            deflicker_remap_frame_tail(
                frames[f].as_mut_ptr() as i32,
                lut.as_ptr() as i32,
                FRAME_PIX as i32,
                225,
            )
        };
        let out_mean = sum_after as f32 / FRAME_PIX as f32;

        if f > 0 {
            let dm_raw = orig_means[f] - orig_means[f - 1];
            let dm_out = out_mean - prev_out_mean;
            raw_mean_var_acc += dm_raw * dm_raw;
            out_mean_var_acc += dm_out * dm_out;
        }
        prev_out_mean = out_mean;

        let h_frame = xxh64(&frames[f], (f as u64) + 1);
        digest = mix64(digest, h_frame);
        digest = mix64(digest, (tgt_mean * 100.0) as i64 as u64);
        digest = mix64(digest, (out_mean * 100.0) as i64 as u64);
    }

    digest = mix64(digest, (raw_mean_var_acc * 10.0) as u64);
    digest = mix64(digest, (out_mean_var_acc * 10.0) as u64);
    digest
}
