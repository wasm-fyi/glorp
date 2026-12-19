use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;

/// Pack/unpack ARGB bytes (A<<24 | R<<16 | G<<8 | B -> little endian [B, G, R, A]).
#[inline]
pub fn add_pixels(a: u32, b: u32) -> u32 {
    let ba = ((a & 0xFF) + (b & 0xFF)) & 0xFF;
    let ga = (((a >> 8) & 0xFF) + ((b >> 8) & 0xFF)) & 0xFF;
    let ra = (((a >> 16) & 0xFF) + ((b >> 16) & 0xFF)) & 0xFF;
    let aa = (((a >> 24) & 0xFF) + ((b >> 24) & 0xFF)) & 0xFF;
    (aa << 24) | (ra << 16) | (ga << 8) | ba
}

#[inline]
pub fn sub_pixels(a: u32, b: u32) -> u32 {
    let ba = ((a & 0xFF).wrapping_sub(b & 0xFF)) & 0xFF;
    let ga = (((a >> 8) & 0xFF).wrapping_sub((b >> 8) & 0xFF)) & 0xFF;
    let ra = (((a >> 16) & 0xFF).wrapping_sub((b >> 16) & 0xFF)) & 0xFF;
    let aa = (((a >> 24) & 0xFF).wrapping_sub((b >> 24) & 0xFF)) & 0xFF;
    (aa << 24) | (ra << 16) | (ga << 8) | ba
}

#[inline]
fn average2(a: u32, b: u32) -> u32 {
    let ba = ((a & 0xFF) + (b & 0xFF)) >> 1;
    let ga = (((a >> 8) & 0xFF) + ((b >> 8) & 0xFF)) >> 1;
    let ra = (((a >> 16) & 0xFF) + ((b >> 16) & 0xFF)) >> 1;
    let aa = (((a >> 24) & 0xFF) + ((b >> 24) & 0xFF)) >> 1;
    (aa << 24) | (ra << 16) | (ga << 8) | ba
}

#[inline]
fn clamp_add_sub_full(a: u32, b: u32, c: u32) -> u32 {
    let mut out = 0u32;
    for shift in [0u32, 8, 16, 24] {
        let va = ((a >> shift) & 0xFF) as i32;
        let vb = ((b >> shift) & 0xFF) as i32;
        let vc = ((c >> shift) & 0xFF) as i32;
        let res = (va + vb - vc).clamp(0, 255) as u32;
        out |= res << shift;
    }
    out
}

#[inline]
fn clamp_add_sub_half(a: u32, b: u32) -> u32 {
    let mut out = 0u32;
    for shift in [0u32, 8, 16, 24] {
        let va = ((a >> shift) & 0xFF) as i32;
        let vb = ((b >> shift) & 0xFF) as i32;
        let res = (va + ((va - vb) >> 1)).clamp(0, 255) as u32;
        out |= res << shift;
    }
    out
}

#[inline]
fn select_predictor(left: u32, top: u32, top_left: u32) -> u32 {
    let mut p_left = 0i32;
    let mut p_top = 0i32;
    for shift in [0u32, 8, 16, 24] {
        let l = ((left >> shift) & 0xFF) as i32;
        let t = ((top >> shift) & 0xFF) as i32;
        let tl = ((top_left >> shift) & 0xFF) as i32;
        let p = l + t - tl;
        p_left += (p - l).abs();
        p_top += (p - t).abs();
    }
    if p_left <= p_top {
        left
    } else {
        top
    }
}

/// Evaluate all 14 WebP VP8L spatial predictors (modes 0..13).
#[inline]
pub fn predict_pixel(mode: u8, left: u32, top: u32, top_left: u32, top_right: u32) -> u32 {
    match mode & 15 {
        0 => 0xFF00_0000,
        1 => left,
        2 => top,
        3 => top_right,
        4 => top_left,
        5 => average2(average2(left, top_right), top),
        6 => average2(left, top_left),
        7 => average2(left, top),
        8 => average2(top_left, top),
        9 => average2(top, top_right),
        10 => average2(average2(left, top_left), average2(top, top_right)),
        11 => select_predictor(left, top, top_left),
        12 => clamp_add_sub_full(left, top, top_left),
        13 => clamp_add_sub_half(average2(left, top), top_left),
        _ => 0xFF00_0000,
    }
}

