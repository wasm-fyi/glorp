#![no_std]

mod polyblep;
mod svf;

use core::f32::consts::PI;
use core::panic::PanicInfo;
use polyblep::{PolyBlepOsc, Waveform};
use svf::{goertzel_power, CytomicSvf};
use xxhash_rust::xxh3::xxh3_64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline(always)]
fn quantize_q24(x: f32) -> i32 {
    let clamped = if x < -1.99 {
        -1.99
    } else if x > 1.99 {
        1.99
    } else {
        x
    };
    (clamped * 8388608.0) as i32
}

fn verify_kat() -> Option<u64> {
    const SR: f32 = 44100.0;
    const N: usize = 512;
    let mut naive_buf = [0.0f32; N];
    let mut blep_buf = [0.0f32; N];

    let mut naive_osc = PolyBlepOsc::new(SR);
    let mut blep_osc = PolyBlepOsc::new(SR);
    let test_freq = 5232.511; // E8: strong harmonics fold below Nyquist
    naive_osc.set_freq_hz(test_freq);
    blep_osc.set_freq_hz(test_freq);

    for i in 0..N {
        // Hann window reduces spectral leakage during Goertzel alias probe
        let win = 0.5 * (1.0 - libm::cosf(2.0 * PI * (i as f32) / ((N - 1) as f32)));
        naive_buf[i] = naive_osc.next_naive_saw() * win;
        blep_buf[i] = blep_osc.next_sample(Waveform::Saw) * win;
    }

    // 9th harmonic of 5232.51 Hz = 47092.6 Hz -> folds to 47092.6 - 44100 = 2992.6 Hz
    let alias_hz = 2992.6;
    let naive_alias = goertzel_power(&naive_buf, alias_hz, SR);
    let blep_alias = goertzel_power(&blep_buf, alias_hz, SR);
    if blep_alias >= naive_alias * 0.15 {
        return None;
    }

    // Verify steady-state triangle peak stays bounded in [0.75, 1.25]
    let mut tri_osc = PolyBlepOsc::new(48000.0);
    tri_osc.set_freq_hz(880.0);
    for _ in 0..256 {
        let _ = tri_osc.next_sample(Waveform::Triangle);
    }
    let mut tri_peak = 0.0f32;
    for _ in 0..256 {
        let s = libm::fabsf(tri_osc.next_sample(Waveform::Triangle));
        if s > tri_peak {
            tri_peak = s;
        }
    }
    if tri_peak < 0.75 || tri_peak > 1.25 {
        return None;
    }

    let mut diag = [0u8; 12];
    diag[0..4].copy_from_slice(&quantize_q24(naive_alias * 0.0001).to_le_bytes());
    diag[4..8].copy_from_slice(&quantize_q24(blep_alias * 0.0001).to_le_bytes());
    diag[8..12].copy_from_slice(&quantize_q24(tri_peak).to_le_bytes());
    Some(xxh3_64(&diag))
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let kat_hash = match verify_kat() {
        Some(h) => h,
        None => return 0xDEAD_BEEF_CAFE_0002,
    };

    const SAMPLE_RATE: f32 = 48000.0;
    const TOTAL_SAMPLES: usize = 4096;
    const CHUNK: usize = 64;

    let mut osc_main = PolyBlepOsc::new(SAMPLE_RATE);
    let mut osc_sub = PolyBlepOsc::new(SAMPLE_RATE);
    let mut svf = CytomicSvf::new(SAMPLE_RATE);
    let mut pcm_bytes = [0u8; CHUNK * 4];
    let mut acc_hash = kat_hash;

    for blk in 0..(TOTAL_SAMPLES / CHUNK) {
        let stage = blk / 16; // 4 waveform stages x 16 blocks
        let wave = match stage {
            0 => Waveform::Saw,
            1 => Waveform::Square,
            2 => Waveform::Pulse,
            _ => Waveform::Triangle,
        };

        for i in 0..CHUNK {
            let n = blk * CHUNK + i;
            let t = (n as f32) / SAMPLE_RATE;
            let progress = (n as f32) / (TOTAL_SAMPLES as f32);

            // Pitch glide across 4 octaves (MIDI 36..84) + vibrato LFO
            let vibrato = 0.25 * libm::sinf(2.0 * PI * 5.5 * t);
            let midi = 36.0 + 48.0 * libm::sinf(PI * progress) + vibrato;
            osc_main.set_midi_note(midi);
            osc_sub.set_midi_note(midi - 12.0);

            // PWM LFO for variable-pulse stage
            let pw = 0.5 + 0.38 * libm::sinf(2.0 * PI * 3.1 * t);
            osc_main.set_pulse_width(pw);

            // Dynamic filter envelope sweep
            let cutoff = 800.0 + 7500.0 * (0.5 + 0.5 * libm::cosf(2.0 * PI * 1.8 * t));
            svf.set_params(cutoff, 1.4);

            let raw = 0.72 * osc_main.next_sample(wave) + 0.28 * osc_sub.next_sample(Waveform::Square);
            let filtered = svf.process_lp(raw);
            // Soft tanh saturation stage
            let saturated = libm::tanhf(filtered * 1.15);

            let q = quantize_q24(saturated).to_le_bytes();
            pcm_bytes[i * 4..i * 4 + 4].copy_from_slice(&q);
        }

        acc_hash ^= xxh3_64(&pcm_bytes);
        acc_hash = acc_hash.wrapping_mul(0x9E37_79B9_7F4A_7C15).rotate_left(17);
    }

    acc_hash
}
