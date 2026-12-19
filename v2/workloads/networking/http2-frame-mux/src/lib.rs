mod corpus;
mod frame;
mod hpack;
mod mux;
mod stream;

use corpus::build_h2_session;
use mux::Http2Mux;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc = 0x517C_C1B7_2722_0A95u64;
    for session in 0..8u64 {
        let wire = build_h2_session(0x4832_4D55_5800_0000 ^ session, 64);
        let mut engine = Http2Mux::new();
        let rc = engine.process_session(&wire);
        let tag = match rc {
            Ok(()) => 1u64,
            Err(e) => (e as u64) | 0x8000,
        };
        acc = acc.wrapping_mul(1099511628211) ^ engine.summary_checksum() ^ tag;
    }
    acc
}
