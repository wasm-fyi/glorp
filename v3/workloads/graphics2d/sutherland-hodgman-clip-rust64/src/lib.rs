#![no_std]

extern crate alloc;

mod alloc_bump;
mod clip;
mod geom;

use alloc_bump::reset_heap;
use clip::clip_polygon;
use core::panic::PanicInfo;
use geom::{bounding_box, perimeter, signed_area, ClipRect, Point2D};
use libm::{cos, fabs, sin};
use smallvec::SmallVec;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn hash_f64(h: &mut Xxh64, v: f64) {
    let q = libm::round(v * 1048576.0) as i64;
    h.update(&q.to_le_bytes());
}

fn verify_kat() -> bool {
    let rect = ClipRect::new(0.0, 0.0, 100.0, 100.0);

    // 1. Huge enclosing triangle covering the whole 100x100 viewport -> area = 10000
    let big_tri = [
        Point2D::new(-500.0, -500.0),
        Point2D::new(1500.0, -500.0),
        Point2D::new(50.0, 1500.0),
    ];
    let clipped1 = clip_polygon(&big_tri, rect);
    if clipped1.len() != 4 || fabs(fabs(signed_area(&clipped1)) - 10000.0) > 1e-3 {
        return false;
    }

    // 2. Diamond centered at (50, 50) with radius 70 clipped to [0,100]^2 -> octagon
    //    Unclipped diamond area = 2 * 70^2 = 9800.
    //    4 protruding corner triangles each have leg = 70 - 50 = 20 -> area = 0.5 * 40 * 20 = 400 each.
    //    Expected clipped area = 9800 - 4 * 400 = 8200.
    let diamond = [
        Point2D::new(50.0, -20.0),
        Point2D::new(120.0, 50.0),
        Point2D::new(50.0, 120.0),
        Point2D::new(-20.0, 50.0),
    ];
    let clipped2 = clip_polygon(&diamond, rect);
    if clipped2.len() != 8 || fabs(fabs(signed_area(&clipped2)) - 8200.0) > 1e-3 {
        return false;
    }
    for &p in &clipped2 {
        if !rect.contains_eps(p, 1e-9) {
            return false;
        }
    }

    // 3. Completely outside polygon -> empty
    let outside = [
        Point2D::new(120.0, 120.0),
        Point2D::new(200.0, 120.0),
        Point2D::new(160.0, 220.0),
    ];
    if !clip_polygon(&outside, rect).is_empty() {
        return false;
    }

    // 4. Concave U-shape spanning outside top edge -> verifies classic S-H degenerate bridge preserves exact area
    let u_shape = [
        Point2D::new(10.0, 10.0),
        Point2D::new(90.0, 10.0),
        Point2D::new(90.0, 120.0),
        Point2D::new(70.0, 120.0),
        Point2D::new(70.0, 40.0),
        Point2D::new(30.0, 40.0),
        Point2D::new(30.0, 120.0),
        Point2D::new(10.0, 120.0),
    ];
    let clipped4 = clip_polygon(&u_shape, rect);
    // Remaining inside [0,100]^2: bottom bar 80x30 (2400) + two arms 20x60 each (2400) = 4800
    if fabs(fabs(signed_area(&clipped4)) - 4800.0) > 1e-3 {
        return false;
    }

    true
}

