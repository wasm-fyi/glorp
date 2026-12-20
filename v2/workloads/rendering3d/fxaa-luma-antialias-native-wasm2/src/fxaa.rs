use crate::scene::{HEIGHT, NUM_PIX, WIDTH};

const EDGE_THRESHOLD: f32 = 1.0 / 8.0;     // 0.125 (FXAA Quality default)
const EDGE_THRESHOLD_MIN: f32 = 1.0 / 16.0; // 0.0625 (avoid dark noise)
const SUBPIX_QUALITY: f32 = 0.75;

const STEP_SIZES: [f32; 12] = [1.0, 1.0, 1.0, 1.0, 1.5, 2.0, 2.0, 2.0, 2.0, 4.0, 8.0, 8.0];

pub struct FxaaStats {
    pub edges_detected: u32,
    pub horiz_edges: u32,
    pub vert_edges: u32,
    pub pixels_blended: u32,
    pub span_steps_total: u32,
}

#[inline(always)]
fn unpack_rgb(c: u32) -> (f32, f32, f32) {
    let r = ((c) & 0xFF) as f32 * (1.0 / 255.0);
    let g = ((c >> 8) & 0xFF) as f32 * (1.0 / 255.0);
    let b = ((c >> 16) & 0xFF) as f32 * (1.0 / 255.0);
    (r, g, b)
}

#[inline(always)]
fn clamp_u8(x: f32) -> u8 {
    let v = x * 255.0 + 0.5;
    if v <= 0.0 {
        0
    } else if v >= 255.0 {
        255
    } else {
        v as u8
    }
}

#[inline(always)]
fn pack_rgb(r: f32, g: f32, b: f32) -> u32 {
    (clamp_u8(r) as u32)
        | ((clamp_u8(g) as u32) << 8)
        | ((clamp_u8(b) as u32) << 16)
        | 0xFF00_0000
}

#[inline(always)]
fn clamp_coord(v: isize, max_val: usize) -> usize {
    if v < 0 {
        0
    } else if (v as usize) >= max_val {
        max_val - 1
    } else {
        v as usize
    }
}

fn sample_luma_bilinear(luma: &[f32; NUM_PIX], x: f32, y: f32) -> f32 {
    let fx = x.max(0.0).min((WIDTH - 1) as f32);
    let fy = y.max(0.0).min((HEIGHT - 1) as f32);
    let x0 = libm::floorf(fx) as isize;
    let y0 = libm::floorf(fy) as isize;
    let tx = fx - (x0 as f32);
    let ty = fy - (y0 as f32);

    let ix0 = clamp_coord(x0, WIDTH);
    let ix1 = clamp_coord(x0 + 1, WIDTH);
    let iy0 = clamp_coord(y0, HEIGHT);
    let iy1 = clamp_coord(y0 + 1, HEIGHT);

    let l00 = luma[iy0 * WIDTH + ix0];
    let l10 = luma[iy0 * WIDTH + ix1];
    let l01 = luma[iy1 * WIDTH + ix0];
    let l11 = luma[iy1 * WIDTH + ix1];

    let a = l00 + (l10 - l00) * tx;
    let b = l01 + (l11 - l01) * tx;
    a + (b - a) * ty
}

fn sample_rgb_bilinear(src: &[u32; NUM_PIX], x: f32, y: f32) -> (f32, f32, f32) {
    let fx = x.max(0.0).min((WIDTH - 1) as f32);
    let fy = y.max(0.0).min((HEIGHT - 1) as f32);
    let x0 = libm::floorf(fx) as isize;
    let y0 = libm::floorf(fy) as isize;
    let tx = fx - (x0 as f32);
    let ty = fy - (y0 as f32);

    let ix0 = clamp_coord(x0, WIDTH);
    let ix1 = clamp_coord(x0 + 1, WIDTH);
    let iy0 = clamp_coord(y0, HEIGHT);
    let iy1 = clamp_coord(y0 + 1, HEIGHT);

    let (r00, g00, b00) = unpack_rgb(src[iy0 * WIDTH + ix0]);
    let (r10, g10, b10) = unpack_rgb(src[iy0 * WIDTH + ix1]);
    let (r01, g01, b01) = unpack_rgb(src[iy1 * WIDTH + ix0]);
    let (r11, g11, b11) = unpack_rgb(src[iy1 * WIDTH + ix1]);

    let r0 = r00 + (r10 - r00) * tx;
    let g0 = g00 + (g10 - g00) * tx;
    let b0 = b00 + (b10 - b00) * tx;

    let r1 = r01 + (r11 - r01) * tx;
    let g1 = g01 + (g11 - g01) * tx;
    let b1 = b01 + (b11 - b01) * tx;

    (r0 + (r1 - r0) * ty, g0 + (g1 - g0) * ty, b0 + (b1 - b0) * ty)
}

