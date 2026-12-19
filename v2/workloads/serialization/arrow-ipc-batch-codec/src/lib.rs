#![no_std]
extern crate alloc;

mod arena;
mod array;
mod bitmap;
mod flatbuf_ipc;
mod ipc;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::arena::{reset_arena, AlignedBuffer};
use crate::array::{
    build_telemetry_schema, build_utf8_array, ArrayData, DictionaryBatch, RecordBatch,
};
use crate::bitmap::{pack_bools_simd, pack_i32_valid_simd, validate_offsets_simd};
use crate::ipc::{analyze_decoded_stream, read_ipc_stream, IpcError, IpcStreamWriter};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

const SYMBOLS: [&str; 12] = [
    "AAPL", "GOOG", "MSFT", "NVDA", "AMZN", "META",
    "TSLA", "AVGO", "ASML", "TSM", "ARM", "WASM",
];

const INITIAL_EXCHANGES: [&str; 6] = [
    "NASDAQ", "NYSE", "BATS", "IEX", "ARCA", "EDGX",
];

const DELTA_EXCHANGES: [&str; 4] = [
    "LSE", "XETRA", "TSE", "HKEX",
];

fn synthesize_record_batch(seed: u64, num_rows: usize, dict_cardinality: usize) -> RecordBatch {
    let mut rng = seed;

    // Col 0: trade_id (Int32) using SIMD sentinel-to-bitmap packing
    let mut trade_ids_vec = Vec::with_capacity(num_rows);
    let mut trade_buf = AlignedBuffer::with_capacity(num_rows * 4);
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        let id = if (v & 15) == 0 {
            -1i32 // sentinel for null
        } else {
            ((r as i32) * 17 + ((v & 0xFFFF) as i32)) & 0x7FFF_FFFF
        };
        trade_ids_vec.push(id);
        trade_buf.push_i32(id);
    }
    let trade_valid = pack_i32_valid_simd(&trade_ids_vec, -1);
    let col_trade = ArrayData::new_primitive(num_rows, Some(trade_valid), trade_buf);

    // Col 1: timestamp_ns (Int64)
    let mut ts_flags = vec![1u8; num_rows];
    let mut ts_buf = AlignedBuffer::with_capacity(num_rows * 8);
    let mut base_ts: i64 = 1_734_567_890_000_000_000 + (seed as i64) * 1_000_000;
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        base_ts += 250 + ((v & 0x3FF) as i64);
        if (v & 31) == 0 {
            ts_flags[r] = 0;
            ts_buf.push_i64(0);
        } else {
            ts_buf.push_i64(base_ts);
        }
    }
    let col_ts = ArrayData::new_primitive(num_rows, Some(pack_bools_simd(&ts_flags)), ts_buf);

    // Col 2: price (Float64)
    let mut price_flags = vec![1u8; num_rows];
    let mut price_buf = AlignedBuffer::with_capacity(num_rows * 8);
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        if (v & 15) == 7 {
            price_flags[r] = 0;
            price_buf.push_f64(0.0);
        } else {
            let p = 25.0 + ((v & 0x7FFF) as f64) * 0.015625;
            price_buf.push_f64(p);
        }
    }
    let col_price =
        ArrayData::new_primitive(num_rows, Some(pack_bools_simd(&price_flags)), price_buf);

    // Col 3: symbol (Utf8)
    let mut sym_items = Vec::with_capacity(num_rows);
    let mut sym_flags = vec![1u8; num_rows];
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        if (v & 15) == 3 {
            sym_flags[r] = 0;
            sym_items.push("");
        } else {
            sym_items.push(SYMBOLS[(v as usize) % SYMBOLS.len()]);
        }
    }
    let col_sym = build_utf8_array(&sym_items, &sym_flags);

    // Col 4: exchange (Dictionary<Int16, Utf8>)
    let mut exch_flags = vec![1u8; num_rows];
    let mut exch_keys = AlignedBuffer::with_capacity(num_rows * 2);
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        if (v & 31) == 11 {
            exch_flags[r] = 0;
            exch_keys.push_i16(0);
        } else {
            exch_keys.push_i16(((v as usize) % dict_cardinality) as i16);
        }
    }
    let col_exch =
        ArrayData::new_primitive(num_rows, Some(pack_bools_simd(&exch_flags)), exch_keys);

    // Col 5: depth_bids (List<Float64>)
    let mut list_flags = vec![1u8; num_rows];
    let mut list_offs = AlignedBuffer::with_capacity((num_rows + 1) * 4);
    let mut bid_vals = AlignedBuffer::with_capacity(num_rows * 3 * 8);
    let mut bid_cur: i32 = 0;
    list_offs.push_i32(0);
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        if (v & 15) == 5 {
            list_flags[r] = 0;
        } else {
            let cnt = 1 + ((v as usize) & 3);
            for k in 0..cnt {
                bid_vals.push_f64(100.0 + ((k * 3 + (r & 15)) as f64) * 0.125);
            }
            bid_cur += cnt as i32;
        }
        list_offs.push_i32(bid_cur);
    }
    let child_bids = ArrayData::new_primitive(bid_cur as usize, None, bid_vals);
    let col_bids =
        ArrayData::new_list(num_rows, Some(pack_bools_simd(&list_flags)), list_offs, child_bids);

    // Col 6: route_meta (Struct { region: Int32, latency_ms: Float64 })
    let mut struct_flags = vec![1u8; num_rows];
    let mut reg_buf = AlignedBuffer::with_capacity(num_rows * 4);
    let mut lat_flags = vec![1u8; num_rows];
    let mut lat_buf = AlignedBuffer::with_capacity(num_rows * 8);
    for r in 0..num_rows {
        let v = splitmix64(&mut rng);
        if (v & 15) == 9 {
            struct_flags[r] = 0;
        }
        reg_buf.push_i32(((v >> 8) & 7) as i32);
        if (v & 7) == 2 {
            lat_flags[r] = 0;
            lat_buf.push_f64(0.0);
        } else {
            lat_buf.push_f64(0.25 + ((v & 0xFF) as f64) * 0.0625);
        }
    }
    let c_reg = ArrayData::new_primitive(num_rows, None, reg_buf);
    let c_lat = ArrayData::new_primitive(num_rows, Some(pack_bools_simd(&lat_flags)), lat_buf);
    let col_route = ArrayData::new_struct(
        num_rows,
        Some(pack_bools_simd(&struct_flags)),
        vec![c_reg, c_lat],
    );

    RecordBatch {
        num_rows,
        columns: vec![
            col_trade, col_ts, col_price, col_sym, col_exch, col_bids, col_route,
        ],
    }
}

