#![no_std]
extern crate alloc;

mod arena;
mod raster;
mod scene;

use core::panic::PanicInfo;
use kurbo::{Affine, BezPath, Rect, Shape};
use raster::{AnalyticRasterizer, FillRule, HEIGHT, WIDTH};
use scene::{make_bezier_ribbon, make_cubic_rosette, make_rounded_frame, make_star_path};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline(always)]
fn fnv1a64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    arena::reset_arena();

    let mut rast = AnalyticRasterizer::new();

    // 1. Exact analytical invariant check: axis-aligned 64x64 rectangle on black background
    rast.clear(0xFF00_0000);
    let mut rect_path = BezPath::new();
    for el in Rect::new(32.0, 32.0, 96.0, 96.0).path_elements(0.1) {
        rect_path.push(el);
    }
    rast.rasterize_path(&rect_path, 0xFFFF_FFFF, FillRule::NonZero);

    let mut solid_sum = 0u64;
    for y in 32..96 {
        for x in 32..96 {
            let px = rast.fb[y * WIDTH + x];
            solid_sum += (px & 0xFF) as u64;
        }
    }
    if solid_sum != 64 * 64 * 255 {
        return 0xBADB_2D01;
    }

    // 2. Render rich multi-layer 2D vector scene
    rast.clear(0xFF14_1824);

    // Layer A: Rounded hollow frame (EvenOdd)
    let frame = make_rounded_frame(16.0, 16.0, 240.0, 240.0, 24.0);
    rast.rasterize_path(&frame, 0xD038_5898, FillRule::EvenOdd);

    // Layer B: Cubic Bezier rosette (EvenOdd)
    let rosette = make_cubic_rosette(128.0, 128.0, 92.0, 7);
    rast.rasterize_path(&rosette, 0xB8F0_7830, FillRule::EvenOdd);

    // Layer C: Overlapping rotated stars (NonZero & EvenOdd)
    for k in 0..4 {
        let ang = (k as f64) * 0.39;
        let star = make_star_path(128.0, 128.0, 88.0 - (k as f64) * 14.0, 38.0 - (k as f64) * 5.0, 9, ang);
        let col = match k {
            0 => 0x9020_C8B0,
            1 => 0xA0E8_3870,
            2 => 0xB0F8_C828,
            _ => 0xC050_A8FF,
        };
        let rule = if k % 2 == 0 { FillRule::EvenOdd } else { FillRule::NonZero };
        rast.rasterize_path(&star, col, rule);
    }

    // Layer D: Self-intersecting cubic Bezier ribbons
    for i in 0..3 {
        let ribbon = make_bezier_ribbon(72.0 + (i as f64) * 56.0, 132.0 - (i as f64) * 10.0, 48.0);
        let rot = Affine::translate((128.0, 128.0))
            * Affine::rotate((i as f64) * 0.55)
            * Affine::translate((-128.0, -128.0));
        rast.rasterize_path(&(rot * ribbon), 0x88FF_FF90, FillRule::EvenOdd);
    }

    // Hash framebuffer pixels & channel histogram
    let mut hash = 14695981039346656037u64;
    let mut r_sum = 0u64;
    let mut g_sum = 0u64;
    let mut b_sum = 0u64;
    for i in 0..(WIDTH * HEIGHT) {
        let px = rast.fb[i];
        r_sum += (px & 0xFF) as u64;
        g_sum += ((px >> 8) & 0xFF) as u64;
        b_sum += ((px >> 16) & 0xFF) as u64;
        if (i & 3) == 0 {
            hash = fnv1a64(hash, px as u64);
        }
    }
    hash = fnv1a64(hash, r_sum);
    hash = fnv1a64(hash, g_sum);
    hash = fnv1a64(hash, b_sum);
    hash
}
