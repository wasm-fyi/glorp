mod hawkes;
mod lob;

use hawkes::{run_hawkes_session_tail, HawkesEngine, HawkesParams, DIM};
use lob::OrderBookState;
use xxhash_rust::xxh64::xxh64;

fn regime_params(regime: usize) -> HawkesParams {
    let scale = 1.0 + (regime as f64) * 0.18;
    let mu = [2.4 * scale, 2.4 * scale, 5.2 * scale, 5.2 * scale];
    let alpha = [
        [0.42, 0.12, 0.18, 0.08],
        [0.12, 0.42, 0.08, 0.18],
        [0.22, 0.10, 0.36, 0.14],
        [0.10, 0.22, 0.14, 0.36],
    ];
    let beta = [
        [1.8, 1.5, 2.2, 2.2],
        [1.5, 1.8, 2.2, 2.2],
        [2.0, 1.9, 2.6, 2.4],
        [1.9, 2.0, 2.4, 2.6],
    ];
    HawkesParams {
        mu,
        alpha,
        beta,
        imbalance_sens: 0.65 + (regime as f64) * 0.15,
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest: u64 = 14695981039346656037;

    for regime in 0..4usize {
        let params = regime_params(regime);
        let seed = 0x4841_574b_4553_0001u64.wrapping_add((regime as u64).wrapping_mul(0x9e3779b97f4a7c15));
        let mut eng = HawkesEngine::new(params, seed);
        let mut book = OrderBookState::new(10_000 + (regime as i64) * 250, 0.01);

        let session_hash = run_hawkes_session_tail(&mut eng, &mut book, 4500, digest);

        let mtm_cents = (book.mark_to_market() * 100.0) as i64 as u64;
        let brier_q = if book.brier_count > 0 {
            ((book.brier_sum / (book.brier_count as f64)) * 1_000_000.0) as i64 as u64
        } else {
            0
        };
        let drift_q = (book.microprice_drift_sum * 100_000.0) as i64 as u64;
        let mp_acc_q = (eng.microprice_acc * 100.0) as i64 as u64;

        let mut summary = [0u64; 8];
        summary[0] = session_hash;
        summary[1] = mtm_cents;
        summary[2] = brier_q;
        summary[3] = drift_q;
        summary[4] = mp_acc_q;
        summary[5] = ((book.fills_bid as u64) << 32) | (book.fills_ask as u64);
        summary[6] = ((eng.event_counts[0] as u64) << 32) | (eng.event_counts[1] as u64);
        summary[7] = ((eng.event_counts[2] as u64) << 32) | (eng.event_counts[3] as u64);

        let bytes: &[u8] = unsafe {
            core::slice::from_raw_parts(summary.as_ptr() as *const u8, core::mem::size_of_val(&summary))
        };
        digest = xxh64(bytes, digest ^ (DIM as u64));
    }

    digest
}
