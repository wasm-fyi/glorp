use num_complex::Complex;
use rustfft::FftPlanner;
use crate::solver::N_STEPS;

pub struct AcousticMetrics {
    pub low_band_energy: [f32; 4],
    pub mid_band_energy: [f32; 4],
    pub high_band_energy: [f32; 4],
    pub clarity_ratio: [f32; 4],
    pub schroeder_mid_decay: [f32; 4],
    pub diffraction_shadow_ratio: f32,
}

/// Computes Room Transfer Functions (RTFs) via RustFFT, octave-band spectral energies,
/// Schroeder backward energy integration curves, clarity index ratios, and diffraction attenuation.
pub fn analyze_impulse_responses(mic_rirs: &[[f32; N_STEPS]; 4]) -> AcousticMetrics {
    let mut planner = FftPlanner::<f32>::new();
    let fft = planner.plan_fft_forward(N_STEPS);

    let mut low_band_energy = [0.0f32; 4];
    let mut mid_band_energy = [0.0f32; 4];
    let mut high_band_energy = [0.0f32; 4];
    let mut clarity_ratio = [0.0f32; 4];
    let mut schroeder_mid_decay = [0.0f32; 4];
    let mut total_energy = [0.0f32; 4];

    let mut spectrum = vec![Complex::new(0.0f32, 0.0f32); N_STEPS];
    let mut scratch = vec![Complex::new(0.0f32, 0.0f32); fft.get_inplace_scratch_len()];

    for m in 0..4 {
        let rir = &mic_rirs[m];

        // 1. Apply Hann-tapered tail window and compute 256-point Room Transfer Function via RustFFT
        for (i, &sample) in rir.iter().enumerate() {
            let w = if i >= N_STEPS - 32 {
                let frac = (N_STEPS - 1 - i) as f32 / 31.0;
                frac * frac * (3.0 - 2.0 * frac)
            } else {
                1.0
            };
            spectrum[i] = Complex::new(sample * w, 0.0);
        }
        fft.process_with_scratch(&mut spectrum, &mut scratch);

        // 2. Integrate frequency-band energies across positive FFT bins (1..128)
        //    Low: bins 1..16, Mid: bins 16..56, High: bins 56..128
        let mut e_low = 0.0f32;
        let mut e_mid = 0.0f32;
        let mut e_high = 0.0f32;
        for bin in 1..16 {
            e_low += spectrum[bin].norm_sqr();
        }
        for bin in 16..56 {
            e_mid += spectrum[bin].norm_sqr();
        }
        for bin in 56..128 {
            e_high += spectrum[bin].norm_sqr();
        }
        low_band_energy[m] = e_low;
        mid_band_energy[m] = e_mid;
        high_band_energy[m] = e_high;

        // 3. Time-domain Schroeder backward energy integration & Early/Late Clarity ratio
        let mut schroeder = [0.0f32; N_STEPS];
        let mut acc = 0.0f32;
        for i in (0..N_STEPS).rev() {
            acc += rir[i] * rir[i];
            schroeder[i] = acc;
        }
        total_energy[m] = acc;
        let early_split = 96usize;
        let e_early = acc - schroeder[early_split];
        let e_late = schroeder[early_split].max(1e-12);
        clarity_ratio[m] = e_early / e_late;
        schroeder_mid_decay[m] = if acc > 1e-12 {
            schroeder[N_STEPS / 2] / acc
        } else {
            0.0
        };
    }

    // Direct-field Mic 0 vs. Baffle-shadowed Mic 1 acoustic diffraction energy ratio
    let diffraction_shadow_ratio = total_energy[0] / total_energy[1].max(1e-12);

    AcousticMetrics {
        low_band_energy,
        mid_band_energy,
        high_band_energy,
        clarity_ratio,
        schroeder_mid_decay,
        diffraction_shadow_ratio,
    }
}