/// SIMD128 Subtract-Green Transform: subtracts G from R and B in 4 ARGB pixels at a time.
/// In little-endian memory, ARGB u32 is [B, G, R, A].
/// Using `i8x16_swizzle` with mask `[1, 128, 1, 128, ...]` isolates G into R & B lanes while
/// setting G and A offsets to 0, then `i8x16_sub` / `i8x16_add` applies the transform branchlessly.
pub fn subtract_green_simd(pixels: &mut [u32]) {
    let n = pixels.len();
    let mut i = 0usize;
    unsafe {
        let mask = u8x16(1, 128, 1, 128, 5, 128, 5, 128, 9, 128, 9, 128, 13, 128, 13, 128);
        let ptr = pixels.as_mut_ptr() as *mut v128;
        while i + 4 <= n {
            let p = v128_load(ptr.add(i >> 2));
            let g_rb = i8x16_swizzle(p, mask);
            let out = i8x16_sub(p, g_rb);
            v128_store(ptr.add(i >> 2), out);
            i += 4;
        }
    }
    while i < n {
        let p = pixels[i];
        let g = (p >> 8) & 0xFF;
        let b = (p & 0xFF).wrapping_sub(g) & 0xFF;
        let r = ((p >> 16) & 0xFF).wrapping_sub(g) & 0xFF;
        pixels[i] = (p & 0xFF00_FF00) | (r << 16) | b;
        i += 1;
    }
}

pub fn add_green_simd(pixels: &mut [u32]) {
    let n = pixels.len();
    let mut i = 0usize;
    unsafe {
        let mask = u8x16(1, 128, 1, 128, 5, 128, 5, 128, 9, 128, 9, 128, 13, 128, 13, 128);
        let ptr = pixels.as_mut_ptr() as *mut v128;
        while i + 4 <= n {
            let p = v128_load(ptr.add(i >> 2));
            let g_rb = i8x16_swizzle(p, mask);
            let out = i8x16_add(p, g_rb);
            v128_store(ptr.add(i >> 2), out);
            i += 4;
        }
    }
    while i < n {
        let p = pixels[i];
        let g = (p >> 8) & 0xFF;
        let b = (p & 0xFF).wrapping_add(g) & 0xFF;
        let r = ((p >> 16) & 0xFF).wrapping_add(g) & 0xFF;
        pixels[i] = (p & 0xFF00_FF00) | (r << 16) | b;
        i += 1;
    }
}

#[inline]
fn color_transform_delta(t: i8, c: i8) -> i32 {
    ((t as i32) * (c as i32)) >> 5
}

#[derive(Clone, Copy)]
pub struct Multipliers {
    pub green_to_red: i8,
    pub green_to_blue: i8,
    pub red_to_blue: i8,
}

impl Multipliers {
    pub fn to_argb(self) -> u32 {
        let r = (self.green_to_red as u8) as u32;
        let g = (self.green_to_blue as u8) as u32;
        let b = (self.red_to_blue as u8) as u32;
        0xFF00_0000 | (b << 16) | (g << 8) | r
    }

    pub fn from_argb(argb: u32) -> Self {
        Self {
            green_to_red: (argb & 0xFF) as u8 as i8,
            green_to_blue: ((argb >> 8) & 0xFF) as u8 as i8,
            red_to_blue: ((argb >> 16) & 0xFF) as u8 as i8,
        }
    }
}

