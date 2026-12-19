//! ISDA SIMM v2.6 Bilateral Initial Margin Calculator (Wasm 3.0 Mega Workload).
//!
//! Full end-to-end CRIF CSV generation, `csv-core` parsing, 6-risk-class Delta/Vega/Curvature/
//! BaseCorr margin aggregation using Wasm 3.0 Memory64 + Relaxed-SIMD + Non-Trapping FP-to-Int,
//! CSA bilateral margin call evaluation, and Euler marginal risk attribution.

mod crif;
mod product_class;
mod risk_class;
mod simd_agg;
mod simm_params;

use crif::{generate_crif_csv, parse_crif_csv, NETTING_SETS};
use product_class::evaluate_netting_set_full;
use simd_agg::{m64_ledger_digest, m64_record_ledger, m64_reset, simd_quantize_4_margins};
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // Guarantee 100% idempotency across repeated calls in the same Wasm instance
    m64_reset();

    let mut digest_buf: Vec<u8> = Vec::with_capacity(2048);

    for (idx, spec) in NETTING_SETS.iter().enumerate() {
        let csv_payload = generate_crif_csv(spec);
        let records = parse_crif_csv(&csv_payload);
        let res = evaluate_netting_set_full(&records, spec);

        // Record full bilateral margin summary into Wasm 3.0 Memory64 ledger
        m64_record_ledger(
            idx,
            res.gross_simm_im,
            res.product_classes[0].total_im,
            res.product_classes[1].total_im,
            res.product_classes[2].total_im,
            res.product_classes[3].total_im,
            res.margin_call_usd,
            res.euler_additivity_error,
        );

        // Quantize the 4 product-class IMs via Relaxed-SIMD + Non-Trapping FP-to-Int ($100 units)
        let q4 = simd_quantize_4_margins(
            [
                res.product_classes[0].total_im,
                res.product_classes[1].total_im,
                res.product_classes[2].total_im,
                res.product_classes[3].total_im,
            ],
            0.01,
            0.0,
        );
        digest_buf.extend_from_slice(&res.csa_id.to_le_bytes());
        digest_buf.extend_from_slice(&(records.len() as u32).to_le_bytes());
        for q in q4 {
            digest_buf.extend_from_slice(&q.to_le_bytes());
        }

        // Quantize gross IM, CSA margin call, fixed add-on, and 6 Euler attributions ($10 units)
        let q_gross = libm::rint(res.gross_simm_im * 0.1) as i64;
        let q_call = libm::rint(res.margin_call_usd * 0.1) as i64;
        let q_addon = libm::rint(res.fixed_addon * 0.1) as i64;
        digest_buf.extend_from_slice(&q_gross.to_le_bytes());
        digest_buf.extend_from_slice(&q_call.to_le_bytes());
        digest_buf.extend_from_slice(&q_addon.to_le_bytes());

        for &ea in &res.euler_attributions {
            let qe = libm::rint(ea * 0.1) as i64;
            digest_buf.extend_from_slice(&qe.to_le_bytes());
        }
    }

    let m64_hash = m64_ledger_digest(NETTING_SETS.len());
    digest_buf.extend_from_slice(&m64_hash.to_le_bytes());

    xxh3_64(&digest_buf)
}
