#![no_std]

extern crate alloc;

mod alloc_bump;
mod fft2d;
mod overlap_add;
mod spatial_ref;

use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use fft2d::{fft2d_32, parseval_energies, FFT_N, FFT_N2};
use microfft::Complex32;
use overlap_add::{conv2d_fft_ola_full, crop_bias_gelu_pool2x2, FilterBankSpectrum};
use spatial_ref::{build_filter_bank, build_synthetic_feature_map, conv2d_spatial_full};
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

fn verify_parseval_and_ola_equivalence() -> bool {
    // 1. Parseval energy conservation check on 32x32 2D FFT
    let mut spatial = [Complex32::new(0.0, 0.0); FFT_N2];
    for y in 0..FFT_N {
        for x in 0..FFT_N {
            let v = libm::sin((x as f64) * 0.37) * libm::cos((y as f64) * 0.29) + 0.25;
            spatial[y * FFT_N + x] = Complex32::new(v as f32, 0.0);
        }
    }
    let mut spectral = spatial;
    let mut col_buf = [Complex32::new(0.0, 0.0); FFT_N];
    fft2d_32(&mut spectral, &mut col_buf);
    let (e_sp, e_fr) = parseval_energies(&spatial, &spectral);
    if libm::fabs(e_sp - e_fr) > 1e-3 * e_sp {
        return false;
    }

    // 2. Direct spatial vs 2D FFT Overlap-Add equivalence on 28x28 multi-channel patch
    // (28 > TILE_N=22, so it crosses tile boundaries in both X and Y!)
    let h = 28usize;
    let w = 28usize;
    let in_ch = 2usize;
    let out_ch = 2usize;
    let input = build_synthetic_feature_map(in_ch, h, w, 0x101);
    let (weights, _) = build_filter_bank(in_ch, out_ch, 0x202);

    let ref_full = conv2d_spatial_full(&input, &weights, in_ch, out_ch, h, w);
    let bank = FilterBankSpectrum::from_spatial_kernels(&weights, in_ch, out_ch);
    let ola_full = conv2d_fft_ola_full(&input, &bank, h, w);

    if ref_full.len() != ola_full.len() {
        return false;
    }
    let mut max_err = 0.0f32;
    for i in 0..ref_full.len() {
        let e = (ref_full[i] - ola_full[i]).abs();
        if e > max_err {
            max_err = e;
        }
    }
    max_err < 1e-4
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_parseval_and_ola_equivalence() {
        return 0xDEAD_0001;
    }

    // Stage 1: 4 -> 4 channels on 88x88 feature map (4x4 = 16 OLA tiles of 32x32 FFT)
    let h1 = 88usize;
    let w1 = 88usize;
    let c1_in = 4usize;
    let c1_out = 4usize;
    let input1 = build_synthetic_feature_map(c1_in, h1, w1, 0x4646_5431);
    let (w_stage1, b_stage1) = build_filter_bank(c1_in, c1_out, 0xA001);
    let bank1 = FilterBankSpectrum::from_spatial_kernels(&w_stage1, c1_in, c1_out);
    let full1 = conv2d_fft_ola_full(&input1, &bank1, h1, w1);
    let (act1, h2, w2) = crop_bias_gelu_pool2x2(&full1, &b_stage1, c1_out, h1, w1, true);

    // Stage 2: 4 -> 4 channels on 44x44 pooled map (2x2 = 4 OLA tiles of 32x32 FFT)
    let c2_out = 4usize;
    let (w_stage2, b_stage2) = build_filter_bank(c1_out, c2_out, 0xB002);
    let bank2 = FilterBankSpectrum::from_spatial_kernels(&w_stage2, c1_out, c2_out);
    let full2 = conv2d_fft_ola_full(&act1, &bank2, h2, w2);
    let (act2, h3, w3) = crop_bias_gelu_pool2x2(&full2, &b_stage2, c2_out, h2, w2, false);

    let mut hasher = Xxh64::new(0x4F4C_4132_445F_2026);
    hasher.update(&(h3 as u64).to_le_bytes());
    hasher.update(&(w3 as u64).to_le_bytes());

    // Hash quantized activations (tolerance-safe across minor FPU rounding differences if any)
    // and spectral filter energy norms
    for spec in &bank1.spectra {
        let mut energy = 0.0f64;
        for c in spec.iter() {
            energy += (c.re as f64) * (c.re as f64) + (c.im as f64) * (c.im as f64);
        }
        let q = libm::round(energy * 1000.0) as i64;
        hasher.update(&q.to_le_bytes());
    }

    let mut sum_abs = 0.0f64;
    for &v in &act2 {
        sum_abs += libm::fabs(v as f64);
        let q = libm::round((v as f64) * 10000.0) as i64;
        hasher.update(&q.to_le_bytes());
    }
    if !(sum_abs > 1.0) {
        return 0xDEAD_0002;
    }

    hasher.digest()
}
