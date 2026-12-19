mod blosum62;
mod corpus;
mod genetic_code;
mod macse_dp;

use corpus::build_pseudogene_corpus;
use macse_dp::align_macse_frameshift;
use xxhash_rust::xxh64::xxh64;

#[inline]
fn mix64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let loci = build_pseudogene_corpus();
    let mut digest = 14695981039346656037u64;

    for (l_idx, locus) in loci.iter().enumerate() {
        let mut total_fs1 = 0u32;
        let mut total_fs2 = 0u32;
        let mut total_syn = 0u32;
        let mut total_nonsyn = 0u32;

        for (r_idx, read) in locus.reads.iter().enumerate() {
            let res = align_macse_frameshift(&locus.ref_dna, read);
            let trace_hash = xxh64(&res.ops_trace, (l_idx as u64) * 31 + (r_idx as u64));

            digest = mix64(digest, res.score as i64 as u64);
            digest = mix64(digest, res.start_phase as u64);
            digest = mix64(digest, res.fs_1bp_events as u64);
            digest = mix64(digest, res.fs_2bp_events as u64);
            digest = mix64(digest, res.codon_indels as u64);
            digest = mix64(digest, res.synonymous_subs as u64);
            digest = mix64(digest, res.nonsyn_subs as u64);
            digest = mix64(digest, res.internal_stops as u64);
            digest = mix64(digest, trace_hash);

            total_fs1 += res.fs_1bp_events;
            total_fs2 += res.fs_2bp_events;
            total_syn += res.synonymous_subs;
            total_nonsyn += res.nonsyn_subs;
        }

        digest = mix64(digest, (total_fs1 as u64) << 32 | (total_fs2 as u64));
        digest = mix64(digest, (total_syn as u64) << 32 | (total_nonsyn as u64));
    }

    digest
}
