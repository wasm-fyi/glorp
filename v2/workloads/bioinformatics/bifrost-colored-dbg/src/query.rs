use crate::cdbg::ColoredDBG;
use crate::kmer::*;
use crate::pangenome::{PanGenomeDataset, NUM_STRAINS};
use core::arch::wasm32::*;
use roaring::RoaringBitmap;

/// Accumulates a 64-bit strain-color bitmask into 64 `u16` per-strain hit counters
/// using Wasm SIMD128 (`u16x8_add`, 8 strains per vector lane, 8 vectors = 64 strains).
#[inline]
pub fn accumulate_color_mask_simd128(counts: &mut [u16; 64], color_mask: u64, weight: u16) {
    // Expand each byte of `color_mask` into 8 lanes of `u16` (weight if bit set, else 0)
    // and add into `counts[group*8 .. group*8 + 8]` using SIMD128 `u16x8_add`.
    let bit_masks = u16x8(1, 2, 4, 8, 16, 32, 64, 128);
    let zero = u16x8_splat(0);
    let w_vec = u16x8_splat(weight);

    let bytes = color_mask.to_le_bytes();
    for g in 0..8 {
        let byte_val = bytes[g];
        if byte_val == 0 {
            continue;
        }
        let b_splat = u16x8_splat(byte_val as u16);
        let masked = v128_and(b_splat, bit_masks);
        let is_zero = u16x8_eq(masked, zero);
        let add_vec = v128_bitselect(zero, w_vec, is_zero);

        // SAFETY: g < 8 => g * 8 + 8 <= 64, aligned/unaligned 16-byte access within [u16; 64].
        unsafe {
            let ptr = counts.as_mut_ptr().add(g * 8) as *mut v128;
            let cur = v128_load(ptr);
            let next = u16x8_add_sat(cur, add_vec);
            v128_store(ptr, next);
        }
    }
}

/// Evaluates which of the 64 strains have `counts[s] >= threshold` using SIMD128 comparisons,
/// returning a 64-bit presence bitmask.
#[inline]
pub fn threshold_counts_simd128(counts: &[u16; 64], threshold: u16) -> u64 {
    if threshold == 0 {
        return u64::MAX;
    }
    let thresh_vec = u16x8_splat(threshold);
    let mut out_bytes = [0u8; 8];

    for g in 0..8 {
        // SAFETY: g * 8 + 8 <= 64.
        let cur = unsafe { v128_load(counts.as_ptr().add(g * 8) as *const v128) };
        let ge_mask = u16x8_ge(cur, thresh_vec);
        // Extract sign bit of each 16-bit lane as an 8-bit bitmask!
        out_bytes[g] = i16x8_bitmask(ge_mask) as u8;
    }
    u64::from_le_bytes(out_bytes)
}

pub struct QueryResult {
    pub total_query_kmers: u32,
    pub matched_kmers: u32,
    pub carriers_50pct: u64,
    pub carriers_80pct: u64,
    pub carriers_95pct: u64,
    pub total_strain_kmer_hits: u64,
    pub exact_match_to_truth: bool,
}

/// Queries a 2-bit DNA sequence against the colored compacted DBG, accumulating
/// 64-strain coverage profiles via SIMD128 and calling carrier strains at 50%/80%/95% thresholds.
pub fn query_sequence_64strains(
    dbg: &ColoredDBG,
    seq_2bit: &[u8],
    expected_carriers: Option<u64>,
) -> QueryResult {
    if seq_2bit.len() < K {
        return QueryResult {
            total_query_kmers: 0,
            matched_kmers: 0,
            carriers_50pct: 0,
            carriers_80pct: 0,
            carriers_95pct: 0,
            total_strain_kmer_hits: 0,
            exact_match_to_truth: expected_carriers == Some(0),
        };
    }

    let total_query_kmers = (seq_2bit.len() - K + 1) as u32;
    let mut strain_counts = [0u16; 64];
    let mut matched_kmers = 0u32;

    let mut cur = pack_kmer_slice(&seq_2bit[..K]);
    for off in 0..total_query_kmers as usize {
        let (ck, _) = canonical_kmer(cur);
        if let Some(color) = dbg.lookup_kmer_color(ck) {
            matched_kmers += 1;
            accumulate_color_mask_simd128(&mut strain_counts, color, 1);
        }
        if off + K < seq_2bit.len() {
            cur = push_right_k(cur, seq_2bit[off + K]);
        }
    }

    let t50 = ((total_query_kmers as u32 * 50 + 99) / 100).max(1) as u16;
    let t80 = ((total_query_kmers as u32 * 80 + 99) / 100).max(1) as u16;
    let t95 = ((total_query_kmers as u32 * 95 + 99) / 100).max(1) as u16;

    let carriers_50pct = threshold_counts_simd128(&strain_counts, t50);
    let carriers_80pct = threshold_counts_simd128(&strain_counts, t80);
    let carriers_95pct = threshold_counts_simd128(&strain_counts, t95);

    let total_strain_kmer_hits: u64 = strain_counts.iter().map(|&c| c as u64).sum();
    let exact_match_to_truth = match expected_carriers {
        Some(exp) => carriers_80pct == exp,
        None => carriers_50pct == 0,
    };

    QueryResult {
        total_query_kmers,
        matched_kmers,
        carriers_50pct,
        carriers_80pct,
        carriers_95pct,
        total_strain_kmer_hits,
        exact_match_to_truth,
    }
}

