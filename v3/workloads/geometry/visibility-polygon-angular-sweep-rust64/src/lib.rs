#![no_std]

extern crate alloc;

mod alloc_bump;
mod sweep;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::sweep::{compute_visibility_polygon, polygon_area, verify_star_shaped_ccw, Segment, Vec2};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn push_box(segs: &mut Vec<Segment>, cx: f64, cy: f64, hw: f64, hh: f64, angle_idx: u32) {
    // Use exact rational rotation (cos, sin) from 16-entry lookup to keep coordinates crisp
    const TRIG: [(f64, f64); 8] = [
        (1.0, 0.0),
        (0.9238795325112867, 0.3826834323650898),
        (0.7071067811865476, 0.7071067811865475),
        (0.3826834323650898, 0.9238795325112867),
        (0.0, 1.0),
        (-0.3826834323650898, 0.9238795323650898),
        (-0.7071067811865475, 0.7071067811865476),
        (-0.9238795325112867, 0.3826834323650898),
    ];
    let (c, s) = TRIG[(angle_idx as usize) & 7];
    let local = [
        Vec2::new(-hw, -hh),
        Vec2::new(hw, -hh),
        Vec2::new(hw, hh),
        Vec2::new(-hw, hh),
    ];
    let mut world = [Vec2::new(0.0, 0.0); 4];
    for i in 0..4 {
        world[i] = Vec2::new(
            cx + local[i].x * c - local[i].y * s,
            cy + local[i].x * s + local[i].y * c,
        );
    }
    for i in 0..4 {
        segs.push(Segment {
            a: world[i],
            b: world[(i + 1) & 3],
        });
    }
}

fn push_room_boundary(segs: &mut Vec<Segment>, half_extent: f64) {
    let corners = [
        Vec2::new(-half_extent, -half_extent),
        Vec2::new(half_extent, -half_extent),
        Vec2::new(half_extent, half_extent),
        Vec2::new(-half_extent, half_extent),
    ];
    for i in 0..4 {
        segs.push(Segment {
            a: corners[i],
            b: corners[(i + 1) & 3],
        });
    }
}

fn verify_kats() -> bool {
    // KAT 1: Empty room [-10, 10]^2 -> area = 400
    let mut segs = Vec::new();
    push_room_boundary(&mut segs, 10.0);
    let p1 = compute_visibility_polygon(Vec2::new(0.0, 0.0), &segs);
    if p1.len() != 4 || (polygon_area(&p1) - 400.0).abs() > 1e-6 {
        return false;
    }

    // KAT 2: Room [-10, 10]^2 + central pillar [2, 4] x [-1, 1] -> visible area = 352
    push_box(&mut segs, 3.0, 0.0, 1.0, 1.0, 0);
    let p2 = compute_visibility_polygon(Vec2::new(0.0, 0.0), &segs);
    if !verify_star_shaped_ccw(Vec2::new(0.0, 0.0), &p2) {
        return false;
    }
    if (polygon_area(&p2) - 352.0).abs() > 1e-6 {
        return false;
    }

    // KAT 3: Non-convex L-shaped obstacle inside room
    let mut l_segs = Vec::new();
    push_room_boundary(&mut l_segs, 12.0);
    let l_pts = [
        Vec2::new(-4.0, 2.0),
        Vec2::new(2.0, 2.0),
        Vec2::new(2.0, 4.0),
        Vec2::new(-2.0, 4.0),
        Vec2::new(-2.0, 8.0),
        Vec2::new(-4.0, 8.0),
    ];
    for i in 0..l_pts.len() {
        l_segs.push(Segment {
            a: l_pts[i],
            b: l_pts[(i + 1) % l_pts.len()],
        });
    }
    let p3 = compute_visibility_polygon(Vec2::new(0.0, 0.0), &l_segs);
    if !verify_star_shaped_ccw(Vec2::new(0.0, 0.0), &p3) || polygon_area(&p3) <= 100.0 {
        return false;
    }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_kats() {
        return 0xDEAD_0001;
    }

    let mut rng = ChaCha8Rng::seed_from_u64(0x2026_1218_7788_99AA);
    let mut digest_buf: Vec<u8> = Vec::with_capacity(4096);

    // Build 32 disjoint grid-slotted obstacle scenes and sweep from 4 vantage points each (128 sweeps)
    for scene in 0..32u32 {
        let mut segs = Vec::with_capacity(160);
        push_room_boundary(&mut segs, 64.0);

        // Place obstacles in an 8x8 grid of cells (cell size 14, centered in [-56, 56]),
        // leaving corridor gaps so obstacles never overlap and vantage points stay clear.
        for gy in 0..8 {
            for gx in 0..8 {
                // Keep 4 vantage cells empty
                if (gx == 2 || gx == 5) && (gy == 2 || gy == 5) {
                    continue;
                }
                let r = rng.next_u32();
                if (r & 3) == 0 && (scene + gx + gy) % 3 != 0 {
                    continue;
                }
                let cx = -49.0 + (gx as f64) * 14.0 + ((r % 5) as f64 - 2.0) * 0.6;
                let cy = -49.0 + (gy as f64) * 14.0 + (((r >> 4) % 5) as f64 - 2.0) * 0.6;
                let hw = 1.5 + (((r >> 8) % 10) as f64) * 0.25;
                let hh = 1.5 + (((r >> 12) % 10) as f64) * 0.25;
                push_box(&mut segs, cx, cy, hw, hh, (r >> 16) + scene);
            }
        }

        let vantages = [
            Vec2::new(-49.0 + 2.0 * 14.0, -49.0 + 2.0 * 14.0),
            Vec2::new(-49.0 + 5.0 * 14.0, -49.0 + 2.0 * 14.0),
            Vec2::new(-49.0 + 2.0 * 14.0, -49.0 + 5.0 * 14.0),
            Vec2::new(-49.0 + 5.0 * 14.0, -49.0 + 5.0 * 14.0),
        ];

        for vp in vantages {
            let poly = compute_visibility_polygon(vp, &segs);
            if !verify_star_shaped_ccw(vp, &poly) {
                return 0xDEAD_0002;
            }
            let area = polygon_area(&poly);
            digest_buf.extend_from_slice(&(poly.len() as u32).to_le_bytes());
            digest_buf.extend_from_slice(&((area * 1e4) as i64).to_le_bytes());
            for v in &poly {
                digest_buf.extend_from_slice(&((v.x * 1e4) as i64).to_le_bytes());
                digest_buf.extend_from_slice(&((v.y * 1e4) as i64).to_le_bytes());
            }
        }
    }

    xxh3_64(&digest_buf)
}