fn run_ipc_pipeline(compress_lz4: bool) -> (AlignedBuffer, u64) {
    let schema = build_telemetry_schema();
    let dict_field = &schema.fields[4];

    let mut writer = IpcStreamWriter::new(compress_lz4);
    writer.write_schema(&schema);

    // Initial DictionaryBatch (6 exchanges)
    let init_flags = [1u8; 6];
    let dict0 = DictionaryBatch {
        dict_id: 101,
        is_delta: false,
        values: build_utf8_array(&INITIAL_EXCHANGES, &init_flags),
    };
    writer.write_dictionary_batch(dict_field, &dict0);

    // Batches 0 & 1 using initial 6-entry dictionary
    let b0 = synthesize_record_batch(0xA100_0001, 768, 6);
    let b1 = synthesize_record_batch(0xA100_0002, 1024, 6);
    writer.write_record_batch(&schema, &b0);
    writer.write_record_batch(&schema, &b1);

    // Delta DictionaryBatch (+4 exchanges -> 10 total)
    let delta_flags = [1u8; 4];
    let dict_delta = DictionaryBatch {
        dict_id: 101,
        is_delta: true,
        values: build_utf8_array(&DELTA_EXCHANGES, &delta_flags),
    };
    writer.write_dictionary_batch(dict_field, &dict_delta);

    // Batches 2 & 3 using expanded 10-entry dictionary
    let b2 = synthesize_record_batch(0xA100_0003, 1024, 10);
    let b3 = synthesize_record_batch(0xA100_0004, 1280, 10);
    writer.write_record_batch(&schema, &b2);
    writer.write_record_batch(&schema, &b3);

    let stream = writer.finish();
    let decoded = read_ipc_stream(stream.as_slice()).expect("valid IPC stream must decode");
    if decoded.batches.len() != 4
        || decoded.schema.fields.len() != 7
        || decoded.dictionaries.dict_len(101) != 10
    {
        core::arch::wasm32::unreachable();
    }

    let wire_hash = xxh3_64(stream.as_slice()) ^ (decoded.total_compressed_body_bytes as u64);
    let analytics_hash = analyze_decoded_stream(&decoded);
    (stream, wire_hash ^ analytics_hash.rotate_left(17))
}

