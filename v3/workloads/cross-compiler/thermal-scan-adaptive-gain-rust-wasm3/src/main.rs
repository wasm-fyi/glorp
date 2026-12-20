#![no_std]

use core::arch::wasm32::*;

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unreachable()
}

#[no_mangle]
pub extern "C" fn benchmark() -> i32 {
    let mut digest = 17;
    for frame in 0..32 {
        let mut report = [0; 16];
        for band in 0..16 {
            let mut band_energy = 0;
            for y in 0..128 {
                for quad in 0..2 {
                    let mut pixels = [0; 4];
                    let mut offsets = [0; 4];
                    let mut defects = [0; 4];
                    for lane in 0..4 {
                        let x = band * 8 + quad * 4 + lane;
                        let x = x as i32;
                        pixels[lane] = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096;
                        offsets[lane] = 80 + (11 * x + 5 * frame) % 240;
                        defects[lane] = if (29 * x + 17 * y + 7 * frame) % 119 < 21 { -1 } else { 0 };
                    }
                    // Each load spans exactly the four i32 values of its temporary array.
                    let (pixels, offsets, defects) = unsafe {
                        (v128_load(pixels.as_ptr().cast()), v128_load(offsets.as_ptr().cast()),
                         v128_load(defects.as_ptr().cast()))
                    };
                    let linear = i32x4_max(i32x4_splat(0), i32x4_sub(pixels, offsets));
                    let standard = u32x4_shr(i32x4_mul(linear, i32x4_splat(4 + (band as i32 + frame) % 7)), 3);
                    let saturated = i32x4_add(u32x4_shr(linear, 2), i32x4_splat(704));
                    // Each defect mask lane is 0 or -1, so lane selection is exact.
                    let calibrated = i32x4_relaxed_laneselect(saturated, standard, defects);
                    let limited = i32x4_min(calibrated, i32x4_splat(4095));
                    band_energy += i32x4_extract_lane::<0>(limited) + i32x4_extract_lane::<1>(limited)
                        + i32x4_extract_lane::<2>(limited) + i32x4_extract_lane::<3>(limited);
                }
            }
            report[band] = band_energy;
        }
        for value in report {
            digest = (31 * digest + value) % 16777213;
        }
    }
    digest
}
