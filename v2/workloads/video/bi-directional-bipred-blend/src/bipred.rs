use core::arch::wasm32::*;

pub const WIDTH: usize = 128;
pub const HEIGHT: usize = 96;
pub const LUMA_LEN: usize = WIDTH * HEIGHT;
pub const CHROMA_W: usize = WIDTH / 2;
pub const CHROMA_H: usize = HEIGHT / 2;
pub const CHROMA_LEN: usize = CHROMA_W * CHROMA_H;

/// Explicit H.264/HEVC bi-prediction weight parameters for one component.
#[derive(Clone, Copy)]
pub struct BipredWeight {
    pub w0: i16,
    pub w1: i16,
    pub o0: i16,
    pub o1: i16,
    pub log2_denom: u8,
}

/// Derives H.264-style implicit temporal distance bi-prediction weights from POC deltas.
/// `poc_cur` lies between `poc_l0` and `poc_l1`.
pub fn implicit_bipred_weights(poc_l0: i32, poc_cur: i32, poc_l1: i32) -> BipredWeight {
    let td = (poc_l1 - poc_l0).clamp(-128, 127);
    if td == 0 {
        return BipredWeight {
            w0: 32,
            w1: 32,
            o0: 0,
            o1: 0,
            log2_denom: 5,
        };
    }
    let tb = (poc_cur - poc_l0).clamp(-128, 127);
    let tx = (16384 + (td.abs() >> 1)) / td;
    let dist_scale_factor = ((tb * tx + 32) >> 6).clamp(-1024, 1023);
    let mut w1 = (dist_scale_factor >> 2) as i16;
    if w1 < -64 || w1 > 128 {
        w1 = 32;
    }
    let w0 = 64 - w1;
    BipredWeight {
        w0,
        w1,
        o0: 0,
        o1: 0,
        log2_denom: 5,
    }
}

/// Synthesizes deterministic 8-bit YUV420 reference frames (L0 forward, L1 backward)
/// representing camera pan + cross-fade lighting change + moving foreground edges.
pub fn synthesize_reference_frames(
    l0_y: &mut [u8; LUMA_LEN],
    l1_y: &mut [u8; LUMA_LEN],
    l0_cb: &mut [u8; CHROMA_LEN],
    l1_cb: &mut [u8; CHROMA_LEN],
    l0_cr: &mut [u8; CHROMA_LEN],
    l1_cr: &mut [u8; CHROMA_LEN],
    scene_id: u32,
) {
    let pan = (scene_id as i32) * 3 + 5;
    for y in 0..HEIGHT {
        for x in 0..WIDTH {
            let idx = y * WIDTH + x;
            let gx = (x as i32) + pan;
            let gy = (y as i32) + (scene_id as i32);
            let bg0 = 42 + ((gx * 3 + gy * 2) & 127);
            let ring0 = if ((x as i32 - 48) * (x as i32 - 48) + (y as i32 - 44) * (y as i32 - 44)) < 484 {
                58
            } else {
                0
            };
            let p0 = (bg0 + ring0).clamp(16, 235) as u8;

            let gx1 = (x as i32) - pan;
            let gy1 = (y as i32) - (scene_id as i32);
            let bg1 = 68 + ((gx1 * 3 + gy1 * 2) & 127);
            let ring1 = if ((x as i32 - 76) * (x as i32 - 76) + (y as i32 - 52) * (y as i32 - 52)) < 484 {
                -42
            } else {
                0
            };
            let p1 = (((bg1 + ring1) * 7) / 8 + 12).clamp(16, 235) as u8;

            l0_y[idx] = p0;
            l1_y[idx] = p1;
        }
    }

    for cy in 0..CHROMA_H {
        for cx in 0..CHROMA_W {
            let idx = cy * CHROMA_W + cx;
            let cb0 = (96 + (((cx as i32) * 5 + (cy as i32) * 3 + (scene_id as i32) * 7) & 63)) as u8;
            let cr0 = (112 + (((cx as i32) * 3 + (cy as i32) * 7 + (scene_id as i32) * 5) & 63)) as u8;
            let cb1 = (108 + (((cx as i32) * 4 + (cy as i32) * 6 + (scene_id as i32) * 11) & 63)) as u8;
            let cr1 = (92 + (((cx as i32) * 6 + (cy as i32) * 2 + (scene_id as i32) * 9) & 63)) as u8;
            l0_cb[idx] = cb0;
            l1_cb[idx] = cb1;
            l0_cr[idx] = cr0;
            l1_cr[idx] = cr1;
        }
    }
}

