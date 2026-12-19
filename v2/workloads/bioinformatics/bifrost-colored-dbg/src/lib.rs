mod cdbg;
mod kmer;
mod pangenome;
mod query;

use crate::cdbg::ColoredDBG;
use crate::pangenome::generate_pangenome;
use crate::query::{analyze_pangenome, query_sequence_64strains};
use xxhash_rust::xxh3::Xxh3;

#[inline]
fn feed_u64(hasher: &mut Xxh3, v: u64) {
    hasher.update(&v.to_le_bytes());
}

#[inline]
fn feed_u32(hasher: &mut Xxh3, v: u32) {
    hasher.update(&v.to_le_bytes());
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let dataset = generate_pangenome();
    let dbg = ColoredDBG::build(&dataset);

    let mut hasher = Xxh3::new();
    feed_u64(&mut hasher, dbg.total_kmers as u64);
    feed_u64(&mut hasher, dbg.unitigs.len() as u64);
    feed_u64(&mut hasher, dbg.total_color_runs as u64);
    feed_u64(&mut hasher, dbg.unique_color_classes as u64);

    // 1. Antibiotic-Resistance Gene (ARG) panel exact carrier lookup across all 64 strains
    let mut arg_exact_ok = 0u32;
    for arg in &dataset.arg_panel {
        let res = query_sequence_64strains(&dbg, &arg.seq_2bit, Some(arg.expected_carriers));
        if res.exact_match_to_truth {
            arg_exact_ok += 1;
        }
        hasher.update(arg.name.as_bytes());
        feed_u32(&mut hasher, res.total_query_kmers);
        feed_u32(&mut hasher, res.matched_kmers);
        feed_u64(&mut hasher, res.carriers_50pct);
        feed_u64(&mut hasher, res.carriers_80pct);
        feed_u64(&mut hasher, res.carriers_95pct);
        feed_u64(&mut hasher, res.total_strain_kmer_hits);
    }
    feed_u32(&mut hasher, arg_exact_ok);

    // 2. Divergent clinical ARG variant queries (~1.5% mutated)
    for (name, seq, expected) in &dataset.divergent_queries {
        let res = query_sequence_64strains(&dbg, seq, Some(*expected));
        hasher.update(name.as_bytes());
        feed_u32(&mut hasher, res.matched_kmers);
        feed_u64(&mut hasher, res.carriers_50pct);
        feed_u64(&mut hasher, res.carriers_80pct);
        feed_u64(&mut hasher, res.total_strain_kmer_hits);
    }

    // 3. Negative control queries (must return 0 carriers)
    for (name, seq) in &dataset.negative_controls {
        let res = query_sequence_64strains(&dbg, seq, None);
        hasher.update(name.as_bytes());
        feed_u32(&mut hasher, res.matched_kmers);
        feed_u64(&mut hasher, res.carriers_50pct);
    }

    // 4. MLST allelic presence profiling across the 64-strain clonal phylogeny
    for allele in &dataset.mlst_alleles {
        let res = query_sequence_64strains(&dbg, allele, None);
        feed_u32(&mut hasher, res.matched_kmers);
        feed_u64(&mut hasher, res.carriers_50pct);
        feed_u64(&mut hasher, res.carriers_80pct);
        feed_u64(&mut hasher, res.total_strain_kmer_hits);
    }

    // 5. Full pan-genome core/shell/cloud classification, RoaringBitmap lineage algebra & Jaccard matrix
    let stats = analyze_pangenome(&dbg, &dataset);
    feed_u64(&mut hasher, stats.core_kmers);
    feed_u64(&mut hasher, stats.soft_core_kmers);
    feed_u64(&mut hasher, stats.shell_kmers);
    feed_u64(&mut hasher, stats.cloud_kmers);
    feed_u64(&mut hasher, stats.singleton_kmers);
    for &t in &stats.strain_kmer_totals {
        feed_u32(&mut hasher, t);
    }
    for &c in &stats.lineage_core_unitigs {
        feed_u32(&mut hasher, c);
    }
    for &e in &stats.lineage_exclusive_unitigs {
        feed_u32(&mut hasher, e);
    }
    feed_u64(&mut hasher, stats.pairwise_jaccard_checksum);

    // 6. Digest first 64 unitig lengths and colors to bind graph topology tightly to output
    for u in dbg.unitigs.iter().take(64) {
        feed_u32(&mut hasher, u.seq.len() as u32);
        feed_u64(&mut hasher, u.union_color);
        feed_u64(&mut hasher, u.inter_color);
        feed_u32(&mut hasher, u.is_circular as u32);
    }

    hasher.digest()
}
