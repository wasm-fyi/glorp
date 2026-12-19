// Tag Predicate Evaluator + Relaxed-SIMD Fingerprint Matcher & Scorer

use core::arch::wasm32::*;
use roaring::RoaringBitmap;
use smallvec::SmallVec;

use crate::index_file::TsiPartition;
use crate::series_file::SeriesFile;

pub enum TagPred<'a> {
    Eq(&'a str, &'a str),
    In(&'a str, &'a [&'a str]),
    Prefix(&'a str, &'a str),
    Not(Box<TagPred<'a>>),
    And(Vec<TagPred<'a>>),
    Or(Vec<TagPred<'a>>),
}

pub fn eval_predicate(
    part: &TsiPartition,
    sfile: &SeriesFile,
    meas: &str,
    pred: &TagPred<'_>,
) -> RoaringBitmap {
    let mut res = eval_inner(part, meas, pred);
    res -= &sfile.tombstones;
    res
}

fn eval_inner(part: &TsiPartition, meas: &str, pred: &TagPred<'_>) -> RoaringBitmap {
    match pred {
        TagPred::Eq(k, v) => part.union_tag_eq(meas, k, v),
        TagPred::In(k, vals) => {
            let mut bm = RoaringBitmap::new();
            for v in *vals {
                bm |= part.union_tag_eq(meas, k, v);
            }
            bm
        }
        TagPred::Prefix(k, pfx) => part.union_tag_prefix(meas, k, pfx),
        TagPred::Not(inner) => {
            let mut universe = part.union_measurement(meas);
            let sub = eval_inner(part, meas, inner);
            universe -= &sub;
            universe
        }
        TagPred::Or(children) => {
            let mut bm = RoaringBitmap::new();
            for c in children {
                bm |= eval_inner(part, meas, c);
            }
            bm
        }
        TagPred::And(children) => {
            if children.is_empty() {
                return part.union_measurement(meas);
            }
            // Evaluate children and intersect smallest-cardinality bitmap first
            let mut evaluated: SmallVec<[RoaringBitmap; 6]> = SmallVec::new();
            for c in children {
                let bm = eval_inner(part, meas, c);
                if bm.is_empty() {
                    return bm;
                }
                evaluated.push(bm);
            }
            evaluated.sort_by_key(|b| b.len());
            let mut acc = evaluated.remove(0);
            for bm in evaluated {
                acc &= &bm;
                if acc.is_empty() {
                    break;
                }
            }
            acc
        }
    }
}

// Relaxed-SIMD vectorized fingerprint checksum & selectivity scoring over matched series IDs
pub fn relaxed_simd_score_matches(sfile: &SeriesFile, matches: &RoaringBitmap) -> u64 {
    let mut fps: SmallVec<[u32; 256]> = SmallVec::new();
    let mut acc_hash = 0x9E37_79B9_7F4A_7C15u64;

    for (idx, sid) in matches.iter().enumerate() {
        let fp = sfile.id_to_fp[sid as usize];
        if (idx & 31) == 0 {
            let verified = sfile.verify_offset(sid);
            acc_hash ^= verified;
        }
        fps.push((fp & 0xFFFF_FFFF) as u32);
        acc_hash = acc_hash.wrapping_mul(1099511628211) ^ fp;
    }

    let n = fps.len();
    let mut i = 0usize;
    let v_weight = f32x4(1.0, 0.75, 0.5, 0.25);
    let v_mask_lo = i32x4_splat(0xFFFF);
    let v_zero = i32x4_splat(0);
    let mut v_fsum = f32x4_splat(0.0);

    while i + 4 <= n {
        unsafe {
            let v = v128_load(fps.as_ptr().add(i) as *const v128);
            let lo16 = v128_and(v, v_mask_lo);
            let cond = i32x4_gt(lo16, i32x4_splat(0x4000));
            let sel = i32x4_relaxed_laneselect(lo16, v_zero, cond);
            let fv = f32x4_convert_i32x4(sel);
            v_fsum = f32x4_relaxed_madd(fv, v_weight, v_fsum);
        }
        i += 4;
    }

    let score_sum = (f32x4_extract_lane::<0>(v_fsum) as u64)
        .wrapping_add(f32x4_extract_lane::<1>(v_fsum) as u64)
        .wrapping_add(f32x4_extract_lane::<2>(v_fsum) as u64)
        .wrapping_add(f32x4_extract_lane::<3>(v_fsum) as u64);

    acc_hash ^ (score_sum << 17) ^ (matches.len() as u64)
}
