#![no_std]

mod image;
mod simd_filter;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use image::{RgbaF32, PIXELS};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut BUF_SRC: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_TMP: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_GAUSS: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_BILAT: [RgbaF32; PIXELS] = [RgbaF32::ZERO; PIXELS];
static mut BUF_LUMA: [f32; PIXELS] = [0.0; PIXELS];
static mut BUF_GRAD: [f32; PIXELS] = [0.0; PIXELS];
static mut BUF_OUT: [u8; PIXELS * 4] = [0; PIXELS * 4];

#[no_mangle]
pub extern "C" fn benchmark() -> u32 {
    unsafe {
        let src = &mut *addr_of_mut!(BUF_SRC);
        let tmp = &mut *addr_of_mut!(BUF_TMP);
        let gauss = &mut *addr_of_mut!(BUF_GAUSS);
        let bilat = &mut *addr_of_mut!(BUF_BILAT);
        let luma = &mut *addr_of_mut!(BUF_LUMA);
        let grad = &mut *addr_of_mut!(BUF_GRAD);
        let out = &mut *addr_of_mut!(BUF_OUT);

        // 1. Procedural HDR RGBA texture synthesis
        image::synthesize_texture(src);

        // 2. Separable 5x5 Gaussian blur (SIMD128)
        simd_filter::gaussian_blur_5x5(src, tmp, gauss);

        // 3. Edge-preserving 3x3 bilateral filter on smoothed image (SIMD128)
        simd_filter::bilateral_3x3(gauss, bilat);

        // 4. Compute Rec.709 luminance + 3x3 Sobel gradient magnitude (SIMD128)
        simd_filter::compute_luma(bilat, luma);
        simd_filter::sobel_magnitude_simd(luma, grad);

        // 5. Edge-enhanced Reinhard tone-map + saturating i32x4.trunc_sat_f32x4 pack to RGBA8
        simd_filter::tonemap_and_pack_rgba8(bilat, grad, out);

        // 6. Deterministic FNV-1a checksum across full RGBA8 frame
        image::fnv1a_rgba8(out)
    }
}
