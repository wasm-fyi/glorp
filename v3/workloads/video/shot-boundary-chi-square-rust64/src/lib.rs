#![no_std]

extern crate alloc;

mod alloc_bump;
mod detector;

use alloc::vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use detector::{
    chi_square_distance, compute_hsv_histogram, SlidingWindowDetector, ShotCut, HSV_BINS,
};
use smallvec::SmallVec;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

const FRAME_W: usize = 64;
const FRAME_H: usize = 48;
const FRAME_BYTES: usize = FRAME_W * FRAME_H * 3;

fn synth_shot_frame(buf: &mut [u8], frame_idx: usize) {
    // Editorial sequence across 36 frames:
    //   0..=9  : Shot A (warm amber indoor pan)
    //   10..=19: Shot B (cool blue night exterior) -> HARD CUT at 10
    //   20..=24: Gradual 5-step cross-dissolve B -> C (spatial mix)
    //   25..=28: Shot C (emerald forest canopy)
    //   29..=35: Shot D (crimson/violet stage)   -> HARD CUT at 29
    for y in 0..FRAME_H {
        for x in 0..FRAME_W {
            let (r, g, b): (i32, i32, i32) = if frame_idx < 10 {
                let pan = (frame_idx as i32) * 2;
                (
                    175 + (((x as i32 + pan) * 50) / FRAME_W as i32),
                    110 + ((y as i32 * 45) / FRAME_H as i32),
                    35 + ((x ^ y) as i32 & 15),
                )
            } else if frame_idx < 20 {
                let pan = ((frame_idx - 10) as i32) * 2;
                (
                    18 + ((x as i32 * 20) / FRAME_W as i32),
                    42 + ((y as i32 * 55) / FRAME_H as i32),
                    145 + (((x as i32 + pan) * 70) / FRAME_W as i32),
                )
            } else if frame_idx < 25 {
                // Smooth spatial wipe/dissolve from Shot B to Shot C (16% per frame)
                let cutoff = ((frame_idx - 19) * FRAME_W) / 6;
                if x >= cutoff {
                    (
                        18 + ((x as i32 * 20) / FRAME_W as i32),
                        42 + ((y as i32 * 55) / FRAME_H as i32),
                        145 + ((x as i32 * 70) / FRAME_W as i32),
                    )
                } else {
                    (
                        30 + ((x as i32 * 25) / FRAME_W as i32),
                        165 + ((y as i32 * 55) / FRAME_H as i32),
                        40 + ((x ^ y) as i32 & 15),
                    )
                }
            } else if frame_idx < 29 {
                let pan = ((frame_idx - 25) as i32) * 2;
                (
                    30 + ((x as i32 * 25) / FRAME_W as i32),
                    165 + (((y as i32 + pan) * 55) / FRAME_H as i32),
                    40 + ((x ^ y) as i32 & 15),
                )
            } else {
                let pulse = ((frame_idx - 29) as i32) * 3;
                (
                    195 + ((x as i32 * 40) / FRAME_W as i32),
                    24 + ((y as i32 * 20) / FRAME_H as i32),
                    115 + pulse,
                )
            };

            let idx = (y * FRAME_W + x) * 3;
            buf[idx] = r.clamp(0, 255) as u8;
            buf[idx + 1] = g.clamp(0, 255) as u8;
            buf[idx + 2] = b.clamp(0, 255) as u8;
        }
    }
}

fn verify_kat() -> u64 {
    let h_black = [100u32, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    let mut h_other = [0u32; HSV_BINS];
    h_other[63] = 100;

    let d_same = chi_square_distance(&h_black, &h_black);
    if d_same > 1e-12 {
        return 0xDEAD_0001;
    }
    let d_orth = chi_square_distance(&h_black, &h_other);
    if (d_orth - 1.0).abs() > 1e-9 {
        return 0xDEAD_0002;
    }

    // Verify RGB->HSV histogram on pure red vs pure cyan produces disjoint bins
    let red_px = [255u8, 0, 0, 255, 0, 0];
    let cyan_px = [0u8, 255, 255, 0, 255, 255];
    let hr = compute_hsv_histogram(&red_px);
    let hc = compute_hsv_histogram(&cyan_px);
    if (chi_square_distance(&hr, &hc) - 1.0).abs() > 1e-9 {
        return 0xDEAD_0003;
    }

    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let kat = verify_kat();
    if kat != 0 {
        return kat;
    }

    let mut frame_buf = vec![0u8; FRAME_BYTES];
    let mut prev_hist = [0u32; HSV_BINS];
    let mut detector = SlidingWindowDetector::new(0.28, 3.0, 3);
    let mut cuts: SmallVec<[ShotCut; 16]> = SmallVec::new();

    let mut hasher = Xxh64::new(0x5407_C07_C415_0001);

    for f in 0..36usize {
        synth_shot_frame(&mut frame_buf, f);
        let hist = compute_hsv_histogram(&frame_buf);

        for &bin in &hist {
            hasher.update(&bin.to_le_bytes());
        }

        if f > 0 {
            let dist = chi_square_distance(&prev_hist, &hist);
            let thresh = detector.observe(f as u32, dist, &mut cuts);
            let dist_q16 = (dist * 65536.0 + 0.5) as u64;
            let thresh_q16 = (thresh * 65536.0 + 0.5) as u64;
            hasher.update(&dist_q16.to_le_bytes());
            hasher.update(&thresh_q16.to_le_bytes());
        }
        prev_hist = hist;
    }

    // Must detect the exact two editorial hard cuts at frames 10 and 29
    if cuts.len() != 2 || cuts[0].frame_idx != 10 || cuts[1].frame_idx != 29 {
        return 0xDEAD_0010 + (cuts.len() as u64);
    }

    hasher.update(&(cuts.len() as u32).to_le_bytes());
    for c in &cuts {
        hasher.update(&c.frame_idx.to_le_bytes());
        hasher.update(&c.chi_q16.to_le_bytes());
        hasher.update(&c.thresh_q16.to_le_bytes());
    }

    hasher.digest()
}