/// 6-tap H.264-style half-pel / quarter-pel motion-compensated prediction into a 14-bit i16 block.
/// Uses `i16x8` sign-extended intermediate storage (`pred * 64 - 8192` in HEVC internal precision).
pub fn mc_block_i16(
    ref_plane: &[u8],
    stride: usize,
    w: usize,
    h: usize,
    bx: usize,
    by: usize,
    bw: usize,
    bh: usize,
    mvx_qpel: i32,
    mvy_qpel: i32,
    dst: &mut [i16],
) {
    const TAP6: [i32; 6] = [1, -5, 20, 20, -5, 1];
    let int_x = mvx_qpel >> 2;
    let int_y = mvy_qpel >> 2;
    let fx = mvx_qpel & 3;
    let fy = mvy_qpel & 3;

    let sample = |sx: i32, sy: i32| -> i32 {
        let cx = sx.clamp(0, (w as i32) - 1) as usize;
        let cy = sy.clamp(0, (h as i32) - 1) as usize;
        ref_plane[cy * stride + cx] as i32
    };

    for dy in 0..bh {
        for dx in 0..bw {
            let sx = (bx + dx) as i32 + int_x;
            let sy = (by + dy) as i32 + int_y;
            let mut val = if fx == 0 && fy == 0 {
                sample(sx, sy) << 6
            } else if fx == 2 && fy == 0 {
                let mut acc = 0i32;
                for k in 0..6 {
                    acc += TAP6[k] * sample(sx + (k as i32) - 2, sy);
                }
                (acc + 16) >> 5 << 6 >> 1 // normalize to 14-bit (<< 6 scale)
            } else {
                // Bilinear quarter-pel fallback in 14-bit scale (<< 6)
                let wx1 = fx;
                let wx0 = 4 - fx;
                let wy1 = fy;
                let wy0 = 4 - fy;
                let p00 = sample(sx, sy);
                let p10 = sample(sx + 1, sy);
                let p01 = sample(sx, sy + 1);
                let p11 = sample(sx + 1, sy + 1);
                let h0 = p00 * wx0 + p10 * wx1;
                let h1 = p01 * wx0 + p11 * wx1;
                (h0 * wy0 + h1 * wy1) << 2 // * 16 * 4 = * 64
            };
            // Store in HEVC-like signed 14-bit offset representation (centered around 0)
            val -= 8192;
            dst[dy * bw + dx] = val as i16;
        }
    }
}

/// SIMD128 weighted bidirectional blend of L0 and L1 `i16` prediction blocks into 8-bit `u8` output.
/// Computes per-pixel:
/// `clamp(((w0 * (pred0 + 8192) + w1 * (pred1 + 8192) + round) >> shift) + offset, 0, 255)`
/// where `pred0, pred1` are signed 14-bit (6-bit fractional) residuals, so effective shift is `log2_denom + 7`.
#[inline(never)]
pub fn bipred_blend_block_simd(
    pred0: &[i16],
    pred1: &[i16],
    dst: &mut [u8],
    dst_stride: usize,
    bx: usize,
    by: usize,
    bw: usize,
    bh: usize,
    weight: BipredWeight,
) {
    let shift = (weight.log2_denom as u32) + 7; // +6 for internal 14-bit scale, +1 for bipred
    let round_val: i32 = 1 << (shift - 1);
    let offset_sum: i32 = ((weight.o0 as i32) + (weight.o1 as i32) + 1) >> 1;

    let vw0 = i32x4_splat(weight.w0 as i32);
    let vw1 = i32x4_splat(weight.w1 as i32);
    let vbias = i32x4_splat(8192);
    let vround = i32x4_splat(round_val);
    let voff = i32x4_splat(offset_sum);

    for dy in 0..bh {
        let row_src = dy * bw;
        let row_dst = (by + dy) * dst_stride + bx;
        let mut dx = 0;

        while dx + 8 <= bw {
            unsafe {
                let p0_v = v128_load(pred0.as_ptr().add(row_src + dx) as *const v128);
                let p1_v = v128_load(pred1.as_ptr().add(row_src + dx) as *const v128);

                // Sign-extend i16x8 -> two i32x4 vectors (uses Wasm sign-extension / simd128)
                let p0_lo = i32x4_add(i32x4_extend_low_i16x8(p0_v), vbias);
                let p0_hi = i32x4_add(i32x4_extend_high_i16x8(p0_v), vbias);
                let p1_lo = i32x4_add(i32x4_extend_low_i16x8(p1_v), vbias);
                let p1_hi = i32x4_add(i32x4_extend_high_i16x8(p1_v), vbias);

                let sum_lo = i32x4_add(
                    i32x4_add(i32x4_mul(p0_lo, vw0), i32x4_mul(p1_lo, vw1)),
                    vround,
                );
                let sum_hi = i32x4_add(
                    i32x4_add(i32x4_mul(p0_hi, vw0), i32x4_mul(p1_hi, vw1)),
                    vround,
                );

                let out_lo = i32x4_add(i32x4_shr(sum_lo, shift), voff);
                let out_hi = i32x4_add(i32x4_shr(sum_hi, shift), voff);

                let packed16 = i16x8_narrow_i32x4(out_lo, out_hi);
                let packed8 = u8x16_narrow_i16x8(packed16, packed16);
                let lo64 = i64x2_extract_lane::<0>(packed8);
                core::ptr::write_unaligned(dst.as_mut_ptr().add(row_dst + dx) as *mut i64, lo64);
            }
            dx += 8;
        }

        while dx < bw {
            let s0 = (pred0[row_src + dx] as i32) + 8192;
            let s1 = (pred1[row_src + dx] as i32) + 8192;
            let val = ((weight.w0 as i32 * s0 + weight.w1 as i32 * s1 + round_val) >> shift) + offset_sum;
            dst[row_dst + dx] = val.clamp(0, 255) as u8;
            dx += 1;
        }
    }
}
