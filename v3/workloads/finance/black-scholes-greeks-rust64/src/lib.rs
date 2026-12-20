#![no_std]

mod bsm;

use core::panic::PanicInfo;
use libm::fabs;
use xxhash_rust::xxh64::xxh64;

use crate::bsm::{price_and_greeks, BsmInput};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn quantize_f64(x: f64) -> [u8; 8] {
    let scaled = (x * 1_000_000.0) as i64;
    scaled.to_le_bytes()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut buf = [0u8; 48];
    let mut hash: u64 = 0x517cc1b727220a95;

    let spots = [80.0, 95.0, 100.0, 105.0, 125.0];
    let strikes = [75.0, 85.0, 95.0, 100.0, 105.0, 115.0, 130.0];
    let vols = [0.12, 0.22, 0.35, 0.55];
    let maturities = [0.08, 0.25, 0.50, 1.00, 2.00];
    let rates = [0.015, 0.045];
    let div_yields = [0.0, 0.025];

    for &spot in &spots {
        for &strike in &strikes {
            for &vol in &vols {
                for &maturity in &maturities {
                    for &rate in &rates {
                        for &div_yield in &div_yields {
                            let call = price_and_greeks(BsmInput {
                                spot,
                                strike,
                                rate,
                                div_yield,
                                vol,
                                maturity,
                                is_call: true,
                            });
                            let put = price_and_greeks(BsmInput {
                                spot,
                                strike,
                                rate,
                                div_yield,
                                vol,
                                maturity,
                                is_call: false,
                            });

                            // Sanity check put-call gamma & vega parity
                            if fabs(call.gamma - put.gamma) > 1e-10
                                || fabs(call.vega - put.vega) > 1e-9
                            {
                                return 0xDEAD;
                            }

                            for g in [call, put] {
                                buf[0..8].copy_from_slice(&quantize_f64(g.price));
                                buf[8..16].copy_from_slice(&quantize_f64(g.delta));
                                buf[16..24].copy_from_slice(&quantize_f64(g.gamma));
                                buf[24..32].copy_from_slice(&quantize_f64(g.vega));
                                buf[32..40].copy_from_slice(&quantize_f64(g.theta));
                                buf[40..48].copy_from_slice(&quantize_f64(g.rho));
                                hash = xxh64(&buf, hash);
                            }
                        }
                    }
                }
            }
        }
    }

    hash
}
