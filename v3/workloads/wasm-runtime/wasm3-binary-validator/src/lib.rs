//! Comprehensive Wasm 3.0 Binary Module Decoder & Structural Validator.
//!
//! Combines:
//!   1. A full from-scratch Wasm 3.0 binary decoder (`binary.rs`), iso-recursive
//!      `rec`-group canonicalizer & subtyping engine (`rec_canon.rs`), and
//!      function/try_table/GC/memory64/multi-memory/tail-call/relaxed-SIMD
//!      stack validator (`stack_validator.rs`).
//!   2. Reference cross-validation via Bytecode Alliance `wasmparser::Validator`
//!      under both `WasmFeatures::WASM3` and `WasmFeatures::WASM2`, asserting
//!      100% pass/fail agreement across all 48 valid & invalid Wasm 3.0 modules.
//!   3. Relaxed-SIMD (`core::arch::wasm32`) accelerated bytecode fingerprinting
//!      (`simd_scan.rs`) ensuring the compiled workload itself actively exercises
//!      Wasm 3.0 instructions while remaining 100% deterministic across V8 & Wasmtime.

mod binary;
mod corpus;
mod rec_canon;
mod simd_scan;
mod stack_validator;
mod types;

use wasmparser::{Validator, WasmFeatures};
use xxhash_rust::xxh64::xxh64;

fn validate_with_wasmparser(bytes: &[u8], features: WasmFeatures) -> bool {
    let mut validator = Validator::new_with_features(features);
    validator.validate_all(bytes).is_ok()
}

fn mix64(acc: u64, val: u64) -> u64 {
    let h = (acc ^ val).wrapping_mul(0x1000_0000_01B3);
    h ^ (h >> 29)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let cases = corpus::generate_corpus();
    let mut acc: u64 = 0xcbf2_9ce4_8422_2325;

    let mut total_valid_passed: u64 = 0;
    let mut total_invalid_caught: u64 = 0;
    let mut total_wasm2_rejected: u64 = 0;
    let mut total_oracle_agreements: u64 = 0;
    let mut total_instrs: u64 = 0;
    let mut total_rec_dedups: u64 = 0;
    let mut total_try_tables: u64 = 0;
    let mut total_gc_ops: u64 = 0;
    let mut total_mem64_ops: u64 = 0;
    let mut total_relaxed_ops: u64 = 0;
    let mut total_tail_calls: u64 = 0;

    // Run 4 full validation passes over the 48-module corpus (192 full dual validations)
    for round in 0u64..4 {
        for tc in &cases {
            // 1. Relaxed-SIMD accelerated structural bytecode fingerprint
            let simd_fp = simd_scan::relaxed_simd_fingerprint(&tc.bytes);

            // 2. Custom Wasm 3.0 binary decode + rec canonicalization + stack validation
            let custom_res = binary::decode_module(&tc.bytes)
                .and_then(|decoded| stack_validator::validate_module(&decoded));

            // 3. Reference Bytecode Alliance `wasmparser` WASM3 validation
            let wp_wasm3_ok = validate_with_wasmparser(&tc.bytes, WasmFeatures::WASM3);
            let wp_wasm2_ok = validate_with_wasmparser(&tc.bytes, WasmFeatures::WASM2);

            let custom_ok = custom_res.is_ok();
            if custom_ok == wp_wasm3_ok && custom_ok == tc.expect_valid {
                total_oracle_agreements += 1;
            }
            if !wp_wasm2_ok && tc.expect_wasm2_reject {
                total_wasm2_rejected += 1;
            }

            match custom_res {
                Ok(stats) => {
                    total_valid_passed += 1;
                    total_instrs += stats.instrs_checked;
                    total_rec_dedups += stats.dedup_rec_hits as u64;
                    total_try_tables += stats.try_tables_checked as u64;
                    total_gc_ops += stats.gc_ops_checked as u64;
                    total_mem64_ops += stats.mem64_ops_checked as u64;
                    total_relaxed_ops += stats.relaxed_simd_ops_checked as u64;
                    total_tail_calls += stats.tail_calls_checked as u64;

                    acc = mix64(acc, stats.canon_digest ^ simd_fp);
                    acc = mix64(
                        acc,
                        ((stats.types_checked as u64) << 32)
                            | ((stats.unique_rec_groups as u64) << 16)
                            | (stats.funcs_checked as u64),
                    );
                }
                Err(err) => {
                    total_invalid_caught += 1;
                    let err_code = (err as u32) as u64;
                    acc = mix64(acc, (err_code << 40) ^ simd_fp ^ (tc.kind_tag as u64));
                }
            }

            if round == 0 {
                acc = mix64(acc, xxh64(&tc.bytes, tc.kind_tag as u64));
            }
        }
    }

    // Strict self-check: if any custom vs wasmparser mismatch occurred, poison checksum clearly
    let expected_agreements = (cases.len() as u64) * 4;
    if total_oracle_agreements != expected_agreements {
        return 0xDEAD_BAD0_0000_0000 | total_oracle_agreements;
    }

    let summary = [
        total_valid_passed,
        total_invalid_caught,
        total_wasm2_rejected,
        total_oracle_agreements,
        total_instrs,
        total_rec_dedups,
        total_try_tables,
        total_gc_ops,
        total_mem64_ops,
        total_relaxed_ops,
        total_tail_calls,
    ];
    for s in summary {
        acc = mix64(acc, s);
    }
    acc
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn check_corpus_parity() {
        let cases = corpus::generate_corpus();
        let mut mismatches = Vec::new();
        for tc in &cases {
            let custom = binary::decode_module(&tc.bytes)
                .and_then(|d| stack_validator::validate_module(&d));
            let wp3 = Validator::new_with_features(WasmFeatures::WASM3).validate_all(&tc.bytes);
            let wp2 = Validator::new_with_features(WasmFeatures::WASM2).validate_all(&tc.bytes);
            let custom_ok = custom.is_ok();
            let wp3_ok = wp3.is_ok();
            if custom_ok != wp3_ok || custom_ok != tc.expect_valid {
                mismatches.push(format!(
                    "tag={} expect={} custom={:?} wp3={:?} wp2_ok={}",
                    tc.kind_tag,
                    tc.expect_valid,
                    custom.err(),
                    wp3.err(),
                    wp2.is_ok()
                ));
            }
        }
        assert!(mismatches.is_empty(), "Mismatches:\n{}", mismatches.join("\n"));
    }
}
