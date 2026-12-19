use core::f32::consts::PI;
use num_complex::Complex;
use rustfft::FftPlanner;
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "freeze_v3")]
extern "C" {
    fn freeze_phase_unwrap_tail_hinted(
        mag_ptr: *const f32,
        dphi_ptr: *const f32,
        acc_phi_ptr: *mut f32,
        rng: i32,
        n_bins: i32,
    ) -> u64;
}

const FFT_N: usize = 1024;
const HALF_BINS: usize = FFT_N / 2 + 1; // 513
const HOP_N: usize = 256;
const CAPTURE_FRAMES: usize = 10;
const FREEZE_FRAMES: usize = 36;
const SAMPLE_RATE: f32 = 44100.0;

#[inline]
fn wrap_pi(mut x: f32) -> f32 {
    let two_pi = 2.0 * PI;
    while x > PI {
        x -= two_pi;
    }
    while x < -PI {
        x += two_pi;
    }
    x
}

pub struct FreezeStats {
    pub checksum: u64,
    pub frozen_rms: f32,
    pub rms_drift_ratio: f32,
    pub spectral_centroid_hz: f32,
}

pub fn run_spectral_freeze() -> FreezeStats {
    let mut planner = FftPlanner::<f32>::new();
    let fft_fwd = planner.plan_fft_forward(FFT_N);
    let fft_inv = planner.plan_fft_inverse(FFT_N);

    // Sqrt-Hann window for 75% overlap WOLA
    let mut win = vec![0.0f32; FFT_N];
    for (n, w) in win.iter_mut().enumerate() {
        let h = 0.5 * (1.0 - libm::cosf(2.0 * PI * (n as f32) / (FFT_N as f32)));
        *w = libm::sqrtf(h);
    }

    // Synthesize rich harmonic chord capture signal (A minor 9th + shimmer)
    let cap_samples = (CAPTURE_FRAMES - 1) * HOP_N + FFT_N;
    let mut input = vec![0.0f32; cap_samples];
    let mut rng: u32 = 0x13572468;
    let freqs = [220.0f32, 261.63, 329.63, 392.00, 493.88, 659.25, 987.77];
    for (n, s) in input.iter_mut().enumerate() {
        let t = (n as f32) / SAMPLE_RATE;
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        let noise = (((rng & 0xffff) as i32 - 32768) as f32) / 32768.0;
        let mut v = 0.025 * noise;
        for (idx, &f) in freqs.iter().enumerate() {
            let amp = 0.28 / (1.0 + 0.35 * (idx as f32));
            v += amp * libm::sinf(2.0 * PI * f * t + 0.2 * (idx as f32));
        }
        *s = v;
    }

    // Analyze capture frames up to freeze snapshot; extract polar magnitudes + delta-phase
    let mut spec = vec![Complex::new(0.0f32, 0.0f32); FFT_N];
    let mut prev_phi = vec![0.0f32; HALF_BINS];
    let mut hold_mag = vec![0.0f32; HALF_BINS];
    let mut hold_dphi = vec![0.0f32; HALF_BINS];
    let mut acc_phi = vec![0.0f32; HALF_BINS];

    let expected_step = 2.0 * PI * (HOP_N as f32) / (FFT_N as f32);

    for f in 0..CAPTURE_FRAMES {
        let base = f * HOP_N;
        for n in 0..FFT_N {
            spec[n] = Complex::new(input[base + n] * win[n], 0.0);
        }
        fft_fwd.process(&mut spec);

        for k in 0..HALF_BINS {
            let c = spec[k];
            let mag = libm::hypotf(c.re, c.im);
            let phi = libm::atan2f(c.im, c.re);

            if f == CAPTURE_FRAMES - 1 {
                let omega_hop = expected_step * (k as f32);
                let dev = wrap_pi(phi - prev_phi[k] - omega_hop);
                hold_mag[k] = mag;
                hold_dphi[k] = omega_hop + dev;
                acc_phi[k] = phi;
            }
            prev_phi[k] = phi;
        }
    }

    // Sustain frozen timbral snapshot across FREEZE_FRAMES via tail-call + branch-hinted random-walk unwrapper
    let out_len = (FREEZE_FRAMES - 1) * HOP_N + FFT_N;
    let mut frozen_out = vec![0.0f32; out_len];
    let inv_wola = 1.0f32 / (2.0f32 * (FFT_N as f32));

    let mut phase_hash: u64 = 14695981039346656037;
    let mut early_sq = 0.0f64;
    let mut late_sq = 0.0f64;

    for f in 0..FREEZE_FRAMES {
        let frame_rng = 0x9e3779b9u32.wrapping_add((f as u32).wrapping_mul(0x85ebca6b)) as i32;
        let h_step = unsafe {
            freeze_phase_unwrap_tail_hinted(
                hold_mag.as_ptr(),
                hold_dphi.as_ptr(),
                acc_phi.as_mut_ptr(),
                frame_rng,
                HALF_BINS as i32,
            )
        };
        phase_hash = (phase_hash ^ h_step).wrapping_mul(1099511628211);

        // Reconstruct Hermitian-symmetric complex spectrum from held magnitudes & unwrapped phases
        spec[0] = Complex::new(hold_mag[0] * libm::cosf(acc_phi[0]), 0.0);
        for k in 1..(FFT_N / 2) {
            let re = hold_mag[k] * libm::cosf(acc_phi[k]);
            let im = hold_mag[k] * libm::sinf(acc_phi[k]);
            spec[k] = Complex::new(re, im);
            spec[FFT_N - k] = Complex::new(re, -im);
        }
        spec[FFT_N / 2] = Complex::new(
            hold_mag[FFT_N / 2] * libm::cosf(acc_phi[FFT_N / 2]),
            0.0,
        );

        fft_inv.process(&mut spec);

        let base = f * HOP_N;
        for n in 0..FFT_N {
            frozen_out[base + n] += spec[n].re * win[n] * inv_wola;
        }

        // Track sustained energy stability in middle vs late frozen window
        if (6..14).contains(&f) {
            for n in 0..HOP_N {
                let v = frozen_out[base + n] as f64;
                early_sq += v * v;
            }
        } else if (26..34).contains(&f) {
            for n in 0..HOP_N {
                let v = frozen_out[base + n] as f64;
                late_sq += v * v;
            }
        }
    }

    // Compute spectral centroid of frozen magnitude spectrum
    let mut num = 0.0f64;
    let mut den = 0.0f64;
    for (k, &m) in hold_mag.iter().enumerate() {
        let freq = (k as f64) * (SAMPLE_RATE as f64) / (FFT_N as f64);
        let m64 = m as f64;
        num += freq * m64;
        den += m64;
    }
    let centroid = (num / (den + 1e-12)) as f32;

    let early_rms = libm::sqrtf((early_sq / ((8 * HOP_N) as f64)) as f32);
    let late_rms = libm::sqrtf((late_sq / ((8 * HOP_N) as f64)) as f32);
    let drift_ratio = late_rms / (early_rms + 1e-9);

    let out_bytes = unsafe {
        core::slice::from_raw_parts(
            frozen_out.as_ptr() as *const u8,
            frozen_out.len() * core::mem::size_of::<f32>(),
        )
    };
    let checksum = xxh64(out_bytes, phase_hash);

    FreezeStats {
        checksum,
        frozen_rms: late_rms,
        rms_drift_ratio: drift_ratio,
        spectral_centroid_hz: centroid,
    }
}
