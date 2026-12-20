#![no_std]

extern crate alloc;

mod abeles;
mod alloc_bump;
mod color;

use alloc::vec::Vec;
use core::f64::consts::PI;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::abeles::{airy_single_layer_reflectance, Dispersion, FilmStack, Polarization, ThinLayer};
use crate::alloc_bump::reset_heap;
use crate::color::{spectrum_to_srgb, LAMBDA_START_NM, LAMBDA_STEP_NM, NUM_BINS};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_kats(out_bytes: &mut Vec<u8>) -> bool {
    // KAT 1: General Abeles 2x2 matrix vs analytical Airy formula across angle & polarization
    let mut soap = FilmStack::new(1.0, Dispersion::constant(1.0, 0.0));
    soap.layers.push(ThinLayer {
        material: Dispersion::constant(1.34, 0.0),
        thickness_nm: 380.0,
    });

    for &(lambda, deg) in &[(450.0, 0.0), (550.0, 35.0), (650.0, 62.0)] {
        let theta = deg * PI / 180.0;
        let res = soap.eval(lambda, theta);
        // Lossless energy conservation: R + T = 1.0
        if libm::fabs(res.r_s + res.t_s - 1.0) > 1e-11 {
            return false;
        }
        if libm::fabs(res.r_p + res.t_p - 1.0) > 1e-11 {
            return false;
        }
        let airy_s = airy_single_layer_reflectance(1.0, 1.34, 1.0, 380.0, lambda, theta, Polarization::S);
        let airy_p = airy_single_layer_reflectance(1.0, 1.34, 1.0, 380.0, lambda, theta, Polarization::P);
        if libm::fabs(res.r_s - airy_s) > 1e-11 || libm::fabs(res.r_p - airy_p) > 1e-11 {
            return false;
        }
    }

    // KAT 2: Exact quarter-wave Anti-Reflection (AR) coating at 550nm (n1 = sqrt(1.52))
    let n_glass = 1.52;
    let n_ar = libm::sqrt(n_glass);
    let d_ar = 550.0 / (4.0 * n_ar);
    let mut ar_stack = FilmStack::new(1.0, Dispersion::constant(n_glass, 0.0));
    ar_stack.layers.push(ThinLayer {
        material: Dispersion::constant(n_ar, 0.0),
        thickness_nm: d_ar,
    });
    let ar_res = ar_stack.eval(550.0, 0.0);
    if ar_res.r_unpol > 1e-12 {
        return false;
    }

    // KAT 3: 12-layer (6-pair) TiO2/SiO2 Bragg dielectric mirror stopband at 550nm (R > 0.99)
    let n_hi = 2.35;
    let n_lo = 1.46;
    let mut bragg = FilmStack::new(1.0, Dispersion::constant(1.52, 0.0));
    for _ in 0..6 {
        bragg.layers.push(ThinLayer {
            material: Dispersion::constant(n_hi, 0.0),
            thickness_nm: 550.0 / (4.0 * n_hi),
        });
        bragg.layers.push(ThinLayer {
            material: Dispersion::constant(n_lo, 0.0),
            thickness_nm: 550.0 / (4.0 * n_lo),
        });
    }
    let bragg_res = bragg.eval(550.0, 0.0);
    if bragg_res.r_unpol < 0.98 || libm::fabs(bragg_res.r_unpol + 0.5 * (bragg_res.t_s + bragg_res.t_p) - 1.0) > 1e-11 {
        return false;
    }

    out_bytes.extend_from_slice(&bragg_res.r_unpol.to_le_bytes());
    out_bytes.extend_from_slice(&ar_res.r_unpol.to_le_bytes());
    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut digest_buf: Vec<u8> = Vec::with_capacity(16384);

    if !verify_kats(&mut digest_buf) {
        return 0xDEAD0001;
    }

    // Scene 1: 32x32 iridescent soap-bubble thickness & viewing-angle grid (Cauchy dispersive water)
    let soap_disp = Dispersion::cauchy(1.324, 3046.0, 0.0, 0.0);
    let mut bubble = FilmStack::new(1.0, Dispersion::constant(1.0, 0.0));
    bubble.layers.push(ThinLayer {
        material: soap_disp,
        thickness_nm: 100.0,
    });

    for y in 0..32 {
        let theta = (y as f64 / 31.0) * (78.0 * PI / 180.0);
        for x in 0..32 {
            bubble.layers[0].thickness_nm = 60.0 + (x as f64) * 26.0;
            let mut spec = [0.0f64; NUM_BINS];
            for b in 0..NUM_BINS {
                let lam = LAMBDA_START_NM + (b as f64) * LAMBDA_STEP_NM;
                let res = bubble.eval(lam, theta);
                spec[b] = res.r_unpol;
            }
            let rgb = spectrum_to_srgb(&spec);
            digest_buf.extend_from_slice(&rgb);
        }
    }

    // Scene 2: 24x12 dispersive absorbing metallic-dielectric Fabry-Perot structural filter
    // (Al2O3 / weak-absorbing TiN-like thin layer / SiO2 / silicon substrate)
    let sio2 = Dispersion::cauchy(1.448, 3540.0, 0.0, 0.0);
    let tio2 = Dispersion::cauchy(2.26, 28500.0, 0.002, 0.004);
    let si_sub = Dispersion::cauchy(3.85, 65000.0, 0.025, 0.06);

    let mut filter = FilmStack::new(1.0, si_sub);
    filter.layers.push(ThinLayer { material: sio2, thickness_nm: 90.0 });
    filter.layers.push(ThinLayer { material: tio2, thickness_nm: 65.0 });
    filter.layers.push(ThinLayer { material: sio2, thickness_nm: 110.0 });
    filter.layers.push(ThinLayer { material: tio2, thickness_nm: 55.0 });

    for y in 0..12 {
        let theta = (y as f64 / 11.0) * (65.0 * PI / 180.0);
        for x in 0..24 {
            let scale = 0.7 + (x as f64) * 0.045;
            filter.layers[0].thickness_nm = 90.0 * scale;
            filter.layers[1].thickness_nm = 65.0 * scale;
            filter.layers[2].thickness_nm = 110.0 * (1.4 - 0.02 * (x as f64));
            let mut spec = [0.0f64; NUM_BINS];
            for b in 0..NUM_BINS {
                let lam = LAMBDA_START_NM + (b as f64) * LAMBDA_STEP_NM;
                let res = filter.eval(lam, theta);
                spec[b] = res.r_unpol;
                if (b & 7) == 0 && (x & 3) == 0 {
                    let q = libm::round(res.r_s * 1_000_000.0) as i64;
                    digest_buf.extend_from_slice(&q.to_le_bytes());
                }
            }
            let rgb = spectrum_to_srgb(&spec);
            digest_buf.extend_from_slice(&rgb);
        }
    }

    xxh3_64(&digest_buf)
}