pub fn apply_fxaa_311(
    src: &[u32; NUM_PIX],
    luma: &mut [f32; NUM_PIX],
    dst: &mut [u32; NUM_PIX],
) -> FxaaStats {
    // 1. Precompute Rec.601 luma cache
    let mut i = 0;
    while i < NUM_PIX {
        let (r, g, b) = unpack_rgb(src[i]);
        luma[i] = 0.299 * r + 0.587 * g + 0.114 * b;
        dst[i] = src[i];
        i += 1;
    }

    let mut stats = FxaaStats {
        edges_detected: 0,
        horiz_edges: 0,
        vert_edges: 0,
        pixels_blended: 0,
        span_steps_total: 0,
    };

    let mut y = 1usize;
    while y + 1 < HEIGHT {
        let row_m = y * WIDTH;
        let row_n = (y - 1) * WIDTH;
        let row_s = (y + 1) * WIDTH;

        let mut x = 1usize;
        while x + 1 < WIDTH {
            let idx = row_m + x;
            let luma_m = luma[idx];
            let luma_n = luma[row_n + x];
            let luma_s = luma[row_s + x];
            let luma_w = luma[row_m + x - 1];
            let luma_e = luma[row_m + x + 1];

            let luma_min = luma_m.min(luma_n.min(luma_s)).min(luma_w.min(luma_e));
            let luma_max = luma_m.max(luma_n.max(luma_s)).max(luma_w.max(luma_e));
            let luma_range = luma_max - luma_min;

            // 2. Local contrast early-out
            if luma_range < EDGE_THRESHOLD_MIN.max(luma_max * EDGE_THRESHOLD) {
                x += 1;
                continue;
            }

            stats.edges_detected += 1;

            // 3. Diagonal luma neighbors + sub-pixel aliasing filter
            let luma_nw = luma[row_n + x - 1];
            let luma_ne = luma[row_n + x + 1];
            let luma_sw = luma[row_s + x - 1];
            let luma_se = luma[row_s + x + 1];

            let luma_ns = luma_n + luma_s;
            let luma_we = luma_w + luma_e;
            let subpix_nswe = luma_ns + luma_we;
            let subpix_nwsene = luma_nw + luma_ne;
            let subpix_swse = luma_sw + luma_se;

            let edge_horz = libm::fabsf((-2.0 * luma_w) + luma_nw + luma_sw)
                + libm::fabsf((-2.0 * luma_m) + luma_ns) * 2.0
                + libm::fabsf((-2.0 * luma_e) + luma_ne + luma_se);

            let edge_vert = libm::fabsf((-2.0 * luma_n) + luma_nw + luma_ne)
                + libm::fabsf((-2.0 * luma_m) + luma_we) * 2.0
                + libm::fabsf((-2.0 * luma_s) + luma_sw + luma_se);

            let is_horizontal = edge_horz >= edge_vert;
            if is_horizontal {
                stats.horiz_edges += 1;
            } else {
                stats.vert_edges += 1;
            }

            let luma1 = if is_horizontal { luma_n } else { luma_w };
            let luma2 = if is_horizontal { luma_s } else { luma_e };
            let grad1 = luma1 - luma_m;
            let grad2 = luma2 - luma_m;
            let is_1_steepest = libm::fabsf(grad1) >= libm::fabsf(grad2);

            let grad_scaled = 0.25 * libm::fabsf(grad1).max(libm::fabsf(grad2));
            let step_len = if is_1_steepest { -1.0f32 } else { 1.0f32 };
            let luma_local_avg = if is_1_steepest {
                0.5 * (luma1 + luma_m)
            } else {
                0.5 * (luma2 + luma_m)
            };

            let subpix_a = subpix_nswe * 2.0 + (subpix_nwsene + subpix_swse);
            let subpix_b = (subpix_a * (1.0 / 12.0)) - luma_m;
            let subpix_c = (libm::fabsf(subpix_b) / luma_range).min(1.0);
            let subpix_d = ((-2.0 * subpix_c) + 3.0) * subpix_c * subpix_c;
            let subpix_offset = subpix_d * subpix_d * SUBPIX_QUALITY;

            // 4. Shift 0.5 px perpendicular to edge, then run 12-step bidirectional edge-end search
            let (mut cur_x, mut cur_y, off_x, off_y) = if is_horizontal {
                (x as f32, (y as f32) + step_len * 0.5, 1.0f32, 0.0f32)
            } else {
                ((x as f32) + step_len * 0.5, y as f32, 0.0f32, 1.0f32)
            };

            let mut uv1x = cur_x - off_x;
            let mut uv1y = cur_y - off_y;
            let mut uv2x = cur_x + off_x;
            let mut uv2y = cur_y + off_y;

            let mut luma_end1 = sample_luma_bilinear(luma, uv1x, uv1y) - luma_local_avg;
            let mut luma_end2 = sample_luma_bilinear(luma, uv2x, uv2y) - luma_local_avg;
            let mut reached1 = libm::fabsf(luma_end1) >= grad_scaled;
            let mut reached2 = libm::fabsf(luma_end2) >= grad_scaled;

            if !reached1 {
                uv1x -= off_x * STEP_SIZES[0];
                uv1y -= off_y * STEP_SIZES[0];
            }
            if !reached2 {
                uv2x += off_x * STEP_SIZES[0];
                uv2y += off_y * STEP_SIZES[0];
            }

            let mut step = 1usize;
            while step < STEP_SIZES.len() && (!reached1 || !reached2) {
                stats.span_steps_total += 1;
                if !reached1 {
                    luma_end1 = sample_luma_bilinear(luma, uv1x, uv1y) - luma_local_avg;
                    reached1 = libm::fabsf(luma_end1) >= grad_scaled;
                }
                if !reached2 {
                    luma_end2 = sample_luma_bilinear(luma, uv2x, uv2y) - luma_local_avg;
                    reached2 = libm::fabsf(luma_end2) >= grad_scaled;
                }
                if !reached1 {
                    uv1x -= off_x * STEP_SIZES[step];
                    uv1y -= off_y * STEP_SIZES[step];
                }
                if !reached2 {
                    uv2x += off_x * STEP_SIZES[step];
                    uv2y += off_y * STEP_SIZES[step];
                }
                step += 1;
            }

            // 5. Distance to nearest edge end & sub-pixel offset selection
            let dst1 = if is_horizontal { (x as f32) - uv1x } else { (y as f32) - uv1y };
            let dst2 = if is_horizontal { uv2x - (x as f32) } else { uv2y - (y as f32) };

            let is_dir1 = dst1 < dst2;
            let dst_min = dst1.min(dst2);
            let span_len = (dst1 + dst2).max(1e-5);
            let pixel_offset = -dst_min / span_len + 0.5;

            let is_luma_m_smaller = luma_m < luma_local_avg;
            let end_luma = if is_dir1 { luma_end1 } else { luma_end2 };
            let correct_variation = (end_luma < 0.0) != is_luma_m_smaller;
            let edge_offset = if correct_variation { pixel_offset } else { 0.0 };
            let final_offset = edge_offset.max(subpix_offset);

            if final_offset > 0.0 {
                if is_horizontal {
                    cur_y = (y as f32) + final_offset * step_len;
                    cur_x = x as f32;
                } else {
                    cur_x = (x as f32) + final_offset * step_len;
                    cur_y = y as f32;
                }
                let (rr, gg, bb) = sample_rgb_bilinear(src, cur_x, cur_y);
                dst[idx] = pack_rgb(rr, gg, bb);
                stats.pixels_blended += 1;
            }

            x += 1;
        }
        y += 1;
    }

    stats
}