pub struct PanGenomeStats {
    pub core_kmers: u64,
    pub soft_core_kmers: u64,
    pub shell_kmers: u64,
    pub cloud_kmers: u64,
    pub singleton_kmers: u64,
    pub strain_kmer_totals: [u32; 64],
    pub lineage_core_unitigs: [u32; 4],
    pub lineage_exclusive_unitigs: [u32; 4],
    pub pairwise_jaccard_checksum: u64,
}

/// Computes full pan-genome core/shell/cloud partitioning, per-strain k-mer totals (SIMD128),
/// RoaringBitmap lineage-specific unitig algebra, and 64x64 pairwise k-mer Jaccard similarity.
pub fn analyze_pangenome(dbg: &ColoredDBG, _dataset: &PanGenomeDataset) -> PanGenomeStats {
    let mut core_kmers = 0u64;
    let mut soft_core_kmers = 0u64;
    let mut shell_kmers = 0u64;
    let mut cloud_kmers = 0u64;
    let mut singleton_kmers = 0u64;

    let mut strain_kmer_totals = [0u32; 64];
    // 64x64 upper-triangular shared k-mer counts (symmetric)
    let mut shared_kmers = vec![0u32; NUM_STRAINS * NUM_STRAINS];

    // Accumulate per-strain k-mer counts in chunks via SIMD128 `u16x8`, flushing to `u32`
    let mut batch_counts = [0u16; 64];
    let mut batch_ops = 0u32;

    for u in &dbg.unitigs {
        for run in &u.rle_colors {
            let cnt = run.count as u64;
            let pop = run.color.count_ones();
            if pop >= 60 {
                core_kmers += cnt;
            } else if pop >= 50 {
                soft_core_kmers += cnt;
            } else if pop >= 10 {
                shell_kmers += cnt;
            } else {
                cloud_kmers += cnt;
                if pop == 1 {
                    singleton_kmers += cnt;
                }
            }

            // Accumulate weighted color run via SIMD128
            let mut rem = run.count;
            while rem > 0 {
                let step = rem.min(255) as u16;
                accumulate_color_mask_simd128(&mut batch_counts, run.color, step);
                batch_ops += step as u32;
                rem -= step as u32;
                if batch_ops >= 30000 {
                    for s in 0..64 {
                        strain_kmer_totals[s] += batch_counts[s] as u32;
                        batch_counts[s] = 0;
                    }
                    batch_ops = 0;
                }
            }

            // Update 64x64 pairwise shared k-mer matrix for non-universal k-mers
            // (universal k-mers are added uniformly afterward for O(1) speedup!)
            if run.color == u64::MAX {
                // Handled in bulk below using `all64_shared`
            } else {
                let mut m1 = run.color;
                while m1 != 0 {
                    let i = m1.trailing_zeros() as usize;
                    let row = i * NUM_STRAINS;
                    let mut m2 = m1 & (m1 - 1);
                    while m2 != 0 {
                        let j = m2.trailing_zeros() as usize;
                        shared_kmers[row + j] += run.count;
                        m2 &= m2 - 1;
                    }
                    m1 &= m1 - 1;
                }
            }
        }
    }

    // Flush remaining SIMD128 batch counts
    for s in 0..64 {
        strain_kmer_totals[s] += batch_counts[s] as u32;
    }

    // Count universal (all-64-strain) k-mers and add to every pair
    let mut universal_kmers = 0u32;
    for u in &dbg.unitigs {
        for run in &u.rle_colors {
            if run.color == u64::MAX {
                universal_kmers += run.count;
            }
        }
    }

    // Compute fixed-point pairwise Jaccard similarity across all 64*63/2 = 2016 strain pairs
    let mut jaccard_hash = 0xCBF2_9CE4_8422_2325u64;
    for i in 0..NUM_STRAINS {
        let ti = strain_kmer_totals[i] as u64;
        for j in (i + 1)..NUM_STRAINS {
            let inter = (shared_kmers[i * NUM_STRAINS + j] + universal_kmers) as u64;
            let union = ti + strain_kmer_totals[j] as u64 - inter;
            let j_q16 = if union > 0 { (inter << 16) / union } else { 0 };
            jaccard_hash ^= j_q16.wrapping_add((i as u64) << 24).wrapping_add((j as u64) << 16);
            jaccard_hash = jaccard_hash.wrapping_mul(0x0000_0100_0000_01B3);
        }
    }

    // Lineage-level RoaringBitmap set algebra (4 lineages of 16 strains each)
    let mut lineage_core_unitigs = [0u32; 4];
    let mut lineage_exclusive_unitigs = [0u32; 4];
    let mut lineage_unions: Vec<RoaringBitmap> = Vec::with_capacity(4);

    for l in 0..4 {
        let base = l * 16;
        let mut core_bm = dbg.strain_unitigs[base].clone();
        let mut union_bm = dbg.strain_unitigs[base].clone();
        for s in (base + 1)..(base + 16) {
            core_bm &= &dbg.strain_unitigs[s];
            union_bm |= &dbg.strain_unitigs[s];
        }
        lineage_core_unitigs[l] = core_bm.len() as u32;
        lineage_unions.push(union_bm);
    }

    for l in 0..4 {
        let mut excl = lineage_unions[l].clone();
        for other in 0..4 {
            if other != l {
                excl -= &lineage_unions[other];
            }
        }
        lineage_exclusive_unitigs[l] = excl.len() as u32;
    }

    PanGenomeStats {
        core_kmers,
        soft_core_kmers,
        shell_kmers,
        cloud_kmers,
        singleton_kmers,
        strain_kmer_totals,
        lineage_core_unitigs,
        lineage_exclusive_unitigs,
        pairwise_jaccard_checksum: jaccard_hash,
    }
}
