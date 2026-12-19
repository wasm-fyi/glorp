use core::arch::wasm32::*;
use glam::{Mat2, Vec2};
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

const GRID_W: usize = 96;
const GRID_H: usize = 96;

#[inline(always)]
fn sd_box(p: Vec2, center: Vec2, half: Vec2, cos_a: f32, sin_a: f32) -> f32 {
    let d = p - center;
    let rx = d.x * cos_a + d.y * sin_a;
    let ry = -d.x * sin_a + d.y * cos_a;
    let qx = rx.abs() - half.x;
    let qy = ry.abs() - half.y;
    let out = Vec2::new(qx.max(0.0), qy.max(0.0)).length();
    let ins = qx.max(qy).min(0.0);
    out + ins
}

#[inline(always)]
fn sd_circle(p: Vec2, c: Vec2, r: f32) -> f32 {
    (p - c).length() - r
}

#[inline(always)]
fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = (k - (a - b).abs()).max(0.0) / k;
    a.min(b) - h * h * k * 0.25
}

#[inline]
fn eval_sdf(p: Vec2, phase: f32) -> f32 {
    // Rotated bastion rectangle (sharp corners)
    let b1 = sd_box(p, Vec2::new(34.0, 36.0), Vec2::new(16.0, 11.0), 0.92388, 0.38268);
    // Secondary axis-aligned hall
    let b2 = sd_box(p, Vec2::new(60.0, 58.0), Vec2::new(18.0, 12.0), 1.0, 0.0);
    // Smooth organic cave corridor + moat
    let c1 = sd_circle(p, Vec2::new(48.0 + phase * 2.0, 44.0), 13.5);
    let c2 = sd_circle(p, Vec2::new(28.0, 64.0 - phase), 11.0);
    // Carve interior courtyard & diamond cutout
    let carve_box = sd_box(p, Vec2::new(58.0, 57.0), Vec2::new(7.5, 6.5), 0.7071, 0.7071);
    let carve_circ = sd_circle(p, Vec2::new(34.0, 36.0), 5.5);

    let union_all = smin(b1.min(b2), c1.min(c2), 3.0);
    let carved = union_all.max(-carve_box).max(-carve_circ);
    // Keep boundary outside margin
    let border = sd_box(p, Vec2::new(47.5, 47.5), Vec2::new(44.0, 44.0), 1.0, 0.0);
    carved.max(border)
}

#[inline]
fn sdf_gradient(p: Vec2, phase: f32) -> Vec2 {
    let eps = 0.05;
    let dx = eval_sdf(p + Vec2::new(eps, 0.0), phase) - eval_sdf(p - Vec2::new(eps, 0.0), phase);
    let dy = eval_sdf(p + Vec2::new(0.0, eps), phase) - eval_sdf(p - Vec2::new(0.0, eps), phase);
    let g = Vec2::new(dx, dy);
    let l = g.length();
    if l > 1e-6 { g / l } else { Vec2::new(1.0, 0.0) }
}

/// Vectorized relaxed-SIMD contour energy & cell-gradient batch pass over the SDF grid
#[target_feature(enable = "simd128,relaxed-simd")]
unsafe fn simd_field_energy(field: &[f32]) -> f32 {
    let v_scale = f32x4_splat(0.25);
    let v_clamp_lo = f32x4_splat(-4.0);
    let v_clamp_hi = f32x4_splat(4.0);
    let mut v_acc = f32x4_splat(0.0);

    let chunks = field.len() / 4;
    for i in 0..chunks {
        let v = v128_load(field.as_ptr().add(i * 4) as *const v128);
        let c = f32x4_relaxed_min(f32x4_relaxed_max(v, v_clamp_lo), v_clamp_hi);
        v_acc = f32x4_relaxed_madd(c, f32x4_mul(c, v_scale), v_acc);
    }

    f32x4_extract_lane::<0>(v_acc)
        + f32x4_extract_lane::<1>(v_acc)
        + f32x4_extract_lane::<2>(v_acc)
        + f32x4_extract_lane::<3>(v_acc)
}

#[inline(always)]
fn edge_lerp(p0: Vec2, p1: Vec2, v0: f32, v1: f32) -> Vec2 {
    let denom = v0 - v1;
    let t = if denom.abs() < 1e-7 { 0.5 } else { (v0 / denom).clamp(0.0, 1.0) };
    p0.lerp(p1, t)
}

struct ContourStats {
    ms_segments: usize,
    ms_perimeter: f32,
    ms_signed_area: f32,
    dc_vertices: usize,
    dc_segments: usize,
    dc_perimeter: f32,
    dc_sharp_corners: usize,
    geom_digest: u64,
}

