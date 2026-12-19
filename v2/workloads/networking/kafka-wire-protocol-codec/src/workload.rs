use bytes::BytesMut;
use xxhash_rust::xxh3::xxh3_64;

use crate::protocol::{
    BrokerLog, FetchPartitionReq, FetchRequestV13, FetchResponseV13, FetchTopicReq,
    ProducePartitionData, ProduceRequestV9, ProduceResponseV9, ProduceTopicData, RequestHeaderV2,
    ResponseHeaderV1, API_KEY_FETCH, API_KEY_PRODUCE, ERR_CORRUPT_MESSAGE, ERR_DUPLICATE_SEQUENCE,
    ERR_NONE, FETCH_VERSION_FLEXIBLE, PRODUCE_VERSION_FLEXIBLE,
};
use crate::record_batch::{
    simd_scan_payload, CompressionCodec, Record, RecordBatch, RecordBatchHeader, RecordHeader,
    RECORD_BATCH_MAGIC_V2,
};
use crate::varint::WireCursor;

struct SplitMix64(u64);

impl SplitMix64 {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    fn next_range(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
}

const TOPICS: [(&str, [u8; 16]); 3] = [
    (
        "payments.ledger.v2",
        [
            0x7a, 0x11, 0x42, 0x90, 0x5c, 0x8e, 0x4b, 0x12, 0x99, 0x01, 0xab, 0xcd, 0xef, 0x01,
            0x23, 0x45,
        ],
    ),
    (
        "telemetry.edge.metrics",
        [
            0x3b, 0x22, 0x71, 0x04, 0x88, 0xaa, 0x41, 0x7c, 0xa2, 0x19, 0x55, 0x66, 0x77, 0x88,
            0x99, 0x00,
        ],
    ),
    (
        "orders.matching.events",
        [
            0xe4, 0x9c, 0x15, 0x63, 0x2d, 0x4f, 0x49, 0xee, 0xb0, 0x74, 0x10, 0x20, 0x30, 0x40,
            0x50, 0x60,
        ],
    ),
];

const PARTITIONS_PER_TOPIC: i32 = 4;

fn build_synthetic_batch(
    rng: &mut SplitMix64,
    topic_idx: usize,
    partition: i32,
    producer_id: i64,
    base_sequence: i32,
    base_ts: i64,
    num_records: usize,
    codec: CompressionCodec,
    transactional: bool,
) -> RecordBatch {
    let mut records = Vec::with_capacity(num_records);
    let mut max_ts = base_ts;

    for i in 0..num_records {
        let ts_delta = (i as i64) * 3 + (rng.next_u64() % 11) as i64;
        let ts = base_ts + ts_delta;
        if ts > max_ts {
            max_ts = ts;
        }

        // 1 in 12 records has a null key; 1 in 16 records is a tombstone (null value)
        let key = if (rng.next_u64() % 12) == 0 {
            None
        } else {
            let acct = rng.next_u64() % 100_000;
            Some(format!("acct-{topic_idx:02}-{partition}-{acct:05}").into_bytes())
        };

        let value = if (rng.next_u64() % 16) == 0 {
            None
        } else {
            let region = ["us-east", "eu-west", "ap-south", "us-west"][rng.next_range(4)];
            let amount = (rng.next_u64() % 250_000) as i64 - 5_000;
            let lat_us = 120 + (rng.next_u64() % 9_500);
            let seq_tag = rng.next_u64() & 0xffff_ffff;
            let payload = format!(
                "{{\"topic\":{topic_idx},\"part\":{partition},\"region\":\"{region}\",\"amount\":{amount},\"lat_us\":{lat_us},\"seq\":{seq_tag},\"flags\":\"ok,verified,idempotent\"}}"
            );
            Some(payload.into_bytes())
        };

        let mut headers = Vec::with_capacity(3);
        headers.push(RecordHeader {
            key: "trace-id".to_owned(),
            value: Some(format!("tr-{:016x}", rng.next_u64()).into_bytes()),
        });
        headers.push(RecordHeader {
            key: "schema-ver".to_owned(),
            value: Some(vec![0, 2, (topic_idx as u8) + 1]),
        });
        if (i & 3) == 0 {
            headers.push(RecordHeader {
                key: "null-meta".to_owned(),
                value: None,
            });
        }

        records.push(Record {
            attributes: 0,
            timestamp_delta: ts_delta,
            offset_delta: i as i32,
            key,
            value,
            headers,
        });
    }

    let mut attributes = codec as i16;
    if transactional {
        attributes |= 1 << 4;
    }

    RecordBatch {
        header: RecordBatchHeader {
            base_offset: 0,
            batch_length: 0,
            partition_leader_epoch: -1,
            magic: RECORD_BATCH_MAGIC_V2,
            crc: 0,
            attributes,
            last_offset_delta: (num_records as i32) - 1,
            base_timestamp: base_ts,
            max_timestamp: max_ts,
            producer_id,
            producer_epoch: 1,
            base_sequence,
            records_count: num_records as i32,
        },
        records,
    }
}

pub fn run_kafka_benchmark() -> u64 {
    let mut rng = SplitMix64(0x4b41_464b_4156_3239); // "KAFKAV29"
    let mut broker = BrokerLog::new();
    for (name, tid) in &TOPICS {
        broker.register_topic(name, *tid, PARTITIONS_PER_TOPIC);
    }

    let mut digest = 0xcbf2_9ce4_8422_2325u64;
    let mut corr_id = 1000i32;

    // Track per-(topic, partition) producer sequence numbers
    let mut next_seq = [[0i32; PARTITIONS_PER_TOPIC as usize]; TOPICS.len()];
    let mut base_ts = 1_735_000_000_000i64;

    // 1. Produce phase: 22 multi-topic ProduceRequest v9 wire frames (mix of uncompressed + LZ4)
    let rounds = 22usize;
    let mut saved_duplicate_frame: Option<Vec<u8>> = None;

    for round in 0..rounds {
        let mut topic_data = Vec::with_capacity(TOPICS.len());
        for (t_idx, (t_name, _)) in TOPICS.iter().enumerate() {
            let mut partitions = Vec::with_capacity(PARTITIONS_PER_TOPIC as usize);
            for p in 0..PARTITIONS_PER_TOPIC {
                let mut wire = BytesMut::new();
                // Pack 2 RecordBatches per partition per ProduceRequest
                for sub in 0..2 {
                    let num_recs = 10 + ((round + t_idx + p as usize + sub) % 9);
                    let codec = if ((round + p as usize + sub) & 1) == 0 {
                        CompressionCodec::Lz4
                    } else {
                        CompressionCodec::None
                    };
                    let transactional = ((round + t_idx) % 5) == 0;
                    let pid = 4200 + (t_idx as i64) * 10 + (p as i64);
                    let seq = next_seq[t_idx][p as usize];
                    next_seq[t_idx][p as usize] = seq + num_recs as i32;

                    let batch = build_synthetic_batch(
                        &mut rng,
                        t_idx,
                        p,
                        pid,
                        seq,
                        base_ts,
                        num_recs,
                        codec,
                        transactional,
                    );
                    let crc = batch.encode(&mut wire).expect("encode batch");
                    digest ^= (crc as u64).wrapping_mul(0x9e37_79b9_7f4a_7c15);
                    base_ts += 25;
                }
                partitions.push(ProducePartitionData {
                    index: p,
                    records_wire: Some(wire.to_vec()),
                    tagged_fields: vec![(0, vec![round as u8, p as u8])],
                });
            }
            topic_data.push(ProduceTopicData {
                name: (*t_name).to_owned(),
                partitions,
                tagged_fields: Vec::new(),
            });
        }

        let req_hdr = RequestHeaderV2 {
            api_key: API_KEY_PRODUCE,
            api_version: PRODUCE_VERSION_FLEXIBLE,
            correlation_id: corr_id,
            client_id: Some("glorp-kafka-producer-01".to_owned()),
            tagged_fields: vec![(1, b"rack-a".to_vec())],
        };
        corr_id += 1;

        let req = ProduceRequestV9 {
            transactional_id: if (round % 4) == 0 {
                Some("txn-payments-west-1".to_owned())
            } else {
                None
            },
            acks: -1,
            timeout_ms: 30_000,
            topic_data,
            tagged_fields: Vec::new(),
        };

        let req_frame = req.encode_frame(&req_hdr);
        if round == 7 {
            saved_duplicate_frame = Some(req_frame.to_vec());
        }
        digest = digest.rotate_left(7) ^ xxh3_64(&req_frame);

        // Broker decodes ProduceRequest v9 wire frame, verifies every CRC32C, appends to log
        let (dec_hdr, dec_req) = ProduceRequestV9::decode_frame(&req_frame).expect("decode produce");
        let resp = broker.handle_produce(&dec_req);
        let resp_hdr = ResponseHeaderV1 {
            correlation_id: dec_hdr.correlation_id,
            tagged_fields: Vec::new(),
        };
        let resp_frame = resp.encode_frame(&resp_hdr);

        // Client decodes ProduceResponse v9 wire frame
        let (dec_resp_hdr, dec_resp) =
            ProduceResponseV9::decode_frame(&resp_frame).expect("decode produce resp");
        assert_eq!(dec_resp_hdr.correlation_id, req_hdr.correlation_id);
        for tr in &dec_resp.responses {
            for pr in &tr.partitions {
                assert_eq!(pr.error_code, ERR_NONE);
                digest = digest
                    .wrapping_mul(0x100000001b3)
                    .wrapping_add(pr.base_offset as u64);
            }
        }
    }

    // 2. Negative validation: replay saved frame -> idempotent broker MUST return ERR_DUPLICATE_SEQUENCE
    if let Some(dup_frame) = saved_duplicate_frame {
        let (_, dup_req) = ProduceRequestV9::decode_frame(&dup_frame).expect("decode dup");
        let dup_resp = broker.handle_produce(&dup_req);
        let mut dup_hits = 0u64;
        for tr in &dup_resp.responses {
            for pr in &tr.partitions {
                if pr.error_code == ERR_DUPLICATE_SEQUENCE {
                    dup_hits += 1;
                }
            }
        }
        assert!(dup_hits > 0);
        digest ^= dup_hits.wrapping_mul(0x517c_c1b7_2722_0a95);
    }

    // 3. Negative validation: tamper 1 byte inside an encoded RecordBatch -> MUST fail CRC32C
    {
        let batch = build_synthetic_batch(
            &mut rng,
            0,
            0,
            9999,
            0,
            base_ts,
            6,
            CompressionCodec::Lz4,
            false,
        );
        let mut bad_wire = BytesMut::new();
        batch.encode(&mut bad_wire).expect("encode tamper");
        let mid = bad_wire.len() - 4;
        bad_wire[mid] ^= 0x5a;

        let req_hdr = RequestHeaderV2 {
            api_key: API_KEY_PRODUCE,
            api_version: PRODUCE_VERSION_FLEXIBLE,
            correlation_id: corr_id,
            client_id: None, // exercise null client_id
            tagged_fields: Vec::new(),
        };
        corr_id += 1;

        let bad_req = ProduceRequestV9 {
            transactional_id: None,
            acks: -1,
            timeout_ms: 5_000,
            topic_data: vec![ProduceTopicData {
                name: TOPICS[0].0.to_owned(),
                partitions: vec![ProducePartitionData {
                    index: 0,
                    records_wire: Some(bad_wire.to_vec()),
                    tagged_fields: Vec::new(),
                }],
                tagged_fields: Vec::new(),
            }],
            tagged_fields: Vec::new(),
        };
        let frame = bad_req.encode_frame(&req_hdr);
        let (_, dec) = ProduceRequestV9::decode_frame(&frame).expect("decode bad frame");
        let resp = broker.handle_produce(&dec);
        assert_eq!(resp.responses[0].partitions[0].error_code, ERR_CORRUPT_MESSAGE);
        digest ^= (broker.rejected_crc_batches as u64).wrapping_mul(0x94d0_49bb_1331_11eb);
    }

    // 4. Fetch phase: consumer polls all topics/partitions in chunked FetchRequest v13 windows
    let mut consumer_offsets = [[0i64; PARTITIONS_PER_TOPIC as usize]; TOPICS.len()];
    let mut total_fetched_records = 0u64;
    let mut total_tombstones = 0u64;
    let mut total_delims = 0u64;

    loop {
        let mut fetch_topics = Vec::with_capacity(TOPICS.len());
        for (t_idx, (_, tid)) in TOPICS.iter().enumerate() {
            let mut parts = Vec::with_capacity(PARTITIONS_PER_TOPIC as usize);
            for p in 0..PARTITIONS_PER_TOPIC {
                parts.push(FetchPartitionReq {
                    partition: p,
                    current_leader_epoch: 7,
                    fetch_offset: consumer_offsets[t_idx][p as usize],
                    last_fetched_epoch: -1,
                    log_start_offset: 0,
                    partition_max_bytes: 16 * 1024,
                });
            }
            fetch_topics.push(FetchTopicReq {
                topic_id: *tid,
                partitions: parts,
            });
        }

        let req_hdr = RequestHeaderV2 {
            api_key: API_KEY_FETCH,
            api_version: FETCH_VERSION_FLEXIBLE,
            correlation_id: corr_id,
            client_id: Some("glorp-kafka-consumer-group-a".to_owned()),
            tagged_fields: Vec::new(),
        };
        corr_id += 1;

        let fetch_req = FetchRequestV13 {
            replica_id: -1,
            max_wait_ms: 250,
            min_bytes: 1,
            max_bytes: 96 * 1024,
            isolation_level: 1,
            session_id: 77,
            session_epoch: 3,
            topics: fetch_topics,
            rack_id: "az-us-west-2a".to_owned(),
            tagged_fields: Vec::new(),
        };

        let req_frame = fetch_req.encode_frame(&req_hdr);
        let (dec_hdr, dec_req) = FetchRequestV13::decode_frame(&req_frame).expect("decode fetch");
        let resp = broker.handle_fetch(&dec_req);
        let resp_hdr = ResponseHeaderV1 {
            correlation_id: dec_hdr.correlation_id,
            tagged_fields: Vec::new(),
        };
        let resp_frame = resp.encode_frame(&resp_hdr);
        digest = digest.rotate_left(11) ^ xxh3_64(&resp_frame);

        let (_, dec_resp) = FetchResponseV13::decode_frame(&resp_frame).expect("decode fetch resp");
        let mut progressed = false;

        for (t_idx, tr) in dec_resp.responses.iter().enumerate() {
            for pr in &tr.partitions {
                assert_eq!(pr.error_code, ERR_NONE);
                let Some(raw) = pr.records_wire.as_deref() else {
                    continue;
                };
                let mut cur = WireCursor::new(raw);
                while cur.remaining() > 0 {
                    let batch = RecordBatch::decode(&mut cur).expect("consumer crc32c decode");
                    if batch.header.is_transactional() {
                        digest = digest.wrapping_add(0x1357_9bdf);
                    }
                    if batch.header.is_control() {
                        digest = digest.wrapping_add(0x2468_ace0);
                    }
                    let next_off = batch.header.base_offset + batch.records.len() as i64;
                    if next_off > consumer_offsets[t_idx][pr.partition_index as usize] {
                        consumer_offsets[t_idx][pr.partition_index as usize] = next_off;
                        progressed = true;
                    }
                    for rec in &batch.records {
                        total_fetched_records += 1;
                        if let Some(val) = rec.value.as_deref() {
                            let (delims, simd_h) = simd_scan_payload(val);
                            total_delims += delims as u64;
                            digest ^= simd_h.rotate_left((rec.offset_delta as u32) & 31);
                        } else {
                            total_tombstones += 1;
                        }
                        if let Some(key) = rec.key.as_deref() {
                            digest = digest.wrapping_add(xxh3_64(key));
                        }
                        digest = digest.wrapping_add(rec.headers.len() as u64);
                    }
                }
            }
        }

        if !progressed {
            break;
        }
    }

    assert_eq!(total_fetched_records, broker.total_appended_records);
    digest = digest
        .wrapping_mul(0x9e37_79b9_7f4a_7c15)
        ^ total_fetched_records
        ^ (total_tombstones << 20)
        ^ (total_delims << 32)
        ^ ((broker.duplicate_seq_batches as u64) << 48);

    digest
}
