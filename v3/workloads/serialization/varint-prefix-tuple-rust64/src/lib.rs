#![no_std]

extern crate alloc;

mod alloc_bump;
mod tuple;

use alloc::format;
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::tuple::{compare_slice, decode_tuple, encode_tuple, KeyBuf, TupleElem};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn build_corpus() -> Vec<(u32, Vec<TupleElem>)> {
    let mut rows: Vec<(u32, Vec<TupleElem>)> = Vec::new();

    let edge_ints: &[i64] = &[
        i64::MIN,
        i64::MIN + 1,
        -1_000_000_000_000,
        -65536,
        -65535,
        -256,
        -255,
        -128,
        -1,
        0,
        1,
        127,
        255,
        256,
        65535,
        65536,
        1_000_000_000_000,
        i64::MAX - 1,
        i64::MAX,
    ];

    let edge_floats: &[f64] = &[
        f64::NEG_INFINITY,
        -1.0e120,
        -3.141592653589793,
        -1.0e-120,
        -0.0,
        0.0,
        1.0e-120,
        2.718281828459045,
        1.0e120,
        f64::INFINITY,
    ];

    let namespaces = ["tenant\x00a", "tenant\x00b", "tenant", "tenant-01", "zeta"];

    let mut id: u32 = 0;
    for (ni, ns) in namespaces.iter().enumerate() {
        for (ii, &iv) in edge_ints.iter().enumerate() {
            let fv = edge_floats[(ni * 7 + ii) % edge_floats.len()];
            let mut raw_bytes = Vec::with_capacity(8);
            raw_bytes.push((ni as u8) ^ 0x5A);
            raw_bytes.push(0x00);
            raw_bytes.push((ii as u8).wrapping_mul(17));
            raw_bytes.push(0xFF);
            raw_bytes.push(0x00);

            let nested = TupleElem::Nested(vec![
                if (ii & 3) == 0 {
                    TupleElem::Null
                } else {
                    TupleElem::Utf8(format!("sub-{}", ii % 5))
                },
                TupleElem::Float32((iv as f32) * 0.25),
                TupleElem::Bool((ii & 1) == 0),
            ]);

            let tup = vec![
                TupleElem::Utf8(String::from(*ns)),
                TupleElem::Int(iv),
                TupleElem::Float64(fv),
                TupleElem::Bytes(raw_bytes),
                nested,
            ];
            rows.push((id, tup));
            id += 1;
        }
    }

    // Add duplicate-prefix strings with embedded NULs and UUID keys to stress boundary ordering
    for k in 0..24u32 {
        let mut s = String::from("shard");
        if (k & 1) != 0 {
            s.push('\0');
        }
        s.push_str(&format!("{:02}", (k * 7) % 13));
        let uuid = [
            0x10, 0x20, 0x30, k as u8, 0x00, 0xFF, 0xAA, 0x55,
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, (k ^ 0xA5) as u8,
        ];
        let tup = vec![
            TupleElem::Utf8(s),
            TupleElem::Int(((k as i64) - 12) * 257),
            TupleElem::Float64(((k as f64) - 11.5) * 0.125),
            TupleElem::Uuid(uuid),
        ];
        rows.push((id, tup));
        id += 1;
    }

    // Deterministic Fisher-Yates shuffle before sorting
    let mut rng: u64 = 0x9E37_79B9_7F4A_7C15;
    let n = rows.len();
    for i in (1..n).rev() {
        rng ^= rng >> 12;
        rng ^= rng << 25;
        rng ^= rng >> 27;
        let j = (rng.wrapping_mul(0x2545_F491_4F6C_DD1D) as usize) % (i + 1);
        rows.swap(i, j);
    }
    rows
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let rows = build_corpus();
    let mut encoded: Vec<(u32, KeyBuf)> = Vec::with_capacity(rows.len());

    for (id, tup) in &rows {
        let bytes = encode_tuple(tup);
        // Round-trip decode verification on every key
        let decoded = match decode_tuple(&bytes) {
            Some(d) => d,
            None => return 0xDEAD_0001,
        };
        if compare_slice(tup, &decoded) != core::cmp::Ordering::Equal {
            return 0xDEAD_0002;
        }
        encoded.push((*id, bytes));
    }

    // Sort logical tuples using TupleElem::Ord
    let mut logical_sorted = rows;
    logical_sorted.sort_by(|a, b| compare_slice(&a.1, &b.1));

    // Sort encoded byte keys purely lexicographically
    encoded.sort_by(|a, b| a.1.as_slice().cmp(b.1.as_slice()));

    if logical_sorted.len() != encoded.len() {
        return 0xDEAD_0003;
    }

    let mut digest_buf: Vec<u8> = Vec::with_capacity(8192);
    for i in 0..encoded.len() {
        if logical_sorted[i].0 != encoded[i].0 {
            // Verify logical equivalence in case of exact duplicate keys
            if compare_slice(&logical_sorted[i].1, &decode_tuple(&encoded[i].1).unwrap())
                != core::cmp::Ordering::Equal
            {
                return 0xDEAD_0004;
            }
        }
        digest_buf.extend_from_slice(&encoded[i].0.to_le_bytes());
        digest_buf.extend_from_slice(&(encoded[i].1.len() as u16).to_le_bytes());
        digest_buf.extend_from_slice(&encoded[i].1);
    }

    xxh3_64(&digest_buf)
}
