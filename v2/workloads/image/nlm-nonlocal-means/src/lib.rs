#![no_std]

mod lut;
mod nlm;
mod scene;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use lut::ExpLut;
use nlm::{compute_mse_f32_vs_clean, compute_mse_u8_vs_clean, run_integral_nlm, SAT_LEN};
use scene::{synthesize_clean_and_noisy, RgbaF32, PIXELS};
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut BUF_CLEAN: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_NOISY: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_DIFF: [f32; PIXELS] = [0.0; PIXELS];
static mut BUF_SAT: [f32; SAT_LEN] = [0.0; SAT_LEN];
static mut BUF_ACC_RGB: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_ACC_W: [f32; PIXELS] = [0.0; PIXELS];
static mut BUF_OUT: [u8; PIXELS * 4] = [0; PIXELS * 4];
static mut EXP_LUT: ExpLut = ExpLut::ZERO;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        let clean = &mut *addr_of_mut!(BUF_CLEAN);
        let noisy = &mut *addr_of_mut!(BUF_NOISY);
        let diff = &mut *addr_of_mut!(BUF_DIFF);
        let sat = &mut *addr_of_mut!(BUF_SAT);
        let acc_rgb = &mut *addr_of_mut!(BUF_ACC_RGB);
        let acc_w = &mut *addr_of_mut!(BUF_ACC_W);
        let out = &mut *addr_of_mut!(BUF_OUT);
        let lut = &mut *addr_of_mut!(EXP_LUT);

        lut.init();

        let configs = [(0u32, 0.08f32, 0.11f32), (1u32, 0.12f32, 0.16f32)];
        let mut digest = 0x9e3779b97f4a7c15u64;

        for &(scene_id, sigma, h_param) in &configs {
            synthesize_clean_and_noisy(scene_id, sigma, clean, noisy);
            let noisy_mse = compute_mse_f32_vs_clean(clean, noisy);

            run_integral_nlm(noisy, lut, h_param, diff, sat, acc_rgb, acc_w, out);
            let denoised_mse = compute_mse_u8_vs_clean(clean, out);

            // Denoising must significantly reduce MSE vs noisy input
            if denoised_mse >= noisy_mse {
                return 0xDEAD0001u64 + (scene_id as u64);
            }

            let frame_hash = xxh3_64(out);
            digest ^= frame_hash;
            digest = digest.rotate_left(13).wrapping_mul(0x94d049bb133111eb);
            digest ^= denoised_mse;
        }

        digest
    }
}
