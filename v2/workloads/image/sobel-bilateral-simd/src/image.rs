use core::arch::wasm32::*;

pub const WIDTH: usize = 64;
pub const HEIGHT: usize = 64;
pub const PIXELS: usize = WIDTH * HEIGHT;

#[repr(C, align(16))]
#[derive(Copy, Clone)]
pub struct RgbaF32 {
    pub c: [f32; 4],
}

impl RgbaF32 {
    pub const ZERO: Self = Self { c: [0.0; 4] };
}

/// Deterministic fast polynomial wave in [-1, 1] without transcendental functions
/// to guarantee bit-exact IEEE-754 reproducibility across V8 and Wasmtime.
#[inline(always)]
fn tri_wave(t: f32) -> f32 {
    let f = t - (t as i32 as f32);
    let u = if f < 0.0 { f + 1.0 } else { f };
    let w = if u < 0.5 { 4.0 * u - 1.0 } else { 3.0 - 4.0 * u };
    // Cubic smoothstep shaping for smooth procedural gradients
    w * (1.5 - 0.5 * w * w)
}

#[inline(always)]
fn hash2d(x: u32, y: u32) -> f32 {
    let mut h = x.wrapping_mul(374761393).wrapping_add(y.wrapping_mul(668265263));
    h = (h ^ (h >> 13)).wrapping_mul(1274126177);
    h ^= h >> 16;
    ((h & 0xFFFF) as f32) * (1.0 / 65535.0)
}

/// Synthesize a rich procedural HDR RGBA texture with geometric edges, rings,
/// checkerboard harmonics, and fine deterministic grain.
pub fn synthesize_texture(buf: &mut [RgbaF32; PIXELS]) {
    let inv_w = 1.0 / (WIDTH as f32);
    let inv_h = 1.0 / (HEIGHT as f32);

    for y in 0..HEIGHT {
        let fy = (y as f32) * inv_h;
        let dy = fy - 0.5;
        for x in 0..WIDTH {
            let fx = (x as f32) * inv_w;
            let dx = fx - 0.5;

            let r2 = dx * dx + dy * dy;
            let ring = tri_wave(r2 * 14.0 + 0.15);
            let wave_x = tri_wave(fx * 5.0 + fy * 2.0);
            let wave_y = tri_wave(fy * 6.0 - fx * 3.0);

            // Sharp synthetic geometry (disc + box) to produce strong Sobel edges
            let disc = if r2 < 0.095 { 1.35 } else { 0.0 };
            let box_mask = if x >= 12 && x <= 30 && y >= 14 && y <= 34 {
                0.95
            } else {
                0.0
            };
            let diag_stripe = if ((x + y) & 7) < 3 { 0.45 } else { 0.0 };
            let grain = (hash2d(x as u32, y as u32) - 0.5) * 0.25;

            let r = 0.55 + 0.45 * ring + 0.55 * disc + 0.30 * wave_x + grain;
            let g = 0.50 + 0.40 * wave_y + 0.65 * box_mask + 0.25 * diag_stripe - 0.5 * grain;
            let b = 0.60 + 0.50 * (wave_x * wave_y) + 0.40 * (disc - box_mask * 0.5) + grain;
            let a = 1.0;

            let v = f32x4(r, g, b, a);
            let clamped = f32x4_max(v, f32x4_splat(0.0));
            unsafe {
                v128_store(buf.as_mut_ptr().add(y * WIDTH + x) as *mut v128, clamped);
            }
        }
    }
}

pub fn fnv1a_rgba8(bytes: &[u8]) -> u32 {
    let mut h: u32 = 2166136261;
    for &b in bytes {
        h ^= b as u32;
        h = h.wrapping_mul(16777619);
    }
    h
}