pub fn apply_cross_color_forward(
    pixels: &mut [u32],
    w: usize,
    h: usize,
    bits: usize,
) -> (usize, usize, Vec<u32>) {
    let bw = (w + (1 << bits) - 1) >> bits;
    let bh = (h + (1 << bits) - 1) >> bits;
    let mut grid = vec![0u32; bw * bh];

    for by in 0..bh {
        for bx in 0..bw {
            let y0 = by << bits;
            let x0 = bx << bits;
            let y1 = (y0 + (1 << bits)).min(h);
            let x1 = (x0 + (1 << bits)).min(w);

            // Estimate green->red, green->blue correlation in tile
            let mut sum_gg = 1i64;
            let mut sum_gr = 0i64;
            let mut sum_gb = 0i64;
            for y in y0..y1 {
                for x in x0..x1 {
                    let p = pixels[y * w + x];
                    let g = ((p >> 8) & 0xFF) as u8 as i8 as i64;
                    let r = ((p >> 16) & 0xFF) as u8 as i8 as i64;
                    let b = (p & 0xFF) as u8 as i8 as i64;
                    sum_gg += g * g;
                    sum_gr += g * r;
                    sum_gb += g * b;
                }
            }
            let g2r = ((sum_gr * 32) / sum_gg).clamp(-128, 127) as i8;
            let g2b = ((sum_gb * 32) / sum_gg).clamp(-128, 127) as i8;
            let mult = Multipliers {
                green_to_red: g2r,
                green_to_blue: g2b,
                red_to_blue: 8,
            };
            grid[by * bw + bx] = mult.to_argb();

            for y in y0..y1 {
                for x in x0..x1 {
                    let p = pixels[y * w + x];
                    let g = ((p >> 8) & 0xFF) as u8 as i8;
                    let r = ((p >> 16) & 0xFF) as u8 as i8;
                    let mut tmp_r = r as i32;
                    let mut tmp_b = (p & 0xFF) as u8 as i8 as i32;
                    tmp_r -= color_transform_delta(mult.green_to_red, g);
                    tmp_b -= color_transform_delta(mult.green_to_blue, g);
                    tmp_b -= color_transform_delta(mult.red_to_blue, r);
                    let nr = (tmp_r & 0xFF) as u32;
                    let nb = (tmp_b & 0xFF) as u32;
                    pixels[y * w + x] = (p & 0xFF00_FF00) | (nr << 16) | nb;
                }
            }
        }
    }
    (bw, bh, grid)
}

pub fn apply_cross_color_inverse(pixels: &mut [u32], w: usize, h: usize, bits: usize, grid: &[u32]) {
    let bw = (w + (1 << bits) - 1) >> bits;
    for y in 0..h {
        let by = y >> bits;
        for x in 0..w {
            let bx = x >> bits;
            let mult = Multipliers::from_argb(grid[by * bw + bx]);
            let p = pixels[y * w + x];
            let g = ((p >> 8) & 0xFF) as u8 as i8;
            let mut tmp_r = ((p >> 16) & 0xFF) as u8 as i8 as i32;
            let mut tmp_b = (p & 0xFF) as u8 as i8 as i32;
            tmp_r += color_transform_delta(mult.green_to_red, g);
            tmp_b += color_transform_delta(mult.green_to_blue, g);
            tmp_b += color_transform_delta(mult.red_to_blue, (tmp_r & 0xFF) as u8 as i8);
            let nr = (tmp_r & 0xFF) as u32;
            let nb = (tmp_b & 0xFF) as u32;
            pixels[y * w + x] = (p & 0xFF00_FF00) | (nr << 16) | nb;
        }
    }
}

