#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

const WIENER_PREC_BITS: i32 = 7;
const WIENER_PREC: i32 = 1 << WIENER_PREC_BITS; // 128

#[inline]
fn sample_unit(plane: &[u8], stride: usize, x0: usize, y0: usize, x1: usize, y1: usize, x: i32, y: i32) -> i32 {
    let cx = x.clamp(x0 as i32, (x1 - 1) as i32) as usize;
    let cy = y.clamp(y0 as i32, (y1 - 1) as i32) as usize;
    plane[cy * stride + cx] as i32
}

/// Solves 3x3 symmetric linear system A * x = b via partial-pivoted Gaussian elimination.
fn solve_3x3(mut a: [[f64; 3]; 3], mut b: [f64; 3]) -> Option<[f64; 3]> {
    for col in 0..3 {
        let mut piv = col;
        let mut best = a[col][col].abs();
        for r in (col + 1)..3 {
            if a[r][col].abs() > best {
                best = a[r][col].abs();
                piv = r;
            }
        }
        if best < 1.0e-9 {
            return None;
        }
        if piv != col {
            a.swap(col, piv);
            b.swap(col, piv);
        }
        let inv = 1.0 / a[col][col];
        for c in col..3 {
            a[col][c] *= inv;
        }
        b[col] *= inv;
        for r in 0..3 {
            if r == col { continue; }
            let f = a[r][col];
            for c in col..3 {
                a[r][c] -= f * a[col][c];
            }
            b[r] -= f * b[col];
        }
    }
    Some(b)
}

/// Computes optimal symmetric 7-tap Wiener filter coefficients [w0, w1, w2] for a restoration unit
/// by solving least-squares normal equations against the reference signal (encoder/restoration unit model).
pub fn estimate_wiener_taps(
    ref_plane: &[u8],
    src_plane: &[u8],
    w: usize,
    h: usize,
    x0: usize,
    y0: usize,
    uw: usize,
    uh: usize,
    fallback: [i16; 3],
) -> [i16; 3] {
    let x1 = (x0 + uw).min(w);
    let y1 = (y0 + uh).min(h);
    let mut m = [[0.0f64; 3]; 3];
    let mut rhs = [0.0f64; 3];

    for y in (y0 + 3)..y1.saturating_sub(3) {
        for x in (x0 + 3)..x1.saturating_sub(3) {
            let p = y * w + x;
            let s0 = src_plane[p] as f64;
            let d = (ref_plane[p] as f64) - s0;
            let b0 = ((src_plane[p - 3] as f64) + (src_plane[p + 3] as f64) - 2.0 * s0)
                   + ((src_plane[(y - 3) * w + x] as f64) + (src_plane[(y + 3) * w + x] as f64) - 2.0 * s0);
            let b1 = ((src_plane[p - 2] as f64) + (src_plane[p + 2] as f64) - 2.0 * s0)
                   + ((src_plane[(y - 2) * w + x] as f64) + (src_plane[(y + 2) * w + x] as f64) - 2.0 * s0);
            let b2 = ((src_plane[p - 1] as f64) + (src_plane[p + 1] as f64) - 2.0 * s0)
                   + ((src_plane[(y - 1) * w + x] as f64) + (src_plane[(y + 1) * w + x] as f64) - 2.0 * s0);
            let basis = [b0, b1, b2];
            for i in 0..3 {
                rhs[i] += d * basis[i];
                for j in 0..3 {
                    m[i][j] += basis[i] * basis[j];
                }
            }
        }
    }
    // Small Tikhonov regularization for numerical stability
    for i in 0..3 {
        m[i][i] += 256.0;
    }

    if let Some(sol) = solve_3x3(m, rhs) {
        let q0 = (sol[0] * (WIENER_PREC as f64)).round() as i16;
        let q1 = (sol[1] * (WIENER_PREC as f64)).round() as i16;
        let q2 = (sol[2] * (WIENER_PREC as f64)).round() as i16;
        // Clamp to AV1 Wiener tap bounds
        [q0.clamp(-5, 10), q1.clamp(-23, 8), q2.clamp(-17, 46)]
    } else {
        fallback
    }
}

