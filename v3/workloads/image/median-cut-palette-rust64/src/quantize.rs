use alloc::vec;
use alloc::vec::Vec;

#[derive(Clone, Copy)]
pub struct ColorBin {
    pub r_sum: u64,
    pub g_sum: u64,
    pub b_sum: u64,
    pub r2_sum: u64,
    pub g2_sum: u64,
    pub b2_sum: u64,
    pub count: u32,
    pub r_mean: u8,
    pub g_mean: u8,
    pub b_mean: u8,
}

#[derive(Clone, Copy)]
struct ColorBox {
    start: usize,
    len: usize,
    total_pop: u32,
    r_min: u8,
    r_max: u8,
    g_min: u8,
    g_max: u8,
    b_min: u8,
    b_max: u8,
    variance_score: u64,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Axis {
    Red,
    Green,
    Blue,
}

#[inline]
fn hist_index(r: u8, g: u8, b: u8) -> usize {
    (((r >> 3) as usize) << 10) | (((g >> 3) as usize) << 5) | ((b >> 3) as usize)
}

pub fn build_histogram_5bit(rgb: &[u8]) -> Vec<ColorBin> {
    const BUCKETS: usize = 32 * 32 * 32;
    let mut table = vec![
        ColorBin {
            r_sum: 0,
            g_sum: 0,
            b_sum: 0,
            r2_sum: 0,
            g2_sum: 0,
            b2_sum: 0,
            count: 0,
            r_mean: 0,
            g_mean: 0,
            b_mean: 0,
        };
        BUCKETS
    ];

    for px in rgb.chunks_exact(3) {
        let r = px[0];
        let g = px[1];
        let b = px[2];
        let idx = hist_index(r, g, b);
        let entry = &mut table[idx];
        let ru = r as u64;
        let gu = g as u64;
        let bu = b as u64;
        entry.r_sum += ru;
        entry.g_sum += gu;
        entry.b_sum += bu;
        entry.r2_sum += ru * ru;
        entry.g2_sum += gu * gu;
        entry.b2_sum += bu * bu;
        entry.count += 1;
    }

    let mut out = Vec::with_capacity(4096);
    for mut bin in table {
        if bin.count > 0 {
            let n = bin.count as u64;
            bin.r_mean = ((bin.r_sum + (n >> 1)) / n) as u8;
            bin.g_mean = ((bin.g_sum + (n >> 1)) / n) as u8;
            bin.b_mean = ((bin.b_sum + (n >> 1)) / n) as u8;
            out.push(bin);
        }
    }
    out
}

fn make_box(bins: &[ColorBin], start: usize, len: usize) -> ColorBox {
    let mut r_min = 255u8;
    let mut r_max = 0u8;
    let mut g_min = 255u8;
    let mut g_max = 0u8;
    let mut b_min = 255u8;
    let mut b_max = 0u8;

    let mut total_pop = 0u64;
    let mut r_sum = 0u64;
    let mut g_sum = 0u64;
    let mut b_sum = 0u64;
    let mut r2_sum = 0u64;
    let mut g2_sum = 0u64;
    let mut b2_sum = 0u64;

    for bin in &bins[start..start + len] {
        if bin.r_mean < r_min { r_min = bin.r_mean; }
        if bin.r_mean > r_max { r_max = bin.r_mean; }
        if bin.g_mean < g_min { g_min = bin.g_mean; }
        if bin.g_mean > g_max { g_max = bin.g_mean; }
        if bin.b_mean < b_min { b_min = bin.b_mean; }
        if bin.b_mean > b_max { b_max = bin.b_mean; }

        total_pop += bin.count as u64;
        r_sum += bin.r_sum;
        g_sum += bin.g_sum;
        b_sum += bin.b_sum;
        r2_sum += bin.r2_sum;
        g2_sum += bin.g2_sum;
        b2_sum += bin.b2_sum;
    }

    // Exact integer RGB sum-of-squared-errors (SSE = sum(x^2) - sum(x)^2 / N)
    let sse = if total_pop > 0 {
        let sse_r = r2_sum.saturating_sub((r_sum * r_sum) / total_pop);
        let sse_g = g2_sum.saturating_sub((g_sum * g_sum) / total_pop);
        let sse_b = b2_sum.saturating_sub((b_sum * b_sum) / total_pop);
        // Weight perceptual luminance channels (R:3, G:4, B:2)
        sse_r * 3 + sse_g * 4 + sse_b * 2
    } else {
        0
    };

    ColorBox {
        start,
        len,
        total_pop: total_pop as u32,
        r_min,
        r_max,
        g_min,
        g_max,
        b_min,
        b_max,
        variance_score: sse,
    }
}

fn dominant_axis(bx: &ColorBox) -> Axis {
    let dr = (bx.r_max - bx.r_min) as u32 * 3;
    let dg = (bx.g_max - bx.g_min) as u32 * 4;
    let db = (bx.b_max - bx.b_min) as u32 * 2;
    if dg >= dr && dg >= db {
        Axis::Green
    } else if dr >= db {
        Axis::Red
    } else {
        Axis::Blue
    }
}

pub fn median_cut_palette(bins: &mut [ColorBin], target_colors: usize) -> Vec<[u8; 3]> {
    if bins.is_empty() {
        return Vec::new();
    }

    let mut boxes = Vec::with_capacity(target_colors);
    boxes.push(make_box(bins, 0, bins.len()));

    while boxes.len() < target_colors {
        // Select splittable box (len >= 2) with highest RGB variance SSE
        let mut best_idx = None;
        let mut best_score = 0u64;
        for (i, bx) in boxes.iter().enumerate() {
            if bx.len >= 2 && bx.variance_score >= best_score {
                best_score = bx.variance_score;
                best_idx = Some(i);
            }
        }

        let Some(idx) = best_idx else {
            break;
        };

        let bx = boxes[idx];
        let axis = dominant_axis(&bx);
        let slice = &mut bins[bx.start..bx.start + bx.len];

        match axis {
            Axis::Red => slice.sort_unstable_by_key(|b| (b.r_mean, b.g_mean, b.b_mean)),
            Axis::Green => slice.sort_unstable_by_key(|b| (b.g_mean, b.r_mean, b.b_mean)),
            Axis::Blue => slice.sort_unstable_by_key(|b| (b.b_mean, b.g_mean, b.r_mean)),
        }

        // Split at cumulative pixel-population median
        let half_pop = (bx.total_pop as u64) >> 1;
        let mut accum = 0u64;
        let mut mid = 1usize;
        for (k, bin) in slice.iter().enumerate() {
            accum += bin.count as u64;
            if accum >= half_pop && k + 1 < bx.len {
                mid = (k + 1).max(1);
                break;
            }
        }
        if mid >= bx.len {
            mid = bx.len / 2;
        }

        let left = make_box(bins, bx.start, mid);
        let right = make_box(bins, bx.start + mid, bx.len - mid);
        boxes[idx] = left;
        boxes.push(right);
    }

    let mut palette = Vec::with_capacity(boxes.len());
    for bx in &boxes {
        let mut r_sum = 0u64;
        let mut g_sum = 0u64;
        let mut b_sum = 0u64;
        let mut pop = 0u64;
        for bin in &bins[bx.start..bx.start + bx.len] {
            r_sum += bin.r_sum;
            g_sum += bin.g_sum;
            b_sum += bin.b_sum;
            pop += bin.count as u64;
        }
        if pop > 0 {
            palette.push([
                ((r_sum + (pop >> 1)) / pop) as u8,
                ((g_sum + (pop >> 1)) / pop) as u8,
                ((b_sum + (pop >> 1)) / pop) as u8,
            ]);
        }
    }
    palette
}

pub fn remap_image_nearest(rgb: &[u8], palette: &[[u8; 3]]) -> (Vec<u8>, Vec<u8>, u64) {
    let npix = rgb.len() / 3;
    let mut out_rgb = Vec::with_capacity(rgb.len());
    let mut out_idx = Vec::with_capacity(npix);
    let mut cache = vec![0xFFFFu16; 32 * 32 * 32];
    let mut sse_total = 0u64;

    for px in rgb.chunks_exact(3) {
        let r = px[0];
        let g = px[1];
        let b = px[2];
        let key = hist_index(r, g, b);

        let pidx = if cache[key] != 0xFFFF {
            cache[key] as usize
        } else {
            let mut best = 0usize;
            let mut best_d = u32::MAX;
            for (i, c) in palette.iter().enumerate() {
                let dr = (r as i32) - (c[0] as i32);
                let dg = (g as i32) - (c[1] as i32);
                let db = (b as i32) - (c[2] as i32);
                let d = (dr * dr * 3 + dg * dg * 4 + db * db * 2) as u32;
                if d < best_d {
                    best_d = d;
                    best = i;
                }
            }
            cache[key] = best as u16;
            best
        };

        let c = palette[pidx];
        out_idx.push(pidx as u8);
        out_rgb.push(c[0]);
        out_rgb.push(c[1]);
        out_rgb.push(c[2]);

        let dr = (r as i64) - (c[0] as i64);
        let dg = (g as i64) - (c[1] as i64);
        let db = (b as i64) - (c[2] as i64);
        sse_total += (dr * dr + dg * dg + db * db) as u64;
    }

    (out_rgb, out_idx, sse_total)
}
