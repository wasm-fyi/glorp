#![no_std]

mod alloc_bump;
mod stack;

use core::panic::PanicInfo;
use kurbo::{Affine, Point, Rect};
use xxhash_rust::xxh3::xxh3_64;

use crate::alloc_bump::reset_heap;
use crate::stack::{AffineStack, MAX_STACK_DEPTH};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_kats(stk: &mut AffineStack) -> bool {
    stk.reset();

    // KAT 1: 16-deep push/concat/inverse round-trip
    for level in 0..(MAX_STACK_DEPTH - 1) {
        if !stk.push() {
            return false;
        }
        stk.translate(3.5, -1.25);
        stk.rotate(0.15 * ((level % 5) as f64 + 1.0));
        stk.scale(1.05, 0.96);
        if (level & 1) == 1 {
            stk.skew(0.12, -0.05);
        }
    }
    if stk.push() {
        // Depth is already MAX_STACK_DEPTH (16), must reject overflow
        return false;
    }

    let local_p = Point::new(12.0, -7.5);
    let world_p = stk.map_point(local_p);
    let inv = match stk.try_inverse() {
        Some(m) => m,
        None => return false,
    };
    let roundtrip = inv * world_p;
    if (roundtrip.x - local_p.x).abs() > 1e-9 || (roundtrip.y - local_p.y).abs() > 1e-9 {
        return false;
    }

    while stk.depth() > 1 {
        if !stk.pop() {
            return false;
        }
    }
    if stk.pop() {
        return false;
    }

    // KAT 2: Singular matrix rejection
    stk.push();
    stk.scale(0.0, 2.5);
    if stk.try_inverse().is_some() {
        return false;
    }
    stk.pop();

    // KAT 3: 45-degree rotated unit square AABB has side length sqrt(2)
    stk.push();
    stk.rotate(core::f64::consts::FRAC_PI_4);
    let bbox = stk.map_aabb(Rect::new(0.0, 0.0, 1.0, 1.0));
    let expected_w = libm::sqrt(2.0);
    if (bbox.width() - expected_w).abs() > 1e-10 || (bbox.height() - expected_w).abs() > 1e-10 {
        return false;
    }
    stk.pop();

    // KAT 4: Skewed inverse hit test
    stk.push();
    stk.translate(100.0, 50.0);
    stk.skew(0.5, 0.0);
    stk.scale(2.0, 1.5);
    let rect = Rect::new(-10.0, -10.0, 10.0, 10.0);
    let probe_in = stk.map_point(Point::new(5.0, -4.0));
    let probe_out = stk.map_point(Point::new(11.0, 0.0));
    if stk.inverse_hit_rect(probe_in, rect).is_none() {
        return false;
    }
    if stk.inverse_hit_rect(probe_out, rect).is_some() {
        return false;
    }
    stk.pop();

    true
}

#[derive(Clone, Copy)]
struct WidgetLeaf {
    world_to_local: Affine,
    local_rect: Rect,
    is_circle: bool,
    radius: f64,
}