/// Wasm 3.0 relaxed-SIMD 7-tap symmetric dot product using decomposed positive/negative
/// non-negative 7-bit weights (strictly in 0..127 so `i32x4_relaxed_dot_i8x16_i7x16_add`
/// is 100% deterministic across V8 and Wasmtime).
#[inline]
fn wiener_dot7_4px(win: &[[i16; 7]; 4], taps: [i16; 7]) -> [i32; 4] {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        // Decompose taps into positive (0..127) and negative-magnitude (0..127)
        let mut pos_w = [0i8; 16];
        let mut neg_w = [0i8; 16];
        for k in 0..7 {
            let t = taps[k];
            let p_val = if t > 0 { t.min(127) as i8 } else { 0 };
            let n_val = if t < 0 { (-t).min(127) as i8 } else { 0 };
            for lane in 0..4 {
                let off = lane * 4;
                if k < 4 {
                    pos_w[off + k] = p_val;
                    neg_w[off + k] = n_val;
                }
            }
        }
        let mut pos_w2 = [0i8; 16];
        let mut neg_w2 = [0i8; 16];
        for k in 4..7 {
            let t = taps[k];
            let p_val = if t > 0 { t.min(127) as i8 } else { 0 };
            let n_val = if t < 0 { (-t).min(127) as i8 } else { 0 };
            for lane in 0..4 {
                pos_w2[lane * 4 + (k - 4)] = p_val;
                neg_w2[lane * 4 + (k - 4)] = n_val;
            }
        }

        // Sample bytes shifted by -128 -> signed i8 in [-128, 127], weights strictly in [0, 127]!
        let mut s_lo = [0i8; 16];
        let mut s_hi = [0i8; 16];
        for lane in 0..4 {
            for k in 0..4 {
                s_lo[lane * 4 + k] = (win[lane][k] - 128) as i8;
            }
            for k in 4..7 {
                s_hi[lane * 4 + (k - 4)] = (win[lane][k] - 128) as i8;
            }
        }

        let vs_lo = v128_load(s_lo.as_ptr() as *const v128);
        let vs_hi = v128_load(s_hi.as_ptr() as *const v128);
        let vp_lo = v128_load(pos_w.as_ptr() as *const v128);
        let vp_hi = v128_load(pos_w2.as_ptr() as *const v128);
        let vn_lo = v128_load(neg_w.as_ptr() as *const v128);
        let vn_hi = v128_load(neg_w2.as_ptr() as *const v128);

        let zero = i32x4_splat(0);
        let pos_sum = i32x4_relaxed_dot_i8x16_i7x16_add(vs_hi, vp_hi, i32x4_relaxed_dot_i8x16_i7x16_add(vs_lo, vp_lo, zero));
        let neg_sum = i32x4_relaxed_dot_i8x16_i7x16_add(vs_hi, vn_hi, i32x4_relaxed_dot_i8x16_i7x16_add(vs_lo, vn_lo, zero));
        let diff = i32x4_sub(pos_sum, neg_sum);

        // Add back 128 * sum(taps) = 128 * 128 = 16384
        let tap_sum: i32 = taps.iter().map(|&v| v as i32).sum();
        let res_vec = i32x4_add(diff, i32x4_splat(128 * tap_sum));
        let mut out = [0i32; 4];
        v128_store(out.as_mut_ptr() as *mut v128, res_vec);
        out
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut out = [0i32; 4];
        for lane in 0..4 {
            let mut s = 0i32;
            for k in 0..7 {
                s += (win[lane][k] as i32) * (taps[k] as i32);
            }
            out[lane] = s;
        }
        out
    }
}

/// Applies separable 7-tap AV1 Wiener restoration over `unit_size x unit_size` units.
pub fn apply_wiener_plane(
    ref_plane: &[u8],
    src: &[u8],
    w: usize,
    h: usize,
    unit_size: usize,
    fallback_taps: [i16; 3],
) -> (Vec<u8>, Vec<[i16; 3]>) {
    let mut dst = vec![0u8; w * h];
    let mut used_taps = Vec::new();
    let mut tmp = vec![0i16; w * h];

    for y0 in (0..h).step_by(unit_size) {
        let uh = unit_size.min(h - y0);
        let y1 = y0 + uh;
        for x0 in (0..w).step_by(unit_size) {
            let uw = unit_size.min(w - x0);
            let x1 = x0 + uw;

            let t3 = estimate_wiener_taps(ref_plane, src, w, h, x0, y0, uw, uh, fallback_taps);
            used_taps.push(t3);
            let center = (WIENER_PREC as i16) - 2 * (t3[0] + t3[1] + t3[2]);
            let taps = [t3[0], t3[1], t3[2], center, t3[2], t3[1], t3[0]];

            // Pass 1: Horizontal 7-tap filter (rounded with 4-bit intermediate headroom, shift 3)
            for y in y0..y1 {
                let mut x = x0;
                while x + 4 <= x1 {
                    let mut wins = [[0i16; 7]; 4];
                    for lane in 0..4 {
                        let px = (x + lane) as i32;
                        for k in 0..7 {
                            wins[lane][k] = sample_unit(src, w, x0, y0, x1, y1, px + (k as i32 - 3), y as i32) as i16;
                        }
                    }
                    let sums = wiener_dot7_4px(&wins, taps);
                    for lane in 0..4 {
                        tmp[y * w + x + lane] = ((sums[lane] + (1 << 2)) >> 3).clamp(0, 4095) as i16;
                    }
                    x += 4;
                }
                while x < x1 {
                    let mut s = 0i32;
                    for k in 0..7 {
                        let v = sample_unit(src, w, x0, y0, x1, y1, x as i32 + (k as i32 - 3), y as i32);
                        s += v * (taps[k] as i32);
                    }
                    tmp[y * w + x] = ((s + (1 << 2)) >> 3).clamp(0, 4095) as i16;
                    x += 1;
                }
            }

            // Pass 2: Vertical 7-tap filter (remaining 11 bits shift -> 128 * 128 / 8 = 2048)
            for y in y0..y1 {
                for x in x0..x1 {
                    let mut s = 0i32;
                    for k in 0..7 {
                        let cy = (y as i32 + (k as i32 - 3)).clamp(y0 as i32, (y1 - 1) as i32) as usize;
                        s += (tmp[cy * w + x] as i32) * (taps[k] as i32);
                    }
                    let val = (s + (1 << 10)) >> 11;
                    dst[y * w + x] = val.clamp(0, 255) as u8;
                }
            }
        }
    }

    (dst, used_taps)
}
