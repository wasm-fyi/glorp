mod genome_sim;
mod sv_caller;

use crc32fast::Hasher as Crc32Hasher;
use genome_sim::synthesize_sv_dataset;
use sv_caller::call_structural_variants;
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest = 14695981039346656037u64;
    let seeds = [0x57B2EA42026001u64, 0x57B2EA42026002u64];

    for seed in seeds {
        let ds = synthesize_sv_dataset(seed);
        let summary = call_structural_variants(&ds);

        let mut crc = Crc32Hasher::new();
        for ch in &ds.ref_chroms {
            crc.update(ch);
        }
        let ref_crc = crc.finalize();

        let header: [u64; 8] = [
            summary.calls.len() as u64,
            summary.low_mapq_exns as u64,
            summary.bad_coord_exns as u64,
            summary.concordant_pairs as u64,
            summary.discordant_pairs as u64,
            summary.isize_mean as u64,
            summary.isize_cutoff as u64,
            ref_crc as u64,
        ];
        let h_bytes: &[u8] = unsafe {
            core::slice::from_raw_parts(header.as_ptr() as *const u8, core::mem::size_of_val(&header))
        };
        digest = xxh64(h_bytes, digest);

        for c in &summary.calls {
            let cw: [i32; 9] = [
                c.sv_type as i32,
                c.chr1,
                c.bp1,
                c.chr2,
                c.bp2,
                c.pe_support as i32,
                c.sr_support as i32,
                c.mh_len as i32,
                c.qual_score,
            ];
            let cw_bytes: &[u8] = unsafe {
                core::slice::from_raw_parts(cw.as_ptr() as *const u8, core::mem::size_of_val(&cw))
            };
            digest = xxh64(cw_bytes, digest);
        }
    }

    digest
}
