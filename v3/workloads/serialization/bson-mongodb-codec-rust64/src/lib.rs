#![no_std]

extern crate alloc;

mod alloc_bump;
mod corpus;
mod reader;
mod types;
mod writer;

use core::panic::PanicInfo;
use alloc_bump::reset_heap;
use corpus::{build_rich_bson_doc, build_serde_envelope, splitmix64};
use reader::{decode_document, CStringKeyIndex};
use types::{BsonDocument, BsonError, BsonValue, Decimal128, ObjectId};
use writer::{to_bson_bytes, BsonWriter};
use xxhash_rust::xxh3::xxh3_64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_mongodb_spec_vectors() -> bool {
    // 1. Official MongoDB BSON spec example: {"hello": "world"}
    // \x16\x00\x00\x00\x02hello\x00\x06\x00\x00\x00world\x00\x00
    let mut doc = BsonDocument::new();
    doc.insert("hello", BsonValue::String("world".into()));
    let mut writer = BsonWriter::with_capacity(64);
    if writer.encode_document(&doc).is_err() {
        return false;
    }
    let expected_hello: &[u8] = b"\x16\x00\x00\x00\x02hello\x00\x06\x00\x00\x00world\x00\x00";
    if writer.as_bytes() != expected_hello {
        return false;
    }
    let decoded = match decode_document(expected_hello) {
        Ok(d) => d,
        Err(_) => return false,
    };
    if decoded != doc {
        return false;
    }

    // 2. Official MongoDB BSON spec example: {"BSON": ["awesome", 5.05, 1986]}
    let mut arr_doc = BsonDocument::new();
    arr_doc.insert(
        "BSON",
        BsonValue::Array(alloc::vec![
            BsonValue::String("awesome".into()),
            BsonValue::Double(5.05),
            BsonValue::Int32(1986),
        ]),
    );
    if writer.encode_document(&arr_doc).is_err() {
        return false;
    }
    let expected_bson_arr: &[u8] = b"\x31\x00\x00\x00\x04BSON\x00\x26\x00\x00\x00\x020\x00\x08\x00\x00\x00awesome\x00\x011\x00\x33\x33\x33\x33\x33\x33\x14\x40\x102\x00\xc2\x07\x00\x00\x00\x00";
    if writer.as_bytes() != expected_bson_arr {
        return false;
    }
    if decode_document(expected_bson_arr).ok().as_ref() != Some(&arr_doc) {
        return false;
    }

    // 3. Decimal128 + ObjectId round-trip check
    let oid = ObjectId::from_parts(0x6580_1234, 0x1122334455, 0xABCDEF);
    if oid.timestamp() != 0x6580_1234 {
        return false;
    }
    let dec = match Decimal128::from_scaled_i128(-123456789, -4) {
        Ok(d) => d,
        Err(_) => return false,
    };
    let (sign, exp, coeff) = dec.decode_parts();
    if !sign || exp != -4 || coeff != 123456789 {
        return false;
    }

    // 4. Strict bounds & malformed document rejection
    let bad_len = b"\x20\x00\x00\x00\x02a\x00\x02\x00\x00\x00x\x00\x00";
    if decode_document(bad_len) != Err(BsonError::InvalidDocumentSize) {
        return false;
    }
    let bad_bool = b"\x09\x00\x00\x00\x08b\x00\x02\x00";
    if decode_document(bad_bool) != Err(BsonError::InvalidBoolean(2)) {
        return false;
    }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_mongodb_spec_vectors() {
        return 0xDEAD_0001;
    }

    let mut checksum: u64 = 14695981039346656037;
    let mut rng: u64 = 0x42534F4E_2026_0001;
    let mut writer = BsonWriter::with_capacity(2048);

    for round in 0..32 {
        let doc = build_rich_bson_doc(round, &mut rng);
        if writer.encode_document(&doc).is_err() {
            return 0xDEAD_0002;
        }
        let wire = writer.as_bytes();

        // Build zero-copy CString key index and verify indexed field lookups
        let idx = match CStringKeyIndex::build(wire) {
            Ok(i) => i,
            Err(_) => return 0xDEAD_0003,
        };
        if idx.read_i64("seq_id") != Some(10_000 + (round as i64) * 37) {
            return 0xDEAD_0004;
        }
        if idx.read_str("collection").is_none() {
            return 0xDEAD_0005;
        }

        // Full recursive decode and bit-exact re-encode check
        let decoded = match decode_document(wire) {
            Ok(d) => d,
            Err(_) => return 0xDEAD_0006,
        };
        if decoded != doc {
            return 0xDEAD_0007;
        }

        let mut rt_writer = BsonWriter::with_capacity(wire.len());
        if rt_writer.encode_document(&decoded).is_err() {
            return 0xDEAD_0008;
        }
        if rt_writer.as_bytes() != wire {
            return 0xDEAD_0009;
        }

        checksum ^= xxh3_64(wire);
        checksum = checksum.wrapping_mul(1099511628211);

        // Also exercise Serde BsonSerializer on typed structs
        let env = build_serde_envelope(round, &mut rng);
        let serde_wire = match to_bson_bytes(&env) {
            Ok(b) => b,
            Err(_) => return 0xDEAD_000A,
        };
        let serde_idx = match CStringKeyIndex::build(&serde_wire) {
            Ok(i) => i,
            Err(_) => return 0xDEAD_000B,
        };
        if serde_idx.read_i64("seq_id") != Some(500_000 + round as i64) {
            return 0xDEAD_000C;
        }
        if decode_document(&serde_wire).is_err() {
            return 0xDEAD_000D;
        }

        checksum ^= xxh3_64(&serde_wire) ^ splitmix64(&mut rng);
        checksum = checksum.wrapping_mul(1099511628211);
    }

    checksum
}