fn run_adversarial_ipc_tests(valid_uncompressed: &[u8], valid_lz4: &[u8]) -> u64 {
    let mut mask: u64 = 0;

    // 1. Bad continuation marker
    let mut bad1 = valid_uncompressed.to_vec();
    bad1[0] = 0xAA;
    let e1 = read_ipc_stream(&bad1).err().expect("bad continuation must fail");
    if e1 != IpcError::BadContinuation {
        core::arch::wasm32::unreachable();
    }
    mask = (mask << 4) | (e1 as u64);

    // 2. Truncated IPC stream
    let e2 = read_ipc_stream(&valid_uncompressed[..48])
        .err()
        .expect("truncated stream must fail");
    if e2 != IpcError::TruncatedStream {
        core::arch::wasm32::unreachable();
    }
    mask = (mask << 4) | (e2 as u64);

    // 3. Direct SIMD128 non-monotonic offset rejection
    let bad_offs: [i32; 9] = [0, 4, 8, 12, 10, 16, 20, 24, 28];
    if validate_offsets_simd(&bad_offs, 8, 64) {
        core::arch::wasm32::unreachable();
    }
    mask = (mask << 4) | 0x6;

    // 4. Corrupted LZ4 compressed body payload -> DecompressFailed or NullCountMismatch
    let mut bad4 = valid_lz4.to_vec();
    let mid = bad4.len() / 2;
    for b in &mut bad4[mid..mid + 16] {
        *b ^= 0xFF;
    }
    let e4 = read_ipc_stream(&bad4)
        .err()
        .expect("corrupted LZ4 payload must fail");
    mask = (mask << 4) | (e4 as u64);

    mask
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_arena();

    // 1. Uncompressed Arrow IPC stream (4,096 rows across 4 batches + delta dictionary)
    let (raw_stream, h_raw) = run_ipc_pipeline(false);

    // 2. LZ4-compressed Arrow IPC stream (real lz4_flex compression on all buffers)
    let (lz4_stream, h_lz4) = run_ipc_pipeline(true);
    if lz4_stream.len() >= raw_stream.len() {
        core::arch::wasm32::unreachable();
    }

    // 3. Adversarial stream & SIMD offset validation rejection suite
    let h_adv = run_adversarial_ipc_tests(raw_stream.as_slice(), lz4_stream.as_slice());

    let mut acc: u64 = 0xCBF2_9CE4_8422_2325;
    acc = (acc ^ h_raw).wrapping_mul(0x100_0000_01B3);
    acc = (acc ^ h_lz4).wrapping_mul(0x100_0000_01B3);
    acc = (acc ^ h_adv).wrapping_mul(0x100_0000_01B3);
    acc = (acc ^ ((raw_stream.len() as u64) << 32 | (lz4_stream.len() as u64)))
        .wrapping_mul(0x100_0000_01B3);
    acc
}