fn extract_marching_squares_and_dc(field: &[f32], phase: f32) -> ContourStats {
    let mut ms_segs: Vec<(Vec2, Vec2)> = Vec::with_capacity(1024);
    let mut dc_verts: Vec<Option<Vec2>> = vec![None; (GRID_W - 1) * (GRID_H - 1)];
    let mut dc_sharp = 0usize;

    for y in 0..(GRID_H - 1) {
        for x in 0..(GRID_W - 1) {
            let v00 = field[y * GRID_W + x];
            let v10 = field[y * GRID_W + (x + 1)];
            let v11 = field[(y + 1) * GRID_W + (x + 1)];
            let v01 = field[(y + 1) * GRID_W + x];

            let mut mask = 0u8;
            if v00 < 0.0 { mask |= 1; }
            if v10 < 0.0 { mask |= 2; }
            if v11 < 0.0 { mask |= 4; }
            if v01 < 0.0 { mask |= 8; }

            if mask == 0 || mask == 15 {
                continue;
            }

            let p00 = Vec2::new(x as f32, y as f32);
            let p10 = Vec2::new((x + 1) as f32, y as f32);
            let p11 = Vec2::new((x + 1) as f32, (y + 1) as f32);
            let p01 = Vec2::new(x as f32, (y + 1) as f32);

            // Edge crossings: 0=bottom(p00-p10), 1=right(p10-p11), 2=top(p01-p11), 3=left(p00-p01)
            let e0 = edge_lerp(p00, p10, v00, v10);
            let e1 = edge_lerp(p10, p11, v10, v11);
            let e2 = edge_lerp(p01, p11, v01, v11);
            let e3 = edge_lerp(p00, p01, v00, v01);

            // Marching Squares lookup with asymptotic decider on saddle cases 5 & 10
            let center_val = 0.25 * (v00 + v10 + v11 + v01);
            match mask {
                1 | 14 => ms_segs.push((e3, e0)),
                2 | 13 => ms_segs.push((e0, e1)),
                3 | 12 => ms_segs.push((e3, e1)),
                4 | 11 => ms_segs.push((e1, e2)),
                6 | 9  => ms_segs.push((e0, e2)),
                7 | 8  => ms_segs.push((e2, e3)),
                5 => {
                    if center_val < 0.0 {
                        ms_segs.push((e3, e2));
                        ms_segs.push((e0, e1));
                    } else {
                        ms_segs.push((e3, e0));
                        ms_segs.push((e1, e2));
                    }
                }
                10 => {
                    if center_val < 0.0 {
                        ms_segs.push((e3, e0));
                        ms_segs.push((e1, e2));
                    } else {
                        ms_segs.push((e3, e2));
                        ms_segs.push((e0, e1));
                    }
                }
                _ => {}
            }

            // Dual Contouring QEF vertex placement inside cell [x, x+1] x [y, y+1]
            let mut hermite: SmallVec<[(Vec2, Vec2); 4]> = SmallVec::new();
            if (v00 < 0.0) != (v10 < 0.0) { hermite.push((e0, sdf_gradient(e0, phase))); }
            if (v10 < 0.0) != (v11 < 0.0) { hermite.push((e1, sdf_gradient(e1, phase))); }
            if (v01 < 0.0) != (v11 < 0.0) { hermite.push((e2, sdf_gradient(e2, phase))); }
            if (v00 < 0.0) != (v01 < 0.0) { hermite.push((e3, sdf_gradient(e3, phase))); }

            let mut mass_point = Vec2::ZERO;
            for &(pt, _) in &hermite {
                mass_point += pt;
            }
            mass_point /= hermite.len() as f32;

            // Solve regularized 2x2 QEF: (A^T A + lambda I) dx = A^T b around mass_point
            let mut a00 = 0.05f32;
            let mut a01 = 0.0f32;
            let mut a11 = 0.05f32;
            let mut rhs = Vec2::ZERO;
            for &(pt, n) in &hermite {
                a00 += n.x * n.x;
                a01 += n.x * n.y;
                a11 += n.y * n.y;
                let d = n.dot(pt - mass_point);
                rhs += n * d;
            }

            let mat = Mat2::from_cols(Vec2::new(a00, a01), Vec2::new(a01, a11));
            let det = mat.determinant();
            let qef_pos = if det.abs() > 1e-4 {
                mass_point + mat.inverse() * rhs
            } else {
                mass_point
            };

            // Detect sharp feature (high condition / wide normal angle)
            if hermite.len() >= 2 {
                let d = hermite[0].1.dot(hermite[1].1);
                if d < 0.35 {
                    dc_sharp += 1;
                }
            }

            let clamped = Vec2::new(
                qef_pos.x.clamp(x as f32 + 0.02, (x + 1) as f32 - 0.02),
                qef_pos.y.clamp(y as f32 + 0.02, (y + 1) as f32 - 0.02),
            );
            dc_verts[y * (GRID_W - 1) + x] = Some(clamped);
        }
    }

    let mut ms_perim = 0.0f32;
    let mut ms_area2 = 0.0f32;
    for &(a, b) in &ms_segs {
        ms_perim += (b - a).length();
        ms_area2 += a.x * b.y - a.y * b.x;
    }

    // Connect Dual Contouring edges across interior sign-changing grid edges
    let mut dc_segs: Vec<(Vec2, Vec2)> = Vec::with_capacity(1024);
    for y in 1..(GRID_H - 1) {
        for x in 0..(GRID_W - 1) {
            let v0 = field[y * GRID_W + x];
            let v1 = field[y * GRID_W + (x + 1)];
            if (v0 < 0.0) != (v1 < 0.0) {
                if let (Some(a), Some(b)) = (
                    dc_verts[(y - 1) * (GRID_W - 1) + x],
                    dc_verts[y * (GRID_W - 1) + x],
                ) {
                    dc_segs.push((a, b));
                }
            }
        }
    }
    for y in 0..(GRID_H - 1) {
        for x in 1..(GRID_W - 1) {
            let v0 = field[y * GRID_W + x];
            let v1 = field[(y + 1) * GRID_W + x];
            if (v0 < 0.0) != (v1 < 0.0) {
                if let (Some(a), Some(b)) = (
                    dc_verts[y * (GRID_W - 1) + (x - 1)],
                    dc_verts[y * (GRID_W - 1) + x],
                ) {
                    dc_segs.push((a, b));
                }
            }
        }
    }

    let mut dc_perim = 0.0f32;
    let mut quant_bytes: Vec<u8> = Vec::with_capacity((ms_segs.len() + dc_segs.len()) * 8);
    for &(a, b) in &ms_segs {
        quant_bytes.extend_from_slice(&((a.x * 100.0) as i32).to_le_bytes());
        quant_bytes.extend_from_slice(&((b.y * 100.0) as i32).to_le_bytes());
    }
    for &(a, b) in &dc_segs {
        dc_perim += (b - a).length();
        quant_bytes.extend_from_slice(&((a.x * 100.0) as i32).to_le_bytes());
        quant_bytes.extend_from_slice(&((b.y * 100.0) as i32).to_le_bytes());
    }

    let dc_vert_count = dc_verts.iter().filter(|v| v.is_some()).count();
    let geom_digest = xxh64(&quant_bytes, 0x4D53_4443);

    ContourStats {
        ms_segments: ms_segs.len(),
        ms_perimeter: ms_perim,
        ms_signed_area: (ms_area2 * 0.5).abs(),
        dc_vertices: dc_vert_count,
        dc_segments: dc_segs.len(),
        dc_perimeter: dc_perim,
        dc_sharp_corners: dc_sharp,
        geom_digest,
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut field = vec![0.0f32; GRID_W * GRID_H];
    let mut digest = 14695981039346656037u64;

    for frame in 0..4 {
        let phase = frame as f32 * 0.75;
        for y in 0..GRID_H {
            for x in 0..GRID_W {
                field[y * GRID_W + x] = eval_sdf(Vec2::new(x as f32, y as f32), phase);
            }
        }
        let energy = unsafe { simd_field_energy(&field) };
        let st = extract_marching_squares_and_dc(&field, phase);

        let mix = |h: u64, v: u64| -> u64 { (h ^ v).wrapping_mul(1099511628211u64) };
        digest = mix(digest, st.geom_digest);
        digest = mix(digest, st.ms_segments as u64);
        digest = mix(digest, st.dc_vertices as u64);
        digest = mix(digest, st.dc_segments as u64);
        digest = mix(digest, st.dc_sharp_corners as u64);
        digest = mix(digest, (st.ms_perimeter * 1000.0) as u64);
        digest = mix(digest, (st.dc_perimeter * 1000.0) as u64);
        digest = mix(digest, (st.ms_signed_area * 100.0) as u64);
        digest = mix(digest, (energy * 1000.0) as u64);
    }

    digest
}