fn build_scene_leaves(stk: &mut AffineStack, leaves: &mut [WidgetLeaf; 48]) {
    stk.reset();
    let mut idx = 0usize;

    // 4 main panels x 3 sub-groups x 4 leaf widgets = 48 hierarchical nodes up to depth 10
    for panel in 0..4 {
        stk.push();
        let px = if (panel & 1) == 0 { 160.0 } else { 480.0 };
        let py = if panel < 2 { 140.0 } else { 360.0 };
        stk.translate(px, py);
        stk.rotate((panel as f64 - 1.5) * 0.22);
        stk.scale(1.0 + 0.08 * (panel as f64), 0.95 + 0.05 * (panel as f64));

        for grp in 0..3 {
            stk.push();
            stk.translate((grp as f64 - 1.0) * 65.0, ((grp & 1) as f64 - 0.5) * 40.0);
            stk.skew(0.14 * ((grp as f64) - 1.0), -0.06 * (grp as f64));
            stk.rotate(0.31 * (grp as f64));

            for leaf in 0..4 {
                stk.push();
                stk.translate(((leaf & 1) as f64 - 0.5) * 32.0, ((leaf >> 1) as f64 - 0.5) * 28.0);
                stk.rotate(0.18 * (leaf as f64));
                stk.scale(0.85 + 0.12 * (leaf as f64), 0.9 + 0.08 * (leaf as f64));

                let is_circle = ((panel + grp + leaf) & 1) == 1;
                let local_rect = Rect::new(-18.0, -14.0, 18.0, 14.0);
                leaves[idx] = WidgetLeaf {
                    world_to_local: stk.try_inverse().unwrap_or(Affine::IDENTITY),
                    local_rect,
                    is_circle,
                    radius: 15.0,
                };
                idx += 1;
                stk.pop();
            }
            stk.pop();
        }
        stk.pop();
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut stk = AffineStack::new();
    if !verify_kats(&mut stk) {
        return 0xDEAD_0001;
    }

    let mut digest_bytes = [0u8; 48 * 32 + 64];
    let mut off = 0usize;

    let mut push_u64 = |v: u64| {
        if off + 8 <= digest_bytes.len() {
            digest_bytes[off..off + 8].copy_from_slice(&v.to_le_bytes());
            off += 8;
        }
    };

    // Exercise transform stack AABB mapping across 48 hierarchical widget transforms
    let mut leaves = [WidgetLeaf {
        world_to_local: Affine::IDENTITY,
        local_rect: Rect::ZERO,
        is_circle: false,
        radius: 0.0,
    }; 48];
    build_scene_leaves(&mut stk, &mut leaves);

    // Compute stack-based bounding boxes and determinants across nested scene hierarchy
    stk.reset();
    for panel in 0..4 {
        stk.push();
        let px = if (panel & 1) == 0 { 160.0 } else { 480.0 };
        let py = if panel < 2 { 140.0 } else { 360.0 };
        stk.translate(px, py);
        stk.rotate((panel as f64 - 1.5) * 0.22);
        stk.scale(1.0 + 0.08 * (panel as f64), 0.95 + 0.05 * (panel as f64));

        for grp in 0..3 {
            stk.push();
            stk.translate((grp as f64 - 1.0) * 65.0, ((grp & 1) as f64 - 0.5) * 40.0);
            stk.skew(0.14 * ((grp as f64) - 1.0), -0.06 * (grp as f64));
            stk.rotate(0.31 * (grp as f64));

            for leaf in 0..4 {
                stk.push();
                stk.translate(((leaf & 1) as f64 - 0.5) * 32.0, ((leaf >> 1) as f64 - 0.5) * 28.0);
                stk.rotate(0.18 * (leaf as f64));
                stk.scale(0.85 + 0.12 * (leaf as f64), 0.9 + 0.08 * (leaf as f64));

                let bbox = stk.map_aabb(Rect::new(-18.0, -14.0, 18.0, 14.0));
                let det = stk.determinant();
                push_u64((bbox.x0 * 1e4) as i64 as u64);
                push_u64((bbox.y0 * 1e4) as i64 as u64);
                push_u64((bbox.width() * 1e4) as i64 as u64);
                push_u64((det * 1e6) as i64 as u64);

                stk.pop();
            }
            stk.pop();
        }
        stk.pop();
    }

    // Run 64x64 = 4096 world-space hit-test queries against the 48 inverted leaf transforms
    let mut hit_count = 0u64;
    let mut hit_hash = 14695981039346656037u64;
    for gy in 0..64 {
        let wy = (gy as f64) * 8.0 + 4.0;
        for gx in 0..64 {
            let wx = (gx as f64) * 10.0 + 5.0;
            let wp = Point::new(wx, wy);
            for (li, leaf) in leaves.iter().enumerate() {
                let lp = leaf.world_to_local * wp;
                let hit = if leaf.is_circle {
                    lp.x * lp.x + lp.y * lp.y <= leaf.radius * leaf.radius
                } else {
                    leaf.local_rect.contains(lp)
                };
                if hit {
                    hit_count += 1;
                    hit_hash ^= ((li as u64) << 32) ^ ((gx as u64) << 16) ^ (gy as u64);
                    hit_hash = hit_hash.wrapping_mul(1099511628211);
                }
            }
        }
    }

    push_u64(hit_count);
    push_u64(hit_hash);
    xxh3_64(&digest_bytes[..off])
}
