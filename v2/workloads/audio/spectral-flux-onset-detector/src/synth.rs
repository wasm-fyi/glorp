use core::f32::consts::PI;
use libm::{expf, sinf};

pub const SAMPLE_RATE: f32 = 44100.0;
pub const NUM_SAMPLES: usize = 65536;

/// Deterministic Xorshift32 PRNG for percussive transient noise bursts.
struct Rng32(u32);

impl Rng32 {
    #[inline]
    fn next_u32(&mut self) -> u32 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        self.0 = x;
        x
    }

    #[inline]
    fn next_bipolar(&mut self) -> f32 {
        let u = (self.next_u32() >> 8) as f32 * (1.0 / 16777216.0);
        u * 2.0 - 1.0
    }
}

/// Synthesize a realistic 44.1 kHz audio buffer containing:
/// - Sustained harmonic pad (low spectral flux, should not false-trigger)
/// - 6 percussive drum hits (kicks, snares, and hi-hats at known sample positions)
pub fn synthesize_test_audio(out: &mut [f32; NUM_SAMPLES]) {
    let mut rng = Rng32(0x5A17_C0DE);

    // 1. Sustained soft chord pad across the whole buffer (A3 + E4 + C#5)
    for (i, sample) in out.iter_mut().enumerate() {
        let t = i as f32 / SAMPLE_RATE;
        // Slow 0.8 Hz breathing envelope
        let env = 0.08 * (0.85 + 0.15 * sinf(2.0 * PI * 0.8 * t));
        let s = sinf(2.0 * PI * 220.0 * t)
            + 0.6 * sinf(2.0 * PI * 329.62756 * t)
            + 0.4 * sinf(2.0 * PI * 554.36526 * t);
        *sample = env * s;
    }

    // 2. Planted percussive onsets: (sample_offset, kind: 0=kick, 1=snare, 2=hihat)
    pub const ONSET_EVENTS: [(usize, u8); 6] = [
        (4096, 0),   // Kick @ ~93ms
        (14336, 1),  // Snare @ ~325ms
        (24576, 2),  // Hi-hat @ ~557ms
        (34816, 0),  // Kick @ ~789ms
        (45056, 1),  // Snare @ ~1022ms
        (55296, 2),  // Hi-hat @ ~1254ms
    ];

    for &(start, kind) in &ONSET_EVENTS {
        let len = match kind {
            0 => 6000,
            1 => 4500,
            _ => 2200,
        };
        let end = (start + len).min(NUM_SAMPLES);
        let mut phase = 0.0f32;
        let mut hp_prev_x = 0.0f32;
        let mut hp_prev_y = 0.0f32;

        for (k, sample) in out[start..end].iter_mut().enumerate() {
            let t = k as f32 / SAMPLE_RATE;
            let noise = rng.next_bipolar();
            let hit = match kind {
                0 => {
                    // Kick: exponential pitch sweep 160 Hz -> 48 Hz + transient click
                    let freq = 48.0 + 112.0 * expf(-t * 42.0);
                    phase += 2.0 * PI * freq / SAMPLE_RATE;
                    let body = 0.9 * expf(-t * 14.0) * sinf(phase);
                    let click = 0.25 * expf(-t * 180.0) * noise;
                    body + click
                }
                1 => {
                    // Snare: 195 Hz tone + bright noise burst
                    let body = 0.45 * expf(-t * 24.0) * sinf(2.0 * PI * 195.0 * t);
                    let snare_noise = 0.75 * expf(-t * 19.0) * noise;
                    body + snare_noise
                }
                _ => {
                    // Hi-hat: first-order high-pass filtered noise burst
                    let hp = 0.88 * (hp_prev_y + noise - hp_prev_x);
                    hp_prev_x = noise;
                    hp_prev_y = hp;
                    0.85 * expf(-t * 38.0) * hp
                }
            };
            *sample += hit;
        }
    }
}
