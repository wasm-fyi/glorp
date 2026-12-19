mod corpus;
mod h2;
mod hpack;

use corpus::{build_corrupt_cases, build_valid_session};
use h2::parse_h2_stream;

#[inline]
fn mix(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let valid = build_valid_session();
    let corrupt_cases = build_corrupt_cases();

    let mut acc = 14695981039346656037u64;

    for round in 0..32u64 {
        let res = parse_h2_stream(&valid, true);
        if res.exn_code != 0 || res.frames_parsed != 9 || res.headers_decoded < 8 {
            return 0xDEAD_0001u64 | (res.frames_parsed as u64);
        }
        acc = mix(acc, res.digest ^ round);
        acc = mix(acc, res.data_bytes as u64);
        acc = mix(acc, res.conn_window as u64);
        acc = mix(acc, res.open_streams as u64);

        for (idx, (bad_stream, exp_nibble)) in corrupt_cases.iter().enumerate() {
            let err_res = parse_h2_stream(bad_stream, false);
            let got_nibble = ((err_res.exn_code as u32) >> 28) & 0xF;
            if err_res.exn_code >= 0 || got_nibble != *exp_nibble {
                return 0xDEAD_1000u64 | ((idx as u64) << 8) | (got_nibble as u64);
            }
            acc = mix(acc, err_res.exn_code as u32 as u64);
        }
    }

    acc
}
