mod instrument;
mod pde;
mod tridiag;

use instrument::build_convertible_book;
use nalgebra::{DMatrix, DVector};
use pde::price_convertible_tsiveriotis;
use xxhash_rust::xxh64::Xxh64;

#[inline]
fn quant_i32(x: f64) -> i32 {
    x as i32
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let book = build_convertible_book();
    let n = book.len();
    let mut hasher = Xxh64::new(0x9E3779B97F4A7C15);

    // 3-factor risk sensitivities per bond: [equity_delta_$, vega, credit_dv01]
    let mut sens_mat = DMatrix::<f64>::zeros(n, 3);

    for (i, cb) in book.iter().enumerate() {
        let q = price_convertible_tsiveriotis(cb);

        sens_mat[(i, 0)] = q.delta * cb.spot * 0.01;
        sens_mat[(i, 1)] = q.vega * 0.01;
        sens_mat[(i, 2)] = q.credit_dv01 * 100.0;

        hasher.update(&quant_i32(q.total_value * 10000.0).to_le_bytes());
        hasher.update(&quant_i32(q.cocb_floor * 10000.0).to_le_bytes());
        hasher.update(&quant_i32(q.equity_option_component * 10000.0).to_le_bytes());
        hasher.update(&quant_i32(q.delta * 100000.0).to_le_bytes());
        hasher.update(&quant_i32(q.gamma * 100000.0).to_le_bytes());
        hasher.update(&quant_i32(q.vega * 10000.0).to_le_bytes());
        hasher.update(&quant_i32(q.credit_dv01 * 100000.0).to_le_bytes());
        hasher.update(&q.boundary_events.to_le_bytes());
    }

    // Portfolio factor covariance matrix (3x3) via nalgebra: Sigma_f * S^T * w
    let weights = DVector::from_element(n, 1000.0);
    let port_sens = sens_mat.transpose() * &weights;
    let factor_cov = DMatrix::from_row_slice(
        3,
        3,
        &[
            1.00, 0.25, -0.45,
            0.25, 1.00,  0.15,
           -0.45, 0.15,  1.00,
        ],
    );
    let port_var = (port_sens.transpose() * factor_cov * &port_sens)[(0, 0)];
    hasher.update(&quant_i32(port_var * 0.01).to_le_bytes());

    hasher.digest()
}
