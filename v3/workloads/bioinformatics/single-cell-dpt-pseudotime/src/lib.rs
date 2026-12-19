mod diffusion;
mod trajectory;

use diffusion::run_diffusion_pseudotime;
use trajectory::synthesize_branching_cohort;
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest = 14695981039346656037u64;
    let seeds = [(0x5C_D97_2026_0001u64, false), (0x5C_D97_2026_0002u64, true)];

    for (seed, skewed) in seeds {
        let cohort = synthesize_branching_cohort(seed, skewed);
        let res = run_diffusion_pseudotime(&cohort);

        let mut summary = [0u64; 11];
        summary[0] = res.root_cell as u64;
        summary[1] = res.tip_a as u64;
        summary[2] = res.tip_b as u64;
        summary[3] = res.spearman_milli as i64 as u64;
        summary[4] = res.branch_acc_milli as i64 as u64;
        for k in 0..6 {
            summary[5 + k] = (res.eigenvalues[k] * 1_000_000.0) as i64 as u64;
        }
        let summary_bytes: &[u8] = unsafe {
            core::slice::from_raw_parts(summary.as_ptr() as *const u8, core::mem::size_of_val(&summary))
        };
        digest = xxh64(summary_bytes, digest);

        // Quantize DPT values & branch calls using nontrapping FP-to-int
        let mut quant = Vec::with_capacity(res.dpt.len());
        for (&d, &b) in res.dpt.iter().zip(res.assigned_branch.iter()) {
            let q = ((d * 10000.0) as i32) ^ ((b as i32) << 20);
            quant.push(q);
        }
        let q_bytes: &[u8] = unsafe {
            core::slice::from_raw_parts(quant.as_ptr() as *const u8, quant.len() * 4)
        };
        digest = xxh64(q_bytes, digest);
    }

    digest
}
