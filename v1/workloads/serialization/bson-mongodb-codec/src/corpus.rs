use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;
use serde::Serialize;

use crate::types::{BinarySubtype, BsonDocument, BsonValue, Decimal128, ObjectId};

#[derive(Serialize)]
pub struct AuditEnvelope {
    pub seq_id: i64,
    pub namespace: String,
    pub active: bool,
    pub latency_ms: f64,
    pub shard_tag: Option<String>,
    pub metrics: MetricSnapshot,
    pub tags: Vec<String>,
}

#[derive(Serialize)]
pub struct MetricSnapshot {
    pub ops_sec: i32,
    pub p99_us: i64,
    pub ratio: f64,
}

#[inline(always)]
pub fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

pub fn build_rich_bson_doc(round: usize, rng: &mut u64) -> BsonDocument {
    let mut root = BsonDocument::new();

    let ts = 1_734_560_000u32 + (round as u32) * 17;
    let oid = ObjectId::from_parts(ts, splitmix64(rng), (round as u32) * 13 + 7);
    root.insert("_id", BsonValue::ObjectId(oid));
    root.insert("seq_id", BsonValue::Int64(10_000 + (round as i64) * 37));
    root.insert("collection", BsonValue::String(format!("ledger.shard_{}", round & 7)));
    root.insert("committed", BsonValue::Boolean((round & 1) == 0));

    let dec = Decimal128::from_scaled_i128(
        ((splitmix64(rng) & 0xFFFF_FFFF) as i128) * if (round & 3) == 0 { -1 } else { 1 },
        -6,
    )
    .unwrap();
    root.insert("settlement_amount", BsonValue::Decimal128(dec));
    root.insert("created_at", BsonValue::UtcDateTime(1_734_560_000_000 + (round as i64) * 1000));
    root.insert(
        "oplog_ts",
        BsonValue::Timestamp {
            increment: (round as u32) + 1,
            timestamp: ts,
        },
    );

    let mut uuid_bytes = [0u8; 16];
    for chunk in uuid_bytes.chunks_mut(8) {
        chunk.copy_from_slice(&splitmix64(rng).to_le_bytes());
    }
    root.insert(
        "trace_uuid",
        BsonValue::Binary {
            subtype: BinarySubtype::Uuid,
            data: uuid_bytes.to_vec(),
        },
    );

    let mut payload_bytes = Vec::with_capacity(24 + (round % 24));
    for i in 0..(24 + (round % 24)) {
        payload_bytes.push((splitmix64(rng) ^ (i as u64)) as u8);
    }
    root.insert(
        "raw_frame",
        BsonValue::Binary {
            subtype: BinarySubtype::UserDefined(0x81),
            data: payload_bytes,
        },
    );

    // Nested subdocument with array of subdocuments
    let mut meta = BsonDocument::new();
    meta.insert("region", BsonValue::String(format!("us-west-{}", round % 3)));
    meta.insert("attempt", BsonValue::Int32((round % 5) as i32));
    meta.insert("weight", BsonValue::Double((round as f64 + 1.5) * 0.125));
    meta.insert("nullable_hint", if (round & 1) == 0 { BsonValue::Null } else { BsonValue::String("pinned".into()) });
    meta.insert(
        "filter",
        BsonValue::Regex {
            pattern: "^shard_[0-9]+$".into(),
            options: "i".into(),
        },
    );

    let mut items = Vec::new();
    for j in 0..(3 + (round % 4)) {
        let mut entry = BsonDocument::new();
        entry.insert("slot", BsonValue::Int32(j as i32));
        entry.insert("delta", BsonValue::Int64(((splitmix64(rng) & 0xFFFF) as i64) - 20000));
        entry.insert("bound_min", BsonValue::MinKey);
        entry.insert("bound_max", BsonValue::MaxKey);
        items.push(BsonValue::Document(entry));
    }
    meta.insert("entries", BsonValue::Array(items));
    root.insert("meta", BsonValue::Document(meta));

    root
}

pub fn build_serde_envelope(round: usize, rng: &mut u64) -> AuditEnvelope {
    AuditEnvelope {
        seq_id: 500_000 + round as i64,
        namespace: format!("prod.events.v{}", 1 + (round & 3)),
        active: (round & 1) == 1,
        latency_ms: (12 + (round % 19)) as f64 * 0.25,
        shard_tag: if (round % 3) == 0 { None } else { Some(format!("s{}", round & 15)) },
        metrics: MetricSnapshot {
            ops_sec: 1200 + (round as i32) * 43,
            p99_us: 800 + ((splitmix64(rng) & 0x3FF) as i64),
            ratio: 0.9925,
        },
        tags: alloc::vec![
            "bson".into(),
            "mongodb".into(),
            format!("r{}", round),
        ],
    }
}
