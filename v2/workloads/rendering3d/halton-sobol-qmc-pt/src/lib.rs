#![no_std]
extern crate alloc;

mod arena;
mod blue_noise;
mod bsdf;
mod bvh;
mod integrator;
mod qmc;
mod scene;

use core::panic::PanicInfo;
use blue_noise::BlueNoiseTile;
use bvh::Bvh;
use integrator::{render_qmc_frame, IMG_H, IMG_W, RenderOutput};
use qmc::{halton_radical_inverse, sobol_f32};
use scene::Scene;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn fnv1a64_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211u64)
}

#[inline]
fn fnv1a64_bytes(mut h: u64, bytes: &[u8]) -> u64 {
    for &b in bytes {
        h = (h ^ (b as u64)).wrapping_mul(1099511628211u64);
    }
    h
}

/// Probe 1: Verify Burley Owen-scrambled Sobol (0,8,2)-net stratification across all 16x16 bins
/// and verify Halton + Sobol QMC achieve low integration error on smooth bivariate integrand.
fn probe_qmc_stratification(_bn: &BlueNoiseTile, _out: &RenderOutput) -> (bool, u64) {
    let mut bins = [0u16; 256];
    let seed = 0x12345678u32;
    let mut qmc_integral = 0.0f64;
    let mut halton_integral = 0.0f64;
    let mut h = 14695981039346656037u64;

    for i in 0..256u32 {
        let x = sobol_f32(i, 0, seed);
        let y = sobol_f32(i, 1, seed);
        let bx = ((x * 16.0) as usize).min(15);
        let by = ((y * 16.0) as usize).min(15);
        bins[by * 16 + bx] += 1;

        let hx = halton_radical_inverse(i + 1, 2);
        let hy = halton_radical_inverse(i + 1, 3);

        // Integrand f(x, y) = (x^2 + y^2) whose exact integral on [0,1]^2 is 2/3
        let fx = (x * x + y * y) as f64;
        let fhx = (hx * hx + hy * hy) as f64;
        qmc_integral += fx;
        halton_integral += fhx;

        if (i & 7) == 0 {
            h = fnv1a64_u64(h, (x * 1_000_000.0) as i32 as u64);
            h = fnv1a64_u64(h, (y * 1_000_000.0) as i32 as u64);
        }
    }
    qmc_integral /= 256.0;
    halton_integral /= 256.0;

    // Exact 16x16 (0,8,2)-net must place exactly 1 sample in every one of the 256 strata!
    let mut all_stratified = true;
    for &c in &bins {
        if c != 1 {
            all_stratified = false;
            break;
        }
    }
    let exact = 2.0 / 3.0;
    let sobol_err = (qmc_integral - exact).abs();
    let halton_err = (halton_integral - exact).abs();

    h = fnv1a64_u64(h, (sobol_err * 1_000_000.0) as i64 as u64);
    h = fnv1a64_u64(h, (halton_err * 1_000_000.0) as i64 as u64);

    let ok = all_stratified && sobol_err < 0.01 && halton_err < 0.02;
    (ok, h)
}

/// Probe 2: Verify Cornell scene QMC convergence (blue-noise decorrelation, color bleeding, energy).
fn probe_render_convergence(bn: &BlueNoiseTile, out: &RenderOutput) -> (bool, u64) {
    let mut h = 0xCBF29CE484222325u64;
    for i in (0..bn.seeds.len()).step_by(17) {
        h = fnv1a64_u64(h, bn.seeds[i] as u64);
    }

    // Check left red wall vs right green wall color bleeding near mid-height
    let mut left_r = 0u32;
    let mut left_g = 0u32;
    let mut right_r = 0u32;
    let mut right_g = 0u32;
    for y in (IMG_H / 3)..(2 * IMG_H / 3) {
        let l_off = (y * IMG_W + 4) * 3;
        left_r += out.rgb8[l_off + 0] as u32;
        left_g += out.rgb8[l_off + 1] as u32;
        let r_off = (y * IMG_W + (IMG_W - 5)) * 3;
        right_r += out.rgb8[r_off + 0] as u32;
        right_g += out.rgb8[r_off + 1] as u32;
    }

    // Exercise sign-extension (i8 -> i32) + saturating float-to-int
    let tag_i8 = ((out.primary_hits % 200) as i32 - 100) as i8;
    h = fnv1a64_u64(h, (tag_i8 as i32) as i64 as u64);
    h = fnv1a64_u64(h, out.primary_hits as u64);
    h = fnv1a64_u64(h, out.total_bounces);
    h = fnv1a64_u64(h, (out.hdr_sum * 100.0) as i64 as u64);

    let ok = left_r > left_g &&
             right_g > right_r &&
             out.primary_hits > ((IMG_W * IMG_H) as u32 * 4) &&
             out.hdr_sum > 1000.0;
    (ok, h)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    arena::reset_arena();

    let scene = Scene::cornell_qmc_scene();
    let bvh = Bvh::build(&scene);
    let bn = BlueNoiseTile::generate();
    let out = render_qmc_frame(&scene, &bvh, &bn);

    // Indirect funcref dispatch table (Wasm 2.0 reference-types + multi-value)
    let probes: [fn(&BlueNoiseTile, &RenderOutput) -> (bool, u64); 2] = [
        probe_qmc_stratification,
        probe_render_convergence,
    ];

    let mut acc = 14695981039346656037u64;
    for (i, f) in probes.iter().enumerate() {
        let (ok, digest) = f(&bn, &out);
        if !ok {
            return 0xDEAD0001u64 + (i as u64);
        }
        acc = fnv1a64_u64(acc, digest);
    }

    acc = fnv1a64_bytes(acc, &out.rgb8);
    acc
}