fn build_polygon(idx: usize) -> SmallVec<[Point2D; 64]> {
    let mut pts: SmallVec<[Point2D; 64]> = SmallVec::new();
    let tau = core::f64::consts::TAU;
    match idx % 6 {
        0 => {
            // Rotated star polygon crossing multiple viewport edges
            let n = 18;
            let cx = 50.0 + ((idx as f64) * 3.7) - 20.0;
            let cy = 50.0 + sin(idx as f64) * 28.0;
            let phase = (idx as f64) * 0.27;
            for i in 0..n {
                let ang = phase + tau * (i as f64) / (n as f64);
                let r = if i % 2 == 0 { 95.0 } else { 26.0 };
                pts.push(Point2D::new(cx + r * cos(ang), cy + r * sin(ang)));
            }
        }
        1 => {
            // Concave sawtooth ribbon
            let n = 20;
            for i in 0..n {
                let x = -30.0 + 16.0 * (i as f64);
                let y = if i % 2 == 0 { -25.0 } else { 115.0 + 18.0 * sin(i as f64) };
                pts.push(Point2D::new(x, y));
            }
            for i in (0..n).rev() {
                let x = -30.0 + 16.0 * (i as f64);
                let y = if i % 2 == 0 { -60.0 } else { 70.0 };
                pts.push(Point2D::new(x, y));
            }
        }
        2 => {
            // High-vertex-count perturbed ellipse
            let n = 48;
            let cx = 42.0 + 20.0 * cos(idx as f64);
            let cy = 55.0 + 15.0 * sin(idx as f64);
            for i in 0..n {
                let ang = tau * (i as f64) / (n as f64);
                let rx = 82.0 + 14.0 * cos(4.0 * ang);
                let ry = 74.0 + 12.0 * sin(3.0 * ang);
                pts.push(Point2D::new(cx + rx * cos(ang), cy + ry * sin(ang)));
            }
        }
        3 => {
            // Diagonal sliver quad clipping across corner regions
            let off = ((idx * 13) % 70) as f64 - 20.0;
            pts.push(Point2D::new(-40.0 + off, -10.0));
            pts.push(Point2D::new(140.0 + off, 85.0));
            pts.push(Point2D::new(135.0 + off, 102.0));
            pts.push(Point2D::new(-45.0 + off, 7.0));
        }
        4 => {
            // Crescent moon (concave polygon)
            let n = 24;
            for i in 0..n {
                let ang = -1.2 + 2.4 * (i as f64) / ((n - 1) as f64);
                pts.push(Point2D::new(40.0 + 75.0 * cos(ang), 50.0 + 75.0 * sin(ang)));
            }
            for i in (0..n).rev() {
                let ang = -1.2 + 2.4 * (i as f64) / ((n - 1) as f64);
                pts.push(Point2D::new(62.0 + 52.0 * cos(ang), 50.0 + 52.0 * sin(ang)));
            }
        }
        _ => {
            // Spiral-like polygon shell
            let n = 36;
            for i in 0..n {
                let t = (i as f64) * 0.42;
                let r = 18.0 + 2.9 * (i as f64);
                pts.push(Point2D::new(50.0 + r * cos(t), 50.0 + r * sin(t)));
            }
        }
    }
    pts
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_kat() {
        return 0xDEAD_0001;
    }

    let viewports = [
        ClipRect::new(0.0, 0.0, 100.0, 100.0),
        ClipRect::new(15.0, 20.0, 85.0, 90.0),
        ClipRect::new(-10.0, 10.0, 75.0, 110.0),
        ClipRect::new(32.5, 12.5, 67.5, 87.5),
    ];

    let mut hasher = Xxh64::new(0xC11F_5074_E910_0002);

    for p_idx in 0..24usize {
        let poly = build_polygon(p_idx);
        for &vp in &viewports {
            let clipped = clip_polygon(&poly, vp);
            hasher.update(&(clipped.len() as u32).to_le_bytes());
            for &pt in &clipped {
                if !vp.contains_eps(pt, 1e-7) {
                    return 0xDEAD_0002;
                }
                hash_f64(&mut hasher, pt.x);
                hash_f64(&mut hasher, pt.y);
            }
            hash_f64(&mut hasher, signed_area(&clipped));
            hash_f64(&mut hasher, perimeter(&clipped));
            let (bx0, by0, bx1, by1) = bounding_box(&clipped);
            hash_f64(&mut hasher, bx0);
            hash_f64(&mut hasher, by0);
            hash_f64(&mut hasher, bx1);
            hash_f64(&mut hasher, by1);
        }
    }

    hasher.digest()
}
