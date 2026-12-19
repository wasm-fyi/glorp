mod biquad;
mod detector;

use biquad::{Biquad, LinkwitzRiley4};
use detector::{recombine_splitband_relaxed, SidechainDetector};
use libm::{cosf, expf, powf, sinf};
use xxhash_rust::xxh64::xxh64;

const SAMPLE_RATE: f32 = 48000.0;
const BLOCK_SIZE: usize = 256;
const NUM_BLOCKS: usize = 64; // 16,384 samples = 341 ms

extern "C" {
    fn stem_mem_reset();
    fn stem_commit_block(offset_bytes: i32, dry_ptr: i32, wet_ptr: i32, gr_ptr: i32, nbytes: i32);
    fn stem_read_wet_block(offset_bytes: i32, dst_ptr: i32, nbytes: i32);
    fn stem_blocks_committed() -> i32;
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

/// Synthesize a realistic vocal phrase:
///   - Voiced vowel formants (165 Hz glottal pulse + F1/F2 resonances)
///   - Non-sibilant consonant burst ("t" / "k", broadband 2-4 kHz)
///   - Harsh sibilant fricative bursts ("s" / "sh", intense 5.8-8.2 kHz narrowband noise)
fn synth_vocal_block(dry: &mut [f32; BLOCK_SIZE], block_idx: usize, rng: &mut u64) {
    let is_sibilant = (block_idx >= 12 && block_idx < 24) || (block_idx >= 42 && block_idx < 54);
    let is_consonant = block_idx >= 28 && block_idx < 31;

    for i in 0..BLOCK_SIZE {
        let g = (block_idx * BLOCK_SIZE + i) as f32;
        let t = g / SAMPLE_RATE;
        let two_pi = 2.0 * core::f32::consts::PI;

        let noise = ((splitmix64(rng) >> 40) as f32 / 16777216.0) - 0.5;
        let mut sig = 0.24 * sinf(two_pi * 165.0 * t)
            + 0.16 * sinf(two_pi * 495.0 * t + 0.3)
            + 0.10 * sinf(two_pi * 1820.0 * t);

        if is_sibilant {
            let local_t = ((block_idx % 12) * BLOCK_SIZE + i) as f32 / (12.0 * BLOCK_SIZE as f32);
            let env = sinf(core::f32::consts::PI * local_t);
            let sib_tone = 0.42 * sinf(two_pi * 6650.0 * t)
                + 0.28 * cosf(two_pi * 7850.0 * t)
                + 0.35 * noise * sinf(two_pi * 6200.0 * t);
            sig = 0.10 * sig + env * sib_tone;
        } else if is_consonant {
            let dt = ((block_idx - 28) * BLOCK_SIZE + i) as f32;
            let env = expf(-dt / 140.0);
            sig += env * (0.25 * sinf(two_pi * 2950.0 * t) + 0.18 * noise);
        }

        dry[i] = sig;
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { stem_mem_reset(); }

    let mut xo = LinkwitzRiley4::new(4500.0, SAMPLE_RATE);
    let mut sc = SidechainDetector::new(SAMPLE_RATE);
    let mut dyn_shelf = Biquad::default();
    dyn_shelf.set_high_shelf(5200.0, 0.0, 0.85, SAMPLE_RATE);

    let mut dry = [0.0f32; BLOCK_SIZE];
    let mut low = [0.0f32; BLOCK_SIZE];
    let mut high = [0.0f32; BLOCK_SIZE];
    let mut gains = [1.0f32; BLOCK_SIZE];
    let mut wet = [0.0f32; BLOCK_SIZE];
    let mut readback = [0.0f32; BLOCK_SIZE];

    let mut rng = 0xDE_E55E_2026_0001u64;
    let mut sib_dry_energy = 0.0f64;
    let mut sib_wet_energy = 0.0f64;
    let mut digest = 14695981039346656037u64;

    for b in 0..NUM_BLOCKS {
        synth_vocal_block(&mut dry, b, &mut rng);

        let mut min_gr = 0.0f32;
        for i in 0..BLOCK_SIZE {
            let x = dry[i];
            let gr_db = sc.step(x);
            if gr_db < min_gr {
                min_gr = gr_db;
            }
            let (l_band, h_band) = xo.split(x);
            low[i] = l_band;
            high[i] = h_band;
            gains[i] = powf(10.0, gr_db / 20.0);
        }

        sc.push_block_gr(min_gr);
        // Update dynamic high-shelf EQ subtly with block-averaged GR
        dyn_shelf.set_high_shelf(5400.0, min_gr * 0.35, 0.9, SAMPLE_RATE);
        for i in 0..BLOCK_SIZE {
            high[i] = dyn_shelf.process(high[i]);
        }

        recombine_splitband_relaxed(&low, &high, &gains, &mut wet);

        let offset_bytes = (b * BLOCK_SIZE * core::mem::size_of::<f32>()) as i32;
        let nbytes = (BLOCK_SIZE * core::mem::size_of::<f32>()) as i32;
        unsafe {
            stem_commit_block(
                offset_bytes,
                dry.as_ptr() as i32,
                wet.as_ptr() as i32,
                gains.as_ptr() as i32,
                nbytes,
            );
            stem_read_wet_block(offset_bytes, readback.as_mut_ptr() as i32, nbytes);
        }

        if b >= 12 && b < 24 {
            for i in 0..BLOCK_SIZE {
                sib_dry_energy += (dry[i] as f64) * (dry[i] as f64);
                sib_wet_energy += (readback[i] as f64) * (readback[i] as f64);
            }
        }

        let wet_bytes = unsafe {
            core::slice::from_raw_parts(readback.as_ptr() as *const u8, nbytes as usize)
        };
        digest ^= xxh64(wet_bytes, b as u64);
        digest = digest.wrapping_mul(1099511628211);
    }

    // Verify sibilance was genuinely attenuated
    if sib_wet_energy >= sib_dry_energy * 0.85 {
        return 0xDEAD0001;
    }

    let committed = unsafe { stem_blocks_committed() } as u64;
    let avg_gr_q = (sc.smoothed_gr_lin() * 10000.0) as u64;
    digest ^= committed.wrapping_mul(0x9e3779b97f4a7c15);
    digest ^= avg_gr_q;
    digest
}
