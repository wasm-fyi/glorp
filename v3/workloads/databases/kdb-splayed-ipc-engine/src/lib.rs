pub mod splayed;
pub mod ipc;
pub mod joins;

use crate::ipc::{
    decode_ipc_f32_vec, decode_ipc_i64_vec, encode_ipc_f32_vec, encode_ipc_i64_vec,
    QTYPE_TIMESTAMP_VEC,
};
use crate::joins::{execute_asof_join, execute_window_join};
use crate::splayed::{generate_splayed_tick_db, table_digest, SymPool, NUM_SYMS};

#[inline]
fn fnv_u64(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let syms = SymPool::new(NUM_SYMS);
    let (trades, quotes) = generate_splayed_tick_db(250, 1000);

    let mut acc = 0x517C_C1B7_2722_0A95u64;
    acc = fnv_u64(acc, syms.names.len() as u64);
    acc = fnv_u64(acc, table_digest(&trades, &quotes));

    // 1. Kdb+ IPC roundtrip on trade timestamps + quote bids + corrupt frame exception checks
    let ipc_ts = encode_ipc_i64_vec(QTYPE_TIMESTAMP_VEC, &trades.time[..2048]);
    let ipc_bid = encode_ipc_f32_vec(&quotes.bid[..2048]);

    let dec_ts = decode_ipc_i64_vec(&ipc_ts).expect("valid ts frame");
    let dec_bid = decode_ipc_f32_vec(&ipc_bid).expect("valid bid frame");
    if dec_ts != trades.time[..2048] || dec_bid != quotes.bid[..2048] {
        return 0xDEAD_0001;
    }

    // Exercise Wasm 3.0 try_table/throw exception unwinding on malformed IPC frames
    let mut bad_endian = ipc_ts[..32].to_vec();
    bad_endian[0] = 0; // big-endian rejected
    let mut bad_len = ipc_bid[..32].to_vec();
    bad_len[4] = 0xFF; // declared len mismatch
    let mut bad_tag = ipc_ts[..32].to_vec();
    bad_tag[8] = 255; // invalid type tag
    let trunc = vec![1u8, 2, 0, 0];

    for bad in [&bad_endian, &bad_len, &bad_tag, &trunc] {
        match decode_ipc_i64_vec(bad) {
            Err(code) => acc = fnv_u64(acc, code as u64),
            Ok(_) => return 0xDEAD_0002,
        }
    }

    // 2. Execute Asof Join (`aj`) across all 16,000 trades x 64,000 quotes
    let aj = execute_asof_join(&trades, &quotes);
    if !aj.exact_invariant_ok {
        return 0xDEAD_0003;
    }
    acc = fnv_u64(acc, aj.matched);
    acc = fnv_u64(acc, aj.unmatched);
    acc = fnv_u64(acc, aj.spread_bps_sum as u64);
    acc = fnv_u64(acc, aj.vwap_cents_sum as u64);

    // 3. Execute Window Join (`wj`) over [-2_000_000ns, +500_000ns]
    let wj = execute_window_join(&trades, &quotes, 2_000_000, 500_000);
    acc = fnv_u64(acc, wj.total_windows);
    acc = fnv_u64(acc, wj.total_quote_hits);
    acc = fnv_u64(acc, wj.sum_mid_cents as u64);
    acc = fnv_u64(acc, wj.sum_depth_imbalance as u64);

    acc
}
