#![no_std]

mod atrous;
mod scene;

use core::panic::PanicInfo;
use scene::{synthesize_cornell_gbuffer, GBuffer, PixelGuide, PIXELS};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

struct Workspace {
    gb: GBuffer,
    buf_a: [[f32; 4]; PIXELS],
    buf_b: [[f32; 4]; PIXELS],
    var_a: [f32; PIXELS],
    var_b: [f32; PIXELS],
    var_blur: [f32; PIXELS],
}

static mut WS: Workspace = Workspace {
    gb: GBuffer {
        noisy: [[0.0; 4]; PIXELS],
        reference: [[0.0; 4]; PIXELS],
        variance: [0.0; PIXELS],
        guide: [PixelGuide {
            albedo: [0.0; 4],
            normal: [0.0; 4],
            depth: 0.0,
            grad_z_x: 0.0,
            grad_z_y: 0.0,
        }; PIXELS],
    },
    buf_a: [[0.0; 4]; PIXELS],
    buf_b: [[0.0; 4]; PIXELS],
    var_a: [0.0; PIXELS],
    var_b: [0.0; PIXELS],
    var_blur: [0.0; PIXELS],
};

#[inline]
fn fnv1a64_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[inline]
fn quant_u64(x: f32, scale: f32) -> u64 {
    let mut v = x * scale;
    if v > 1.0e8 {
        v = 1.0e8;
    } else if v < -1.0e8 {
        v = -1.0e8;
    }
    let q = if v >= 0.0 {
        (v + 0.5) as i64
    } else {
        (v - 0.5) as i64
    };
    q as u64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *core::ptr::addr_of_mut!(WS) };

    synthesize_cornell_gbuffer(&mut ws.gb);
    atrous::run_atrous_5_passes(
        &ws.gb,
        &mut ws.buf_a,
        &mut ws.buf_b,
        &mut ws.var_a,
        &mut ws.var_b,
        &mut ws.var_blur,
    );

    // 5 iterations (0..4): iter 4 writes into buf_b and var_b
    let denoised = &ws.buf_b;
    let final_var = &ws.var_b;

    let mut mse_noisy = 0.0_f64;
    let mut mse_denoised = 0.0_f64;
    let mut h: u64 = 14695981039346656037;

    for i in 0..PIXELS {
        let r = ws.gb.reference[i];
        let n = ws.gb.noisy[i];
        let d = denoised[i];

        for c in 0..3 {
            let en = (n[c] - r[c]) as f64;
            let ed = (d[c] - r[c]) as f64;
            mse_noisy += en * en;
            mse_denoised += ed * ed;
        }

        if (i & 3) == 0 {
            h = fnv1a64_u64(h, quant_u64(d[0], 10000.0));
            h = fnv1a64_u64(h, quant_u64(d[1], 10000.0));
            h = fnv1a64_u64(h, quant_u64(d[2], 10000.0));
            h = fnv1a64_u64(h, quant_u64(final_var[i], 100000.0));
        }
    }

    mse_noisy /= (PIXELS * 3) as f64;
    mse_denoised /= (PIXELS * 3) as f64;

    if mse_denoised >= mse_noisy * 0.45 {
        return 0xDEAD0050;
    }

    h = fnv1a64_u64(h, quant_u64(mse_noisy as f32, 100000.0));
    h = fnv1a64_u64(h, quant_u64(mse_denoised as f32, 100000.0));
    h
}
