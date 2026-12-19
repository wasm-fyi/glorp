mod arrangement;
mod exact_geom;
mod kdtree_split;

use arrangement::compute_boolean_arrangement;
use exact_geom::{segments_cross_interior, IPoint, InputSegment};
use kdtree_split::{snap_round_segments, SnappedSegment};
use xxhash_rust::xxh64::xxh64;

fn push_polygon(out: &mut Vec<InputSegment>, pts: &[IPoint], poly_id: u8) {
    let n = pts.len();
    for i in 0..n {
        let a = pts[i];
        let b = pts[(i + 1) % n];
        if a != b {
            out.push(InputSegment {
                a,
                b,
                poly_id,
                dir: 1,
            });
        }
    }
}

fn verify_zero_crossings(snapped: &[SnappedSegment]) -> bool {
    let n = snapped.len();
    for i in 0..n {
        for j in (i + 1)..n {
            if segments_cross_interior(snapped[i].a, snapped[i].b, snapped[j].a, snapped[j].b) {
                return false;
            }
        }
    }
    true
}

fn verify_kat() -> bool {
    // 1. Overlapping squares [0, 100]^2 and [50, 150]^2 -> Union=17500, Inter=2500, Diff=7500, XOR=15000
    let mut segs = Vec::new();
    push_polygon(
        &mut segs,
        &[
            IPoint::new(0, 0),
            IPoint::new(100, 0),
            IPoint::new(100, 100),
            IPoint::new(0, 100),
        ],
        0,
    );
    push_polygon(
        &mut segs,
        &[
            IPoint::new(50, 50),
            IPoint::new(150, 50),
            IPoint::new(150, 150),
            IPoint::new(50, 150),
        ],
        1,
    );
    let (snapped, _) = snap_round_segments(&segs);
    if !verify_zero_crossings(&snapped) {
        return false;
    }
    let m = compute_boolean_arrangement(&snapped);
    m.area_a == 20000
        && m.area_b == 20000
        && m.union_area == 35000
        && m.inter_area == 5000
        && m.diff_area == 15000
        && m.xor_area == 30000
}

fn make_star_polygon(cx: f64, cy: f64, r_outer: f64, r_inner: f64, points: usize, rot: f64) -> Vec<IPoint> {
    let mut out = Vec::with_capacity(points * 2);
    for i in 0..(points * 2) {
        let ang = rot + (i as f64) * core::f64::consts::PI / (points as f64);
        let r = if i % 2 == 0 { r_outer } else { r_inner };
        let x = (cx + r * ang.cos()).round() as i64;
        let y = (cy + r * ang.sin()).round() as i64;
        out.push(IPoint::new(x, y));
    }
    out
}

fn make_gear_polygon(cx: f64, cy: f64, r_base: f64, tooth_h: f64, teeth: usize, rot: f64) -> Vec<IPoint> {
    let mut out = Vec::with_capacity(teeth * 4);
    for i in 0..teeth {
        let a0 = rot + (i as f64) * 2.0 * core::f64::consts::PI / (teeth as f64);
        let step = 2.0 * core::f64::consts::PI / (teeth as f64);
        let angles = [a0, a0 + step * 0.22, a0 + step * 0.45, a0 + step * 0.72];
        let radii = [r_base, r_base + tooth_h, r_base + tooth_h, r_base];
        for k in 0..4 {
            let x = (cx + radii[k] * angles[k].cos()).round() as i64;
            let y = (cy + radii[k] * angles[k].sin()).round() as i64;
            out.push(IPoint::new(x, y));
        }
    }
    out
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_kat() {
        return 0;
    }

    let mut hash = 0x534E41505F524E44u64;

    // Case 1: Two rotated non-axis-aligned overlapping star polygons (7-point vs 9-point)
    {
        let mut segs = Vec::new();
        let star_a = make_star_polygon(512.0, 512.0, 420.0, 190.0, 7, 0.17);
        let star_b = make_star_polygon(568.0, 488.0, 400.0, 175.0, 9, 0.43);
        push_polygon(&mut segs, &star_a, 0);
        push_polygon(&mut segs, &star_b, 1);

        let (snapped, hot_cnt) = snap_round_segments(&segs);
        if !verify_zero_crossings(&snapped) {
            return 0;
        }
        let m = compute_boolean_arrangement(&snapped);
        if m.union_area + m.inter_area != m.area_a + m.area_b {
            return 0;
        }
        if m.diff_area + m.inter_area != m.area_a {
            return 0;
        }

        let mut raw = Vec::with_capacity(snapped.len() * 32);
        for s in &snapped {
            raw.extend_from_slice(&s.a.x.to_le_bytes());
            raw.extend_from_slice(&s.a.y.to_le_bytes());
            raw.extend_from_slice(&s.b.x.to_le_bytes());
            raw.extend_from_slice(&s.b.y.to_le_bytes());
        }
        hash = xxh64(&raw, hash ^ (hot_cnt as u64));
        hash ^= (m.union_area as u64).wrapping_mul(0x9e3779b97f4a7c15);
        hash ^= (m.inter_area as u64).rotate_left(13);
        hash ^= (m.diff_area as u64).rotate_left(29);
        hash ^= (m.xor_area as u64).rotate_left(41);
        hash ^= (m.num_faces as u64) ^ ((m.num_vertices as u64) << 16) ^ ((m.num_half_edges as u64) << 32);
    }

    // Case 2: 12-tooth gear wheel vs 8-point rosette + near-coincident edges
    {
        let mut segs = Vec::new();
        let gear = make_gear_polygon(600.0, 600.0, 360.0, 85.0, 12, 0.08);
        let rosette = make_star_polygon(645.0, 570.0, 440.0, 220.0, 8, 0.25);
        push_polygon(&mut segs, &gear, 0);
        push_polygon(&mut segs, &rosette, 1);

        let (snapped, hot_cnt) = snap_round_segments(&segs);
        if !verify_zero_crossings(&snapped) {
            return 0;
        }
        let m = compute_boolean_arrangement(&snapped);
        if m.union_area + m.inter_area != m.area_a + m.area_b {
            return 0;
        }

        hash ^= (hot_cnt as u64).wrapping_mul(0xbf58476d1ce4e5b9);
        hash ^= (m.union_area as u64).rotate_left(7);
        hash ^= (m.inter_area as u64).rotate_left(23);
        hash ^= (m.num_faces as u64).wrapping_mul(0x94d049bb133111eb);
    }

    hash
}