pub fn apply_predictor_forward(
    pixels: &mut [u32],
    w: usize,
    h: usize,
    bits: usize,
) -> (usize, usize, Vec<u32>) {
    let bw = (w + (1 << bits) - 1) >> bits;
    let bh = (h + (1 << bits) - 1) >> bits;
    let mut modes = vec![0u32; bw * bh];
    let orig = pixels.to_vec();

    // Select minimum-SAD spatial predictor mode (0..13) per tile
    for by in 0..bh {
        for bx in 0..bw {
            let y0 = (by << bits).max(1);
            let x0 = (bx << bits).max(1);
            let y1 = ((by + 1) << bits).min(h);
            let x1 = ((bx + 1) << bits).min(w - 1);

            let mut best_mode = 1u8;
            let mut best_cost = u64::MAX;
            for mode in 0u8..14 {
                let mut sad = 0u64;
                for y in y0..y1 {
                    for x in x0..x1 {
                        let pred = predict_pixel(
                            mode,
                            orig[y * w + x - 1],
                            orig[(y - 1) * w + x],
                            orig[(y - 1) * w + x - 1],
                            orig[(y - 1) * w + x + 1],
                        );
                        let res = sub_pixels(orig[y * w + x], pred);
                        for shift in [0u32, 8, 16, 24] {
                            let d = ((res >> shift) & 0xFF) as u8 as i8 as i32;
                            sad += d.unsigned_abs() as u64;
                        }
                    }
                }
                if sad < best_cost {
                    best_cost = sad;
                    best_mode = mode;
                }
            }
            modes[by * bw + bx] = 0xFF00_0000 | ((best_mode as u32) << 8);
        }
    }

    // Compute exact residual pixels relative to `orig`
    pixels[0] = sub_pixels(orig[0], 0xFF00_0000);
    for x in 1..w {
        pixels[x] = sub_pixels(orig[x], orig[x - 1]);
    }
    for y in 1..h {
        pixels[y * w] = sub_pixels(orig[y * w], orig[(y - 1) * w]);
        let by = y >> bits;
        for x in 1..w {
            let bx = x >> bits;
            let mode = ((modes[by * bw + bx] >> 8) & 0xFF) as u8;
            let tr = if x + 1 < w { orig[(y - 1) * w + x + 1] } else { orig[(y - 1) * w + x] };
            let pred = predict_pixel(
                mode,
                orig[y * w + x - 1],
                orig[(y - 1) * w + x],
                orig[(y - 1) * w + x - 1],
                tr,
            );
            pixels[y * w + x] = sub_pixels(orig[y * w + x], pred);
        }
    }
    (bw, bh, modes)
}

pub fn apply_predictor_inverse(pixels: &mut [u32], w: usize, h: usize, bits: usize, modes: &[u32]) {
    let bw = (w + (1 << bits) - 1) >> bits;
    pixels[0] = add_pixels(pixels[0], 0xFF00_0000);
    for x in 1..w {
        pixels[x] = add_pixels(pixels[x], pixels[x - 1]);
    }
    for y in 1..h {
        pixels[y * w] = add_pixels(pixels[y * w], pixels[(y - 1) * w]);
        let by = y >> bits;
        for x in 1..w {
            let bx = x >> bits;
            let mode = ((modes[by * bw + bx] >> 8) & 0xFF) as u8;
            let tr = if x + 1 < w { pixels[(y - 1) * w + x + 1] } else { pixels[(y - 1) * w + x] };
            let pred = predict_pixel(
                mode,
                pixels[y * w + x - 1],
                pixels[(y - 1) * w + x],
                pixels[(y - 1) * w + x - 1],
                tr,
            );
            pixels[y * w + x] = add_pixels(pixels[y * w + x], pred);
        }
    }
}

/// Try building an <= 256-entry Color-Indexing palette transform.
pub fn try_build_palette(pixels: &[u32]) -> Option<(Vec<u32>, Vec<u32>)> {
    let mut palette: Vec<u32> = Vec::with_capacity(64);
    for &p in pixels {
        if !palette.contains(&p) {
            if palette.len() >= 256 {
                return None;
            }
            palette.push(p);
        }
    }
    palette.sort_unstable();
    let mut indexed = Vec::with_capacity(pixels.len());
    for &p in pixels {
        let idx = palette.binary_search(&p).ok()? as u32;
        indexed.push(0xFF00_0000 | (idx << 8));
    }
    // Store palette as delta-encoded ARGB values per VP8L spec
    let mut delta_pal = Vec::with_capacity(palette.len());
    let mut prev = 0u32;
    for &c in &palette {
        delta_pal.push(sub_pixels(c, prev));
        prev = c;
    }
    Some((delta_pal, indexed))
}

pub fn apply_palette_inverse(indexed: &[u32], delta_pal: &[u32]) -> Vec<u32> {
    let mut pal = Vec::with_capacity(delta_pal.len());
    let mut acc = 0u32;
    for &d in delta_pal {
        acc = add_pixels(acc, d);
        pal.push(acc);
    }
    let mut out = Vec::with_capacity(indexed.len());
    for &px in indexed {
        let idx = ((px >> 8) & 0xFF) as usize;
        out.push(*pal.get(idx).unwrap_or(&0));
    }
    out
}
