//! Sublinear-space `r-index` BWT locator finding Maximal Exact Matches (MEMs)
//! and reporting suffix-array positions across compressed pangenome haplotypes.

mod mem_finder;
mod pangenome;
mod rindex;
mod sais;

use crc32fast::Hasher as Crc32Hasher;
use mem_finder::{find_and_locate_mems, upload_rindex_to_mem64};
use pangenome::{generate_pangenome, generate_queries};
use rindex::RIndexTables;
use sais::{build_bwt, build_lcp, build_sa_is};
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // 1. Synthesize 16-haplotype pangenome panel (~41 KiB DNA with SNPs, indels,
    //    tandem repeats, segmental duplication, and polymorphic inversion)
    let panel = generate_pangenome(16, 2560);

    // 2. Build exact Suffix Array (SA-IS), Kasai LCP array, and BWT
    let sa = build_sa_is(&panel.text);
    let lcp = build_lcp(&panel.text, &sa);
    let bwt = build_bwt(&panel.text, &sa);

    // 3. Compress BWT into sublinear r-index (RLE runs + SA boundary samples +
    //    sparse Phi^{-1} predecessor table + Bannai-Gagie-I MONI thresholds)
    let ridx = RIndexTables::build(&sa, &lcp, &bwt);
    if ridx.num_runs == 0 || ridx.num_runs > 16384 || ridx.num_runs * 2 >= ridx.n {
        core::arch::wasm32::unreachable();
    }

    // 4. Upload compressed r-index tables into the Wasm 3.0 memory64 arena
    upload_rindex_to_mem64(&ridx);

    // 5. Generate 64 realistic sequencing reads (including chimeric recombinants
    //    and reads with sequencing errors) and execute MONI MS + MEM + Phi locate
    let queries = generate_queries(&panel, 64);
    let summary = find_and_locate_mems(&panel, &ridx, &queries, 18);

    // Strictly verify 100% of Phi^{-1}-located suffix array occurrences match the pangenome
    if summary.total_mems == 0 || summary.total_occ == 0 || summary.verified_occ != summary.total_occ {
        core::arch::wasm32::unreachable();
    }
    let integrity_ok: u64 = 0xA5A5_5A5A_1337_CAFE;

    // Fold BWT CRC32, run-length compression metrics, and MEM locator digest
    let mut crc = Crc32Hasher::new();
    crc.update(&bwt);
    let bwt_crc = crc.finalize() as u64;
    let rle_hash = xxh64(&ridx.run_char, 0x2026_B10F);

    let mut out = summary.digest ^ integrity_ok;
    out = out.wrapping_mul(0x9e3779b97f4a7c15) ^ (bwt_crc << 32) ^ (ridx.num_runs as u64);
    out = out.rotate_left(19) ^ rle_hash ^ (summary.total_moni_jumps << 16) ^ summary.total_direct_lf;
    let active_haps = summary.hap_hits.iter().filter(|&&c| c > 0).count() as u64;
    out ^ (summary.total_occ << 7) ^ (summary.total_mems << 29) ^ ((summary.max_mem_len as u64) << 48) ^ active_haps
}
