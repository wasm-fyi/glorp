use core::arch::wasm32::*;
use glam::Vec3;

pub struct GradeParams {
    pub contrast: f32,
    pub pivot: f32,
    pub vibrance: f32,
    pub saturation: f32,
    pub cos_hue: f32,
    pub sin_hue: f32,
    pub shadow_ab: [f32; 2],
    pub midtone_ab: [f32; 2],
    pub highlight_ab: [f32; 2],
}

/// Fast SIMD128 cube root for non-negative floats using IEEE-754 bit-hack initial guess
/// followed by 3 Halley iterations: y_{n+1} = y * (y^3 + 2x) / (2y^3 + x).
#[inline(always)]
unsafe fn fast_cbrt_f32x4(x: v128) -> v128 {
    let eps = f32x4_splat(1e-12);
    let clamped = f32x4_max(x, eps);

    // Bit-hack approximation: (bits / 3) + 0x2a517d47 -> multiply by 0x55555556 >> 32 or scalar/shift?
    // Approximate 1/3 * exp via shift-and-add: (x_bits >> 2) + (x_bits >> 4) + (x_bits >> 6) + (x_bits >> 8)
    // = 0.33203125 * x_bits, then bias = 0x2a517d47
    let b = clamped;
    let b2 = u32x4_shr(b, 2);
    let b4 = u32x4_shr(b, 4);
    let b6 = u32x4_shr(b, 6);
    let b8 = u32x4_shr(b, 8);
    let third = i32x4_add(i32x4_add(b2, b4), i32x4_add(b6, b8));
    let mut y = i32x4_add(third, i32x4_splat(0x2a555555_u32 as i32));

    let two = f32x4_splat(2.0);
    for _ in 0..3 {
        let y3 = f32x4_mul(f32x4_mul(y, y), y);
        let num = f32x4_add(y3, f32x4_mul(two, clamped));
        let den = f32x4_add(f32x4_mul(two, y3), clamped);
        y = f32x4_mul(y, f32x4_div(num, den));
    }
    let is_zero = f32x4_le(x, eps);
    v128_bitselect(f32x4_splat(0.0), y, is_zero)
}

#[inline(always)]
unsafe fn mat3_mul_soa(
    m: &[f32; 9],
    x: v128,
    y: v128,
    z: v128,
) -> (v128, v128, v128) {
    let o0 = f32x4_add(
        f32x4_mul(f32x4_splat(m[0]), x),
        f32x4_add(f32x4_mul(f32x4_splat(m[1]), y), f32x4_mul(f32x4_splat(m[2]), z)),
    );
    let o1 = f32x4_add(
        f32x4_mul(f32x4_splat(m[3]), x),
        f32x4_add(f32x4_mul(f32x4_splat(m[4]), y), f32x4_mul(f32x4_splat(m[5]), z)),
    );
    let o2 = f32x4_add(
        f32x4_mul(f32x4_splat(m[6]), x),
        f32x4_add(f32x4_mul(f32x4_splat(m[7]), y), f32x4_mul(f32x4_splat(m[8]), z)),
    );
    (o0, o1, o2)
}

