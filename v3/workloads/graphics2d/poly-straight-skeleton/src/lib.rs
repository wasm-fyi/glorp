mod corpus;
mod events;
mod geometry;
mod lav;
mod offset_roof;
mod skeleton;

use corpus::build_polygon_corpus;
use offset_roof::{build_and_measure_roof_mesh, extract_mitered_inset};
use skeleton::compute_straight_skeleton;

#[inline]
fn fnv_mix(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(0x1000_0000_01b3);
    h
}

#[inline]
fn quantize_f64(v: f64, scale: f64) -> u64 {
    if !v.is_finite() {
        return 0;
    }
    ((v * scale).round() as i64) as u64
}

/// Pure, idempotent Wasm 3.0 Straight Skeleton + Mitered Offset + 3D Roof benchmark.
#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let polygons = build_polygon_corpus();
    let mut acc: u64 = 0xcbf2_9ce4_8422_2325;

    for (idx, poly) in polygons.iter().enumerate() {
        acc = fnv_mix(acc, idx as u64);
        acc = fnv_mix(acc, poly.name.len() as u64);

        let skel = compute_straight_skeleton(poly);

        acc = fnv_mix(acc, skel.nodes.len() as u64);
        acc = fnv_mix(acc, skel.arcs.len() as u64);
        acc = fnv_mix(acc, skel.edge_events_processed as u64);
        acc = fnv_mix(acc, skel.split_events_processed as u64);
        acc = fnv_mix(acc, skel.peak_collapses as u64);
        acc = fnv_mix(acc, quantize_f64(skel.max_height, 100.0));

        // Fold quantized skeleton node coordinates & heights
        for node in &skel.nodes {
            acc = fnv_mix(acc, node.id as u64);
            acc = fnv_mix(acc, node.kind as u64);
            acc = fnv_mix(acc, quantize_f64(node.pos.x, 100.0));
            acc = fnv_mix(acc, quantize_f64(node.pos.y, 100.0));
            acc = fnv_mix(acc, quantize_f64(node.time, 100.0));
        }

        // Extract mitered inset contours at 4 wavefront depths
        let h = skel.max_height.max(1.0);
        for &frac in &[0.15, 0.35, 0.60, 0.85] {
            let inset = extract_mitered_inset(&skel, h * frac);
            acc = fnv_mix(acc, inset.total_segments as u64);
            acc = fnv_mix(acc, quantize_f64(inset.total_perimeter, 100.0));
            acc = fnv_mix(acc, quantize_f64(inset.total_signed_area, 100.0));
        }

        // Lift straight skeleton to 3D pitched roofs at two architectural slopes (30 deg & 45 deg)
        for &pitch in &[0.57735, 1.0] {
            let roof = build_and_measure_roof_mesh(&skel, pitch);
            acc = fnv_mix(acc, roof.face_count as u64);
            acc = fnv_mix(acc, roof.triangle_count as u64);
            acc = fnv_mix(acc, quantize_f64(roof.surface_area, 100.0));
            acc = fnv_mix(acc, quantize_f64(roof.attic_volume, 100.0));
            acc = fnv_mix(acc, quantize_f64(roof.ridge_length, 100.0));
            acc = fnv_mix(acc, roof.simd_quant_hash as u64);
        }
    }

    acc
}
