#![no_std]

mod flux;
mod synth;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use flux::{run_onset_detection, OnsetTrackerState};
use synth::{synthesize_test_audio, NUM_SAMPLES};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut AUDIO_BUF: [f32; NUM_SAMPLES] = [0.0; NUM_SAMPLES];
static mut TRACKER: OnsetTrackerState = OnsetTrackerState::new();

#[inline]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    let mut s = 0;
    while s < 64 {
        h ^= (v >> s) & 0xff;
        h = h.wrapping_mul(1099511628211);
        s += 8;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        let audio = &mut *addr_of_mut!(AUDIO_BUF);
        let tracker = &mut *addr_of_mut!(TRACKER);

        synthesize_test_audio(audio);
        run_onset_detection(audio, tracker);

        // Verify exact detection of the 6 planted drum transients (within +/- 3 hop frames)
        if tracker.num_onsets != 6 {
            return 0xDEAD_0000 ^ (tracker.num_onsets as u64);
        }

        let expected_samples: [usize; 6] = [4096, 14336, 24576, 34816, 45056, 55296];
        let mut h: u64 = 14695981039346656037;
        for i in 0..tracker.num_onsets {
            let detected_sample = (tracker.onset_frames[i] as usize) * flux::HOP_SIZE;
            let diff = detected_sample.abs_diff(expected_samples[i]);
            if diff > flux::FFT_SIZE {
                return 0xDEAD_1000 ^ ((i as u64) << 16) ^ (diff as u64);
            }
            h = fnv1a_u64(h, tracker.onset_frames[i] as u64);
        }

        for i in 0..tracker.num_frames {
            let q_flux = (libm::roundf(tracker.flux[i] * 1024.0) as i64) as u64;
            let q_th = (libm::roundf(tracker.thresh[i] * 1024.0) as i64) as u64;
            h = fnv1a_u64(h, q_flux ^ q_th.rotate_left(17));
        }
        h
    }
}