/// Processes 4 pixels in SoA layout (R[4], G[4], B[4]) through:
/// linear sRGB -> LMS -> fast cbrt -> Oklab -> Oklch perceptual grade -> soft gamut map -> linear sRGB
#[inline]
pub fn grade_chunk_4_simd(
    r_in: &[f32; 4],
    g_in: &[f32; 4],
    b_in: &[f32; 4],
    r_out: &mut [f32; 4],
    g_out: &mut [f32; 4],
    b_out: &mut [f32; 4],
    params: &GradeParams,
) {
    // Björn Ottosson Oklab M1 & M2 matrices (row-major)
    const M1: [f32; 9] = [
        0.4122214708, 0.5363325363, 0.0514459929,
        0.2119034982, 0.6806995451, 0.1073969566,
        0.0883024619, 0.2817188376, 0.6299787005,
    ];
    const M2: [f32; 9] = [
        0.2104542553,  0.7936177850, -0.0040720468,
        1.9779984951, -2.4285922050,  0.4505937099,
        0.0259040371,  0.7827717662, -0.8086757660,
    ];
    const M2_INV: [f32; 9] = [
        1.0,  0.3963377774,  0.2158037573,
        1.0, -0.1055613458, -0.0638541728,
        1.0, -0.0894841775, -1.2914855480,
    ];
    const M1_INV: [f32; 9] = [
         4.0767416621, -3.3077115913,  0.2309699292,
        -1.2684380046,  2.6097574011, -0.3413193965,
        -0.0041960863, -0.7034186147,  1.7076147010,
    ];

    unsafe {
        let vr = v128_load(r_in.as_ptr() as *const v128);
        let vg = v128_load(g_in.as_ptr() as *const v128);
        let vb = v128_load(b_in.as_ptr() as *const v128);

        // 1. Linear sRGB -> LMS
        let (l, m, s) = mat3_mul_soa(&M1, vr, vg, vb);

        // 2. Fast SIMD cube-root
        let lp = fast_cbrt_f32x4(l);
        let mp = fast_cbrt_f32x4(m);
        let sp = fast_cbrt_f32x4(s);

        // 3. LMS' -> Oklab (L, a, b)
        let (mut ok_l, mut ok_a, mut ok_b) = mat3_mul_soa(&M2, lp, mp, sp);

        // 4. Perceptual contrast & lift/gamma/gain on L
        let zero = f32x4_splat(0.0);
        let one = f32x4_splat(1.0);
        let pivot = f32x4_splat(params.pivot);
        let contrast = f32x4_splat(params.contrast);
        let l_centered = f32x4_sub(ok_l, pivot);
        // Smooth S-curve contrast around perceptual mid-gray L=0.58
        ok_l = f32x4_add(pivot, f32x4_mul(l_centered, contrast));
        ok_l = f32x4_min(f32x4_max(ok_l, zero), one);

        // 5. Hue rotation in (a, b) plane
        let c_h = f32x4_splat(params.cos_hue);
        let s_h = f32x4_splat(params.sin_hue);
        let rot_a = f32x4_sub(f32x4_mul(ok_a, c_h), f32x4_mul(ok_b, s_h));
        let rot_b = f32x4_add(f32x4_mul(ok_a, s_h), f32x4_mul(ok_b, c_h));

        // 6. Adaptive vibrance + saturation scaling
        let chroma2 = f32x4_add(f32x4_mul(rot_a, rot_a), f32x4_mul(rot_b, rot_b));
        let chroma = f32x4_sqrt(chroma2);
        let sat_boost = f32x4_add(
            f32x4_splat(params.saturation),
            f32x4_mul(
                f32x4_splat(params.vibrance),
                f32x4_max(zero, f32x4_sub(one, f32x4_mul(chroma, f32x4_splat(3.5)))),
            ),
        );
        ok_a = f32x4_mul(rot_a, sat_boost);
        ok_b = f32x4_mul(rot_b, sat_boost);

        // 7. 3-way perceptual shadow/midtone/highlight color balance in (a, b)
        let w_sh = f32x4_max(zero, f32x4_sub(one, f32x4_mul(ok_l, f32x4_splat(2.5))));
        let w_hi = f32x4_max(zero, f32x4_sub(f32x4_mul(ok_l, f32x4_splat(2.5)), f32x4_splat(1.5)));
        let w_mid = f32x4_max(zero, f32x4_sub(one, f32x4_add(w_sh, w_hi)));

        ok_a = f32x4_add(
            ok_a,
            f32x4_add(
                f32x4_mul(w_sh, f32x4_splat(params.shadow_ab[0])),
                f32x4_add(
                    f32x4_mul(w_mid, f32x4_splat(params.midtone_ab[0])),
                    f32x4_mul(w_hi, f32x4_splat(params.highlight_ab[0])),
                ),
            ),
        );
        ok_b = f32x4_add(
            ok_b,
            f32x4_add(
                f32x4_mul(w_sh, f32x4_splat(params.shadow_ab[1])),
                f32x4_add(
                    f32x4_mul(w_mid, f32x4_splat(params.midtone_ab[1])),
                    f32x4_mul(w_hi, f32x4_splat(params.highlight_ab[1])),
                ),
            ),
        );

        // 8. Oklab -> LMS' -> cube -> linear sRGB
        let (lp2, mp2, sp2) = mat3_mul_soa(&M2_INV, ok_l, ok_a, ok_b);
        let l2 = f32x4_mul(f32x4_mul(lp2, lp2), lp2);
        let m2 = f32x4_mul(f32x4_mul(mp2, mp2), mp2);
        let s2 = f32x4_mul(f32x4_mul(sp2, sp2), sp2);

        let (ro, go, bo) = mat3_mul_soa(&M1_INV, l2, m2, s2);

        v128_store(r_out.as_mut_ptr() as *mut v128, ro);
        v128_store(g_out.as_mut_ptr() as *mut v128, go);
        v128_store(b_out.as_mut_ptr() as *mut v128, bo);
    }

    // 9. Hue-preserving soft gamut compression toward perceptual gray L^3
    for i in 0..4 {
        let mut rgb = Vec3::new(r_out[i], g_out[i], b_out[i]);
        let min_c = rgb.min_element();
        let max_c = rgb.max_element();
        if min_c < 0.0 || max_c > 1.0 {
            let luma = (0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z).clamp(0.0, 1.0);
            let mut t = 1.0f32;
            for c in [rgb.x, rgb.y, rgb.z] {
                if c < 0.0 && (luma - c) > 1e-6 {
                    t = t.min(luma / (luma - c));
                } else if c > 1.0 && (c - luma) > 1e-6 {
                    t = t.min((1.0 - luma) / (c - luma));
                }
            }
            rgb = Vec3::splat(luma) + (rgb - Vec3::splat(luma)) * t;
        }
        r_out[i] = rgb.x.clamp(0.0, 1.0);
        g_out[i] = rgb.y.clamp(0.0, 1.0);
        b_out[i] = rgb.z.clamp(0.0, 1.0);
    }
}
