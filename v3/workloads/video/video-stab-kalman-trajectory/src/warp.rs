use crate::features::{FRAME_BYTES, FRAME_H, FRAME_W};
use nalgebra::Matrix3;

extern "C" {
    fn stab_check_crop_bounds_hinted(u_q8: i32, v_q8: i32, max_u_q8: i32, max_v_q8: i32) -> i32;
}

/// Bilinear inverse-homography frame warp with Wasm 3.0 branch-hinted crop boundary check.
pub fn warp_frame_bilinear(
    src: &[u8; FRAME_BYTES],
    h_inv: &Matrix3<f64>,
    dst: &mut [u8; FRAME_BYTES],
) -> u32 {
    let max_u_q8 = ((FRAME_W - 2) << 8) as i32;
    let max_v_q8 = ((FRAME_H - 2) << 8) as i32;
    let mut oob_pixels: u32 = 0;

    let m00 = h_inv[(0, 0)];
    let m01 = h_inv[(0, 1)];
    let m02 = h_inv[(0, 2)];
    let m10 = h_inv[(1, 0)];
    let m11 = h_inv[(1, 1)];
    let m12 = h_inv[(1, 2)];

    for y in 0..FRAME_H {
        let yf = y as f64;
        let row_u0 = m01 * yf + m02;
        let row_v0 = m11 * yf + m12;
        for x in 0..FRAME_W {
            let xf = x as f64;
            let u = m00 * xf + row_u0;
            let v = m10 * xf + row_v0;

            let u_q8 = libm::round(u * 256.0) as i32;
            let v_q8 = libm::round(v * 256.0) as i32;
            let in_bounds = unsafe { stab_check_crop_bounds_hinted(u_q8, v_q8, max_u_q8, max_v_q8) };

            let (cu, cv) = if in_bounds == 0 {
                oob_pixels += 1;
                (
                    u_q8.clamp(0, max_u_q8),
                    v_q8.clamp(0, max_v_q8),
                )
            } else {
                (u_q8, v_q8)
            };

            let ix = (cu >> 8) as usize;
            let iy = (cv >> 8) as usize;
            let fx = cu & 255;
            let fy = cv & 255;
            let inv_fx = 256 - fx;
            let inv_fy = 256 - fy;

            let p00 = src[iy * FRAME_W + ix] as i32;
            let p10 = src[iy * FRAME_W + ix + 1] as i32;
            let p01 = src[(iy + 1) * FRAME_W + ix] as i32;
            let p11 = src[(iy + 1) * FRAME_W + ix + 1] as i32;

            let w00 = inv_fx * inv_fy;
            let w10 = fx * inv_fy;
            let w01 = inv_fx * fy;
            let w11 = fx * fy;

            let val = (p00 * w00 + p10 * w10 + p01 * w01 + p11 * w11 + 32768) >> 16;
            dst[y * FRAME_W + x] = val.clamp(0, 255) as u8;
        }
    }

    oob_pixels
}
