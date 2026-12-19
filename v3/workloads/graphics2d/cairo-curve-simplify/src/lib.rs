mod corpus;
mod schneider;
mod visvalingam;

use corpus::build_stylus_strokes;
use schneider::{bezier_arc_length_and_quant, fit_cubic_beziers};
use visvalingam::simplify_visvalingam;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn quant_f64(v: f64, scale: f64) -> i64 {
    if !v.is_finite() {
        return 0;
    }
    (v * scale).round() as i64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let strokes = build_stylus_strokes();
    let mut words: Vec<u64> = Vec::with_capacity(128);

    for (idx, raw) in strokes.iter().enumerate() {
        words.push(idx as u64);
        words.push(raw.len() as u64);

        for &area_tol in &[1.2, 4.5] {
            let vw = simplify_visvalingam(raw, area_tol);
            let beziers = fit_cubic_beziers(&vw.points, 2.2);
            let (arc_len, simd_q) = bezier_arc_length_and_quant(&beziers);

            words.push(vw.points.len() as u64);
            words.push(vw.removed_count as u64);
            words.push(quant_f64(vw.min_kept_area, 100.0) as u64);
            words.push(beziers.len() as u64);
            words.push(quant_f64(arc_len, 100.0) as u64);
            words.push((simd_q as i64) as u64);

            for b in &beziers {
                words.push(quant_f64(b.p0.x, 100.0) as u64);
                words.push(quant_f64(b.p0.y, 100.0) as u64);
                words.push(quant_f64(b.p1.x, 100.0) as u64);
                words.push(quant_f64(b.p1.y, 100.0) as u64);
                words.push(quant_f64(b.p2.x, 100.0) as u64);
                words.push(quant_f64(b.p2.y, 100.0) as u64);
                words.push(quant_f64(b.p3.x, 100.0) as u64);
                words.push(quant_f64(b.p3.y, 100.0) as u64);
            }
        }
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(words.as_ptr() as *const u8, words.len() * core::mem::size_of::<u64>())
    };
    xxh64(bytes, 0x4341_4952_4f30_3031)
}
