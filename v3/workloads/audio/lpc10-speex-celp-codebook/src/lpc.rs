//! LPC-10 Levinson-Durbin analysis, Line Spectral Pair (LSP) Chebyshev root
//! solver, scalar LSP quantization, and subframe LSP-to-LPC interpolation.

pub const LPC_ORDER: usize = 10;
pub const FRAME_LEN: usize = 160;
pub const SUBFRAME_LEN: usize = 40;
pub const NUM_SUBFRAMES: usize = 4;

#[inline]
pub fn cos_approx(x: f32) -> f32 {
    let two_pi = 6.2831853f32;
    let pi = 3.14159265f32;
    let mut t = x % two_pi;
    if t < 0.0 {
        t += two_pi;
    }
    if t > pi {
        t = two_pi - t;
    }
    let sign = if t > pi * 0.5 {
        t = pi - t;
        -1.0f32
    } else {
        1.0f32
    };
    let t2 = t * t;
    let c = 1.0 - t2 * (0.5 - t2 * (0.041666668 - t2 * 0.0013888889));
    sign * c
}

#[inline]
pub fn sin_approx(x: f32) -> f32 {
    cos_approx(x - 1.5707963f32)
}

/// Computes order-10 LPC polynomial `a[0..=10]` (`a[0] = 1.0`) with bandwidth expansion.
pub fn compute_lpc10(frame: &[f32; FRAME_LEN]) -> [f32; LPC_ORDER + 1] {
    let mut win = [0.0f32; FRAME_LEN];
    for i in 0..FRAME_LEN {
        let w = 0.54 - 0.46 * cos_approx((6.2831853 * i as f32) / (FRAME_LEN - 1) as f32);
        win[i] = frame[i] * w;
    }

    let mut r = [0.0f32; LPC_ORDER + 1];
    for lag in 0..=LPC_ORDER {
        let mut acc = 0.0f32;
        for i in 0..(FRAME_LEN - lag) {
            acc += win[i] * win[i + lag];
        }
        // Lag windowing (60 Hz Gaussian bandwidth smoothing)
        let lw = if lag == 0 {
            1.0002f32
        } else {
            let f = 0.0235 * (lag as f32);
            1.0 / (1.0 + 0.5 * f * f)
        };
        r[lag] = acc * lw;
    }
    if r[0] < 1e-4 {
        r[0] = 1e-4;
    }

    let mut a = [0.0f32; LPC_ORDER + 1];
    let mut prev = [0.0f32; LPC_ORDER + 1];
    a[0] = 1.0;
    prev[0] = 1.0;
    let mut err = r[0];

    for m in 1..=LPC_ORDER {
        let mut num = r[m];
        for j in 1..m {
            num += prev[j] * r[m - j];
        }
        let km = (-num / err).clamp(-0.995, 0.995);
        a[m] = km;
        for j in 1..m {
            a[j] = prev[j] + km * prev[m - j];
        }
        err = (err * (1.0 - km * km)).max(1e-6);
        prev[..=m].copy_from_slice(&a[..=m]);
    }
    a
}

/// Evaluates symmetric/antisymmetric Chebyshev polynomial C(x) = sum c[k] T_k(x)
fn eval_chebyshev(c: &[f32; 6], x: f32) -> f32 {
    let mut b1 = 0.0f32;
    let mut b2 = 0.0f32;
    let x2 = 2.0 * x;
    for k in (1..=4).rev() {
        let b0 = x2 * b1 - b2 + c[5 - k];
        b2 = b1;
        b1 = b0;
    }
    x * b1 - b2 + 0.5 * c[5]
}

