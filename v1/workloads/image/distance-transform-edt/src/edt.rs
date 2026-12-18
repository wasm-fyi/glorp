// Meijster, Roerdink & Hesselink (2000) linear-time exact Euclidean Distance Transform.

#[inline]
fn sep(i: i32, u: i32, gi: i32, gu: i32) -> i32 {
    let num = u * u - i * i + gu * gu - gi * gi;
    let den = 2 * (u - i);
    num.div_euclid(den)
}

/// Computes exact squared Euclidean distance from every pixel to the nearest 0-valued
/// background/contour pixel using Meijster's 2-pass O(W*H) algorithm.
pub fn meijster_edt(
    mask: &[u8],
    w: usize,
    h: usize,
    g_col: &mut [i32],
    dt_sq: &mut [i32],
    s_stack: &mut [i32],
    t_stack: &mut [i32],
) {
    let inf = (w + h) as i32;

    // Pass 1: 1D vertical Manhattan distance per column (top-down then bottom-up)
    for x in 0..w {
        g_col[x] = if mask[x] == 0 { 0 } else { inf };
        for y in 1..h {
            let idx = y * w + x;
            let prev = g_col[idx - w];
            g_col[idx] = if mask[idx] == 0 {
                0
            } else if prev >= inf {
                inf
            } else {
                prev + 1
            };
        }
        for y in (0..h.saturating_sub(1)).rev() {
            let idx = y * w + x;
            let below = g_col[idx + w];
            if below < g_col[idx] {
                g_col[idx] = (below + 1).min(inf);
            }
        }
    }

    // Pass 2: Row-wise lower envelope of upward-opening parabolas
    for y in 0..h {
        let row = y * w;
        let mut q: usize = 0;
        s_stack[0] = 0;
        t_stack[0] = 0;

        for u in 1..w {
            let gu = g_col[row + u];
            let ui = u as i32;
            while q > 0 {
                let sq = s_stack[q];
                let gsq = g_col[row + sq as usize];
                if t_stack[q] > sep(sq, ui, gsq, gu) {
                    q -= 1;
                } else {
                    break;
                }
            }
            // Check q == 0 boundary separately so q never underflows
            let sq = s_stack[q];
            let gsq = g_col[row + sq as usize];
            let w_sep = sep(sq, ui, gsq, gu);
            if q == 0 && t_stack[0] > w_sep {
                s_stack[0] = ui;
            } else {
                let next_t = w_sep + 1;
                if next_t < (w as i32) {
                    q += 1;
                    s_stack[q] = ui;
                    t_stack[q] = next_t;
                }
            }
        }

        for u in (0..w).rev() {
            let sq = s_stack[q];
            let dx = (u as i32) - sq;
            let dy = g_col[row + sq as usize];
            dt_sq[row + u] = dx * dx + dy * dy;
            if (u as i32) == t_stack[q] && q > 0 {
                q -= 1;
            }
        }
    }
}

/// Brute-force reference O((w*h)^2) for verifying Meijster exactness on small grids.
pub fn brute_force_edt(mask: &[u8], w: usize, h: usize, out_sq: &mut [i32]) {
    let max_d = ((w + h) * (w + h)) as i32;
    for y in 0..h {
        for x in 0..w {
            if mask[y * w + x] == 0 {
                out_sq[y * w + x] = 0;
                continue;
            }
            let mut best = max_d;
            for py in 0..h {
                let dy = (y as i32) - (py as i32);
                let dy2 = dy * dy;
                if dy2 >= best {
                    continue;
                }
                for px in 0..w {
                    if mask[py * w + px] == 0 {
                        let dx = (x as i32) - (px as i32);
                        let d2 = dx * dx + dy2;
                        if d2 < best {
                            best = d2;
                        }
                    }
                }
            }
            out_sq[y * w + x] = best;
        }
    }
}
