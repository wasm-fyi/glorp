use libm::fabs;

pub const FRAME_W: usize = 96;
pub const FRAME_H: usize = 72;
pub const FRAME_BYTES: usize = FRAME_W * FRAME_H;
pub const MAX_FEATURES: usize = 48;

#[allow(dead_code)]
#[derive(Clone, Copy)]
pub struct FeaturePair {
    pub x0: f64,
    pub y0: f64,
    pub x1: f64,
    pub y1: f64,
    pub score: f64,
}

#[inline]
fn sample_bilinear(img: &[u8; FRAME_BYTES], x: f64, y: f64) -> f64 {
    let cx = if x < 0.0 {
        0.0
    } else if x > (FRAME_W - 2) as f64 {
        (FRAME_W - 2) as f64
    } else {
        x
    };
    let cy = if y < 0.0 {
        0.0
    } else if y > (FRAME_H - 2) as f64 {
        (FRAME_H - 2) as f64
    } else {
        y
    };

    let ix = cx as usize;
    let iy = cy as usize;
    let fx = cx - (ix as f64);
    let fy = cy - (iy as f64);

    let p00 = img[iy * FRAME_W + ix] as f64;
    let p10 = img[iy * FRAME_W + ix + 1] as f64;
    let p01 = img[(iy + 1) * FRAME_W + ix] as f64;
    let p11 = img[(iy + 1) * FRAME_W + ix + 1] as f64;

    let top = p00 + fx * (p10 - p00);
    let bot = p01 + fx * (p11 - p01);
    top + fy * (bot - top)
}

/// Detects top Shi-Tomasi grid corners on frame `prev` and tracks them into `curr`
/// via iterative 9x9 Lucas-Kanade optical flow.
pub fn track_features_lk(
    prev: &[u8; FRAME_BYTES],
    curr: &[u8; FRAME_BYTES],
    out_pairs: &mut [FeaturePair; MAX_FEATURES],
) -> usize {
    // Compute spatial gradients on prev
    let mut ix_buf = [0.0f64; FRAME_BYTES];
    let mut iy_buf = [0.0f64; FRAME_BYTES];

    for y in 1..(FRAME_H - 1) {
        for x in 1..(FRAME_W - 1) {
            let idx = y * FRAME_W + x;
            ix_buf[idx] = 0.5 * ((prev[idx + 1] as f64) - (prev[idx - 1] as f64));
            iy_buf[idx] = 0.5 * ((prev[idx + FRAME_W] as f64) - (prev[idx - FRAME_W] as f64));
        }
    }

    // Divide 96x72 into 8x6 = 48 cells of 12x12, pick strongest Shi-Tomasi corner per cell
    let mut count = 0usize;
    for cy in 0..6 {
        for cx in 0..8 {
            let x_start = (cx * 12 + 3).max(6);
            let x_end = ((cx + 1) * 12 - 3).min(FRAME_W - 6);
            let y_start = (cy * 12 + 3).max(6);
            let y_end = ((cy + 1) * 12 - 3).min(FRAME_H - 6);

            let mut best_x = x_start;
            let mut best_y = y_start;
            let mut best_eig = -1.0f64;

            for y in y_start..y_end {
                for x in x_start..x_end {
                    let mut gxx = 0.0f64;
                    let mut gxy = 0.0f64;
                    let mut gyy = 0.0f64;
                    for wy in (y - 2)..=(y + 2) {
                        for wx in (x - 2)..=(x + 2) {
                            let p = wy * FRAME_W + wx;
                            let gx = ix_buf[p];
                            let gy = iy_buf[p];
                            gxx += gx * gx;
                            gxy += gx * gy;
                            gyy += gy * gy;
                        }
                    }
                    let tr = gxx + gyy;
                    let disc = libm::sqrt(((gxx - gyy) * (gxx - gyy) + 4.0 * gxy * gxy).max(0.0));
                    let lambda_min = 0.5 * (tr - disc);
                    if lambda_min > best_eig {
                        best_eig = lambda_min;
                        best_x = x;
                        best_y = y;
                    }
                }
            }

            if best_eig < 120.0 {
                continue;
            }

            // Structure tensor over 9x9 window around (best_x, best_y)
            let mut sxx = 0.0f64;
            let mut sxy = 0.0f64;
            let mut syy = 0.0f64;
            for wy in (best_y - 4)..=(best_y + 4) {
                for wx in (best_x - 4)..=(best_x + 4) {
                    let p = wy * FRAME_W + wx;
                    let gx = ix_buf[p];
                    let gy = iy_buf[p];
                    sxx += gx * gx;
                    sxy += gx * gy;
                    syy += gy * gy;
                }
            }
            let det = sxx * syy - sxy * sxy;
            if fabs(det) < 1e-4 {
                continue;
            }

            // Iterative Gauss-Newton Lucas-Kanade (6 iterations)
            let mut u = 0.0f64;
            let mut v = 0.0f64;
            let mut valid = true;

            for _iter in 0..6 {
                let mut bx = 0.0f64;
                let mut by = 0.0f64;
                for dy in -4..=4 {
                    for dx in -4..=4 {
                        let px = (best_x as isize + dx) as usize;
                        let py = (best_y as isize + dy) as usize;
                        let p = py * FRAME_W + px;
                        let i0 = prev[p] as f64;
                        let i1 = sample_bilinear(curr, (px as f64) + u, (py as f64) + v);
                        let it = i1 - i0;
                        bx += ix_buf[p] * it;
                        by += iy_buf[p] * it;
                    }
                }
                let du = (-syy * bx + sxy * by) / det;
                let dv = (sxy * bx - sxx * by) / det;
                u += du;
                v += dv;
                if fabs(u) > 10.0 || fabs(v) > 10.0 {
                    valid = false;
                    break;
                }
                if du * du + dv * dv < 1e-4 {
                    break;
                }
            }

            if valid && count < MAX_FEATURES {
                out_pairs[count] = FeaturePair {
                    x0: best_x as f64,
                    y0: best_y as f64,
                    x1: (best_x as f64) + u,
                    y1: (best_y as f64) + v,
                    score: best_eig,
                };
                count += 1;
            }
        }
    }

    count
}
