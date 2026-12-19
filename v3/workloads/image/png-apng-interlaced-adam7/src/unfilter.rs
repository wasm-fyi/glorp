use core::arch::wasm32::*;

#[inline]
pub fn unfilter_scanline(
    ftype: u8,
    raw: &[u8],
    prev: &[u8],
    out: &mut [u8],
    bpp: usize,
) -> Result<(), &'static str> {
    let n = raw.len();
    match ftype {
        0 => {
            out.copy_from_slice(raw);
        }
        1 => {
            for i in 0..n {
                let a = if i >= bpp { out[i - bpp] } else { 0 };
                out[i] = raw[i].wrapping_add(a);
            }
        }
        2 => {
            for i in 0..n {
                out[i] = raw[i].wrapping_add(prev[i]);
            }
        }
        3 => {
            for i in 0..n {
                let a = if i >= bpp { out[i - bpp] } else { 0 };
                let b = prev[i];
                let avg = (((a as u16) + (b as u16)) >> 1) as u8;
                out[i] = raw[i].wrapping_add(avg);
            }
        }
        4 => {
            for i in 0..n {
                let a = if i >= bpp { out[i - bpp] as i32 } else { 0 };
                let b = prev[i] as i32;
                let c = if i >= bpp { prev[i - bpp] as i32 } else { 0 };
                let p = a + b - c;
                let pa = (p - a).abs();
                let pb = (p - b).abs();
                let pc = (p - c).abs();
                let pred = if pa <= pb && pa <= pc {
                    a
                } else if pb <= pc {
                    b
                } else {
                    c
                };
                out[i] = raw[i].wrapping_add(pred as u8);
            }
        }
        _ => return Err("invalid PNG filter type"),
    }
    Ok(())
}

/// Composites `src` sub-rect `(rx, ry, rw, rh)` onto `canvas` (`cw x ch`) using
/// APNG blend_op (`0=SOURCE`, `1=OVER`) accelerated with Wasm 3.0 relaxed-SIMD.
#[target_feature(enable = "simd128,relaxed-simd")]
pub unsafe fn blend_rect_relaxed(
    canvas: &mut [u8],
    cw: usize,
    src: &[u8],
    rx: usize,
    ry: usize,
    rw: usize,
    rh: usize,
    blend_op: u8,
) {
    if blend_op == 0 {
        for y in 0..rh {
            let dst_row = ((ry + y) * cw + rx) * 4;
            let src_row = y * rw * 4;
            canvas[dst_row..dst_row + rw * 4]
                .copy_from_slice(&src[src_row..src_row + rw * 4]);
        }
        return;
    }

    let v255 = f32x4_splat(255.0);
    let vinv255 = f32x4_splat(1.0 / 255.0);
    let vone = f32x4_splat(1.0);
    let vhalf = f32x4_splat(0.5);
    let vzero = f32x4_splat(0.0);

    for y in 0..rh {
        let dst_row = ((ry + y) * cw + rx) * 4;
        let src_row = y * rw * 4;
        for x in 0..rw {
            let si = src_row + x * 4;
            let di = dst_row + x * 4;
            let sa_u8 = src[si + 3];
            if sa_u8 == 0 {
                continue;
            }
            if sa_u8 == 255 {
                canvas[di..di + 4].copy_from_slice(&src[si..si + 4]);
                continue;
            }
            let da_u8 = canvas[di + 3];

            let vs = f32x4(
                src[si] as f32,
                src[si + 1] as f32,
                src[si + 2] as f32,
                255.0,
            );
            let vd = f32x4(
                canvas[di] as f32,
                canvas[di + 1] as f32,
                canvas[di + 2] as f32,
                da_u8 as f32,
            );

            let sa = sa_u8 as f32 / 255.0;
            let da = da_u8 as f32 / 255.0;
            let out_a = sa + da * (1.0 - sa);
            if out_a <= 1e-6 {
                canvas[di..di + 4].fill(0);
                continue;
            }

            // Porter-Duff Over in relaxed-SIMD FMA
            let ws = f32x4_splat(sa / out_a);
            let wd = f32x4_splat((da * (1.0 - sa)) / out_a);
            let blended = f32x4_relaxed_madd(ws, vs, f32x4_mul(wd, vd));
            let clamped = f32x4_relaxed_min(v255, f32x4_relaxed_max(vzero, f32x4_add(blended, vhalf)));
            let iv = i32x4_trunc_sat_f32x4(clamped);

            canvas[di] = i32x4_extract_lane::<0>(iv) as u8;
            canvas[di + 1] = i32x4_extract_lane::<1>(iv) as u8;
            canvas[di + 2] = i32x4_extract_lane::<2>(iv) as u8;
            canvas[di + 3] = (out_a * 255.0 + 0.5).clamp(0.0, 255.0) as u8;

            let _ = (vinv255, vone);
        }
    }
}