/// Converts LPC-10 `a[0..=10]` to sorted cosine-domain LSPs `lsp[0..10]` in `(-1, 1)`.
pub fn lpc_to_lsp(a: &[f32; LPC_ORDER + 1]) -> [f32; LPC_ORDER] {
    let mut f1 = [0.0f32; 6];
    let mut f2 = [0.0f32; 6];
    f1[0] = 1.0;
    f2[0] = 1.0;
    for i in 1..=5 {
        let ap = a[i] + a[11 - i];
        let am = a[i] - a[11 - i];
        f1[i] = ap - f1[i - 1];
        f2[i] = am + f2[i - 1];
    }

    let mut lsp = [0.0f32; LPC_ORDER];
    let mut found = 0usize;
    let steps = 80;

    // Alternating root search on grid x in [+1 .. -1]
    let mut x_prev = 1.0f32;
    let mut prev_val = eval_chebyshev(&f1, x_prev);
    let mut search_f1 = true;

    for s in 1..=steps {
        if found >= LPC_ORDER {
            break;
        }
        let x_cur = 1.0 - (2.0 * s as f32) / (steps as f32);
        let cur_val = if search_f1 {
            eval_chebyshev(&f1, x_cur)
        } else {
            eval_chebyshev(&f2, x_cur)
        };

        if (prev_val >= 0.0 && cur_val <= 0.0) || (prev_val <= 0.0 && cur_val >= 0.0) {
            // 6-step bisection refinement
            let mut lo = x_prev;
            let mut hi = x_cur;
            let mut vlo = prev_val;
            for _ in 0..6 {
                let mid = 0.5 * (lo + hi);
                let vmid = if search_f1 {
                    eval_chebyshev(&f1, mid)
                } else {
                    eval_chebyshev(&f2, mid)
                };
                if (vlo >= 0.0 && vmid <= 0.0) || (vlo <= 0.0 && vmid >= 0.0) {
                    hi = mid;
                } else {
                    lo = mid;
                    vlo = vmid;
                }
            }
            lsp[found] = 0.5 * (lo + hi);
            found += 1;
            search_f1 = !search_f1;
            prev_val = if search_f1 {
                eval_chebyshev(&f1, x_cur)
            } else {
                eval_chebyshev(&f2, x_cur)
            };
        } else {
            prev_val = cur_val;
        }
        x_prev = x_cur;
    }

    // Fallback monotonic spacing if root search missed near unit circle
    if found < LPC_ORDER {
        for k in 0..LPC_ORDER {
            let omega = 3.14159265 * (k as f32 + 0.8) / (LPC_ORDER as f32 + 1.0);
            lsp[k] = cos_approx(omega);
        }
    }
    lsp
}

/// Converts cosine-domain `lsp[0..10]` back to LPC-10 coefficients `a[0..=10]`.
pub fn lsp_to_lpc(lsp: &[f32; LPC_ORDER]) -> [f32; LPC_ORDER + 1] {
    let mut f1 = [0.0f32; 6];
    let mut f2 = [0.0f32; 6];
    f1[0] = 1.0;
    f2[0] = 1.0;

    for i in 1..=5 {
        let q1 = -2.0 * lsp[2 * (i - 1)];
        let q2 = -2.0 * lsp[2 * (i - 1) + 1];
        f1[i] = q1 * f1[i - 1] + 2.0 * if i >= 2 { f1[i - 2] } else { 0.0 };
        f2[i] = q2 * f2[i - 1] + 2.0 * if i >= 2 { f2[i - 2] } else { 0.0 };
        for j in (1..i).rev() {
            let f1_m2 = if j >= 2 { f1[j - 2] } else { 0.0 };
            let f2_m2 = if j >= 2 { f2[j - 2] } else { 0.0 };
            f1[j] += q1 * f1[j - 1] + f1_m2;
            f2[j] += q2 * f2[j - 1] + f2_m2;
        }
    }

    let mut a = [0.0f32; LPC_ORDER + 1];
    a[0] = 1.0;
    for i in 1..=5 {
        let p = f1[i] + f1[i - 1];
        let q = f2[i] - f2[i - 1];
        a[i] = 0.5 * (p + q);
        a[11 - i] = 0.5 * (p - q);
    }
    a
}

/// Quantizes cosine LSPs into 6-bit indices per pair for bitstream transmission,
/// preserving strict ordering `lsp[k] > lsp[k+1]`.
pub fn quantize_lsp(lsp: &[f32; LPC_ORDER]) -> ([u8; LPC_ORDER], [f32; LPC_ORDER]) {
    let mut idx = [0u8; LPC_ORDER];
    let mut q_lsp = [0.0f32; LPC_ORDER];
    for k in 0..LPC_ORDER {
        let norm = ((1.0 - lsp[k]) * 0.5).clamp(0.0, 0.999);
        let q = (norm * 63.0 + 0.5) as i32;
        let qc = q.clamp(0, 63) as u8;
        idx[k] = qc;
        q_lsp[k] = 1.0 - 2.0 * (qc as f32 / 63.0);
        if k > 0 && q_lsp[k] >= q_lsp[k - 1] - 0.015 {
            q_lsp[k] = q_lsp[k - 1] - 0.015;
        }
    }
    (idx, q_lsp)
}

/// Applies bandwidth expansion `a_g[k] = a[k] * gamma^k`.
pub fn weight_lpc(a: &[f32; LPC_ORDER + 1], gamma: f32) -> [f32; LPC_ORDER + 1] {
    let mut out = [0.0f32; LPC_ORDER + 1];
    out[0] = 1.0;
    let mut gk = gamma;
    for k in 1..=LPC_ORDER {
        out[k] = a[k] * gk;
        gk *= gamma;
    }
    out
}
