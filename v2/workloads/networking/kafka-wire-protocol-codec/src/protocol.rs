use std::collections::BTreeMap;

use bytes::{BufMut, BytesMut};

use crate::record_batch::RecordBatch;
use crate::varint::{
    put_compact_array_len, put_compact_nullable_bytes, put_compact_nullable_string,
    put_compact_string, put_nullable_string, put_tagged_fields, CodecError, CodecResult,
    WireCursor,
};

pub const API_KEY_PRODUCE: i16 = 0;
pub const API_KEY_FETCH: i16 = 1;
pub const PRODUCE_VERSION_FLEXIBLE: i16 = 9;
pub const FETCH_VERSION_FLEXIBLE: i16 = 13;

pub const ERR_NONE: i16 = 0;
pub const ERR_CORRUPT_MESSAGE: i16 = 2;
pub const ERR_UNKNOWN_TOPIC_OR_PARTITION: i16 = 3;
pub const ERR_OUT_OF_ORDER_SEQUENCE: i16 = 45;
pub const ERR_DUPLICATE_SEQUENCE: i16 = 46;

#[derive(Debug, Clone)]
pub struct RequestHeaderV2 {
    pub api_key: i16,
    pub api_version: i16,
    pub correlation_id: i32,
    pub client_id: Option<String>,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

impl RequestHeaderV2 {
    pub fn encode(&self, out: &mut BytesMut) {
        out.put_i16(self.api_key);
        out.put_i16(self.api_version);
        out.put_i32(self.correlation_id);
        put_nullable_string(out, self.client_id.as_deref());
        put_tagged_fields(out, &self.tagged_fields);
    }

    pub fn decode(cur: &mut WireCursor<'_>) -> CodecResult<Self> {
        Ok(Self {
            api_key: cur.read_i16()?,
            api_version: cur.read_i16()?,
            correlation_id: cur.read_i32()?,
            client_id: cur.read_nullable_string()?,
            tagged_fields: cur.read_tagged_fields()?,
        })
    }
}

#[derive(Debug, Clone)]
pub struct ResponseHeaderV1 {
    pub correlation_id: i32,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

impl ResponseHeaderV1 {
    pub fn encode(&self, out: &mut BytesMut) {
        out.put_i32(self.correlation_id);
        put_tagged_fields(out, &self.tagged_fields);
    }

    pub fn decode(cur: &mut WireCursor<'_>) -> CodecResult<Self> {
        Ok(Self {
            correlation_id: cur.read_i32()?,
            tagged_fields: cur.read_tagged_fields()?,
        })
    }
}

// =========================================================================
// Produce API v9 (KIP-482 flexible encoding)
// =========================================================================

#[derive(Debug, Clone)]
pub struct ProducePartitionData {
    pub index: i32,
    pub records_wire: Option<Vec<u8>>,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

#[derive(Debug, Clone)]
pub struct ProduceTopicData {
    pub name: String,
    pub partitions: Vec<ProducePartitionData>,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

#[derive(Debug, Clone)]
pub struct ProduceRequestV9 {
    pub transactional_id: Option<String>,
    pub acks: i16,
    pub timeout_ms: i32,
    pub topic_data: Vec<ProduceTopicData>,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

impl ProduceRequestV9 {
    pub fn encode_frame(&self, header: &RequestHeaderV2) -> BytesMut {
        let mut payload = BytesMut::with_capacity(4096);
        header.encode(&mut payload);
        put_compact_nullable_string(&mut payload, self.transactional_id.as_deref());
        payload.put_i16(self.acks);
        payload.put_i32(self.timeout_ms);
        put_compact_array_len(&mut payload, Some(self.topic_data.len()));
        for td in &self.topic_data {
            put_compact_string(&mut payload, &td.name);
            put_compact_array_len(&mut payload, Some(td.partitions.len()));
            for pd in &td.partitions {
                payload.put_i32(pd.index);
                put_compact_nullable_bytes(&mut payload, pd.records_wire.as_deref());
                put_tagged_fields(&mut payload, &pd.tagged_fields);
            }
            put_tagged_fields(&mut payload, &td.tagged_fields);
        }
        put_tagged_fields(&mut payload, &self.tagged_fields);

        let mut frame = BytesMut::with_capacity(4 + payload.len());
        frame.put_i32(payload.len() as i32);
        frame.put_slice(&payload);
        frame
    }

    pub fn decode_frame(frame: &[u8]) -> CodecResult<(RequestHeaderV2, Self)> {
        let mut cur = WireCursor::new(frame);
        let msg_len = cur.read_i32()?;
        if msg_len < 0 || msg_len as usize != cur.remaining() {
            return Err(CodecError::InvalidLength(msg_len as i64));
        }
        let header = RequestHeaderV2::decode(&mut cur)?;
        if header.api_key != API_KEY_PRODUCE {
            return Err(CodecError::UnsupportedApiKey(header.api_key));
        }
        if header.api_version != PRODUCE_VERSION_FLEXIBLE {
            return Err(CodecError::UnsupportedApiVersion(header.api_version));
        }
        let transactional_id = cur.read_compact_nullable_string()?;
        let acks = cur.read_i16()?;
        let timeout_ms = cur.read_i32()?;
        let topic_count = cur.read_compact_array_len()?.unwrap_or(0);
        let mut topic_data = Vec::with_capacity(topic_count);
        for _ in 0..topic_count {
            let name = cur.read_compact_string()?;
            let part_count = cur.read_compact_array_len()?.unwrap_or(0);
            let mut partitions = Vec::with_capacity(part_count);
            for _ in 0..part_count {
                let index = cur.read_i32()?;
                let records_wire = cur.read_compact_nullable_bytes()?.map(|s| s.to_vec());
                let tagged_fields = cur.read_tagged_fields()?;
                partitions.push(ProducePartitionData {
                    index,
                    records_wire,
                    tagged_fields,
                });
            }
            let tagged_fields = cur.read_tagged_fields()?;
            topic_data.push(ProduceTopicData {
                name,
                partitions,
                tagged_fields,
            });
        }
        let tagged_fields = cur.read_tagged_fields()?;
        Ok((
            header,
            Self {
                transactional_id,
                acks,
                timeout_ms,
                topic_data,
                tagged_fields,
            },
        ))
    }
}

#[derive(Debug, Clone)]
pub struct ProducePartitionResponse {
    pub index: i32,
    pub error_code: i16,
    pub base_offset: i64,
    pub log_append_time_ms: i64,
    pub log_start_offset: i64,
    pub record_errors: Vec<(i32, Option<String>)>,
    pub error_message: Option<String>,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

#[derive(Debug, Clone)]
pub struct ProduceTopicResponse {
    pub name: String,
    pub partitions: Vec<ProducePartitionResponse>,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

#[derive(Debug, Clone)]
pub struct ProduceResponseV9 {
    pub responses: Vec<ProduceTopicResponse>,
    pub throttle_time_ms: i32,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

impl ProduceResponseV9 {
    pub fn encode_frame(&self, header: &ResponseHeaderV1) -> BytesMut {
        let mut payload = BytesMut::with_capacity(1024);
        header.encode(&mut payload);
        put_compact_array_len(&mut payload, Some(self.responses.len()));
        for tr in &self.responses {
            put_compact_string(&mut payload, &tr.name);
            put_compact_array_len(&mut payload, Some(tr.partitions.len()));
            for pr in &tr.partitions {
                payload.put_i32(pr.index);
                payload.put_i16(pr.error_code);
                payload.put_i64(pr.base_offset);
                payload.put_i64(pr.log_append_time_ms);
                payload.put_i64(pr.log_start_offset);
                put_compact_array_len(&mut payload, Some(pr.record_errors.len()));
                for (batch_idx, msg) in &pr.record_errors {
                    payload.put_i32(*batch_idx);
                    put_compact_nullable_string(&mut payload, msg.as_deref());
                    put_tagged_fields(&mut payload, &[]);
                }
                put_compact_nullable_string(&mut payload, pr.error_message.as_deref());
                put_tagged_fields(&mut payload, &pr.tagged_fields);
            }
            put_tagged_fields(&mut payload, &tr.tagged_fields);
        }
        payload.put_i32(self.throttle_time_ms);
        put_tagged_fields(&mut payload, &self.tagged_fields);

        let mut frame = BytesMut::with_capacity(4 + payload.len());
        frame.put_i32(payload.len() as i32);
        frame.put_slice(&payload);
        frame
    }

    pub fn decode_frame(frame: &[u8]) -> CodecResult<(ResponseHeaderV1, Self)> {
        let mut cur = WireCursor::new(frame);
        let msg_len = cur.read_i32()?;
        if msg_len < 0 || msg_len as usize != cur.remaining() {
            return Err(CodecError::InvalidLength(msg_len as i64));
        }
        let header = ResponseHeaderV1::decode(&mut cur)?;
        let topic_count = cur.read_compact_array_len()?.unwrap_or(0);
        let mut responses = Vec::with_capacity(topic_count);
        for _ in 0..topic_count {
            let name = cur.read_compact_string()?;
            let part_count = cur.read_compact_array_len()?.unwrap_or(0);
            let mut partitions = Vec::with_capacity(part_count);
            for _ in 0..part_count {
                let index = cur.read_i32()?;
                let error_code = cur.read_i16()?;
                let base_offset = cur.read_i64()?;
                let log_append_time_ms = cur.read_i64()?;
                let log_start_offset = cur.read_i64()?;
                let err_cnt = cur.read_compact_array_len()?.unwrap_or(0);
                let mut record_errors = Vec::with_capacity(err_cnt);
                for _ in 0..err_cnt {
                    let b_idx = cur.read_i32()?;
                    let b_msg = cur.read_compact_nullable_string()?;
                    let _ = cur.read_tagged_fields()?;
                    record_errors.push((b_idx, b_msg));
                }
                let error_message = cur.read_compact_nullable_string()?;
                let tagged_fields = cur.read_tagged_fields()?;
                partitions.push(ProducePartitionResponse {
                    index,
                    error_code,
                    base_offset,
                    log_append_time_ms,
                    log_start_offset,
                    record_errors,
                    error_message,
                    tagged_fields,
                });
            }
            let tagged_fields = cur.read_tagged_fields()?;
            responses.push(ProduceTopicResponse {
                name,
                partitions,
                tagged_fields,
            });
        }
        let throttle_time_ms = cur.read_i32()?;
        let tagged_fields = cur.read_tagged_fields()?;
        Ok((
            header,
            Self {
                responses,
                throttle_time_ms,
                tagged_fields,
            },
        ))
    }
}

// =========================================================================
// Fetch API v13 (KIP-516 Topic IDs + KIP-482 flexible encoding)
// =========================================================================

#[derive(Debug, Clone)]
pub struct FetchPartitionReq {
    pub partition: i32,
    pub current_leader_epoch: i32,
    pub fetch_offset: i64,
    pub last_fetched_epoch: i32,
    pub log_start_offset: i64,
    pub partition_max_bytes: i32,
}

#[derive(Debug, Clone)]
pub struct FetchTopicReq {
    pub topic_id: [u8; 16],
    pub partitions: Vec<FetchPartitionReq>,
}

#[derive(Debug, Clone)]
pub struct FetchRequestV13 {
    pub replica_id: i32,
    pub max_wait_ms: i32,
    pub min_bytes: i32,
    pub max_bytes: i32,
    pub isolation_level: i8,
    pub session_id: i32,
    pub session_epoch: i32,
    pub topics: Vec<FetchTopicReq>,
    pub rack_id: String,
    pub tagged_fields: Vec<(u32, Vec<u8>)>,
}

impl FetchRequestV13 {
    pub fn encode_frame(&self, header: &RequestHeaderV2) -> BytesMut {
        let mut payload = BytesMut::with_capacity(512);
        header.encode(&mut payload);
        payload.put_i32(self.replica_id);
        payload.put_i32(self.max_wait_ms);
        payload.put_i32(self.min_bytes);
        payload.put_i32(self.max_bytes);
        payload.put_i8(self.isolation_level);
        payload.put_i32(self.session_id);
        payload.put_i32(self.session_epoch);
        put_compact_array_len(&mut payload, Some(self.topics.len()));
        for t in &self.topics {
            payload.put_slice(&t.topic_id);
            put_compact_array_len(&mut payload, Some(t.partitions.len()));
            for p in &t.partitions {
                payload.put_i32(p.partition);
                payload.put_i32(p.current_leader_epoch);
                payload.put_i64(p.fetch_offset);
                payload.put_i32(p.last_fetched_epoch);
                payload.put_i64(p.log_start_offset);
                payload.put_i32(p.partition_max_bytes);
                put_tagged_fields(&mut payload, &[]);
            }
            put_tagged_fields(&mut payload, &[]);
        }
        // forgotten_topics_data (empty compact array)
        put_compact_array_len(&mut payload, Some(0));
        put_compact_string(&mut payload, &self.rack_id);
        put_tagged_fields(&mut payload, &self.tagged_fields);

        let mut frame = BytesMut::with_capacity(4 + payload.len());
        frame.put_i32(payload.len() as i32);
        frame.put_slice(&payload);
        frame
    }

    pub fn decode_frame(frame: &[u8]) -> CodecResult<(RequestHeaderV2, Self)> {
        let mut cur = WireCursor::new(frame);
        let msg_len = cur.read_i32()?;
        if msg_len < 0 || msg_len as usize != cur.remaining() {
            return Err(CodecError::InvalidLength(msg_len as i64));
        }
        let header = RequestHeaderV2::decode(&mut cur)?;
        if header.api_key != API_KEY_FETCH {
            return Err(CodecError::UnsupportedApiKey(header.api_key));
        }
        if header.api_version != FETCH_VERSION_FLEXIBLE {
            return Err(CodecError::UnsupportedApiVersion(header.api_version));
        }
        let replica_id = cur.read_i32()?;
        let max_wait_ms = cur.read_i32()?;
        let min_bytes = cur.read_i32()?;
        let max_bytes = cur.read_i32()?;
        let isolation_level = cur.read_i8()?;
        let session_id = cur.read_i32()?;
        let session_epoch = cur.read_i32()?;
        let topic_count = cur.read_compact_array_len()?.unwrap_or(0);
        let mut topics = Vec::with_capacity(topic_count);
        for _ in 0..topic_count {
            let topic_id = cur.read_uuid()?;
            let part_count = cur.read_compact_array_len()?.unwrap_or(0);
            let mut partitions = Vec::with_capacity(part_count);
            for _ in 0..part_count {
                let partition = cur.read_i32()?;
                let current_leader_epoch = cur.read_i32()?;
                let fetch_offset = cur.read_i64()?;
                let last_fetched_epoch = cur.read_i32()?;
                let log_start_offset = cur.read_i64()?;
                let partition_max_bytes = cur.read_i32()?;
                let _ = cur.read_tagged_fields()?;
                partitions.push(FetchPartitionReq {
                    partition,
                    current_leader_epoch,
                    fetch_offset,
                    last_fetched_epoch,
                    log_start_offset,
                    partition_max_bytes,
                });
            }
            let _ = cur.read_tagged_fields()?;
            topics.push(FetchTopicReq {
                topic_id,
                partitions,
            });
        }
        let forgotten = cur.read_compact_array_len()?.unwrap_or(0);
        for _ in 0..forgotten {
            let _ = cur.read_uuid()?;
            let p_cnt = cur.read_compact_array_len()?.unwrap_or(0);
            for _ in 0..p_cnt {
                let _ = cur.read_i32()?;
            }
            let _ = cur.read_tagged_fields()?;
        }
        let rack_id = cur.read_compact_string()?;
        let tagged_fields = cur.read_tagged_fields()?;
        Ok((
            header,
            Self {
                replica_id,
                max_wait_ms,
                min_bytes,
                max_bytes,
                isolation_level,
                session_id,
                session_epoch,
                topics,
                rack_id,
                tagged_fields,
            },
        ))
    }
}

#[derive(Debug, Clone)]
pub struct FetchPartitionResp {
    pub partition_index: i32,
    pub error_code: i16,
    pub high_watermark: i64,
    pub last_stable_offset: i64,
    pub log_start_offset: i64,
    pub preferred_read_replica: i32,
    pub records_wire: Option<Vec<u8>>,
}

#[derive(Debug, Clone)]
pub struct FetchTopicResp {
    pub topic_id: [u8; 16],
    pub partitions: Vec<FetchPartitionResp>,
}

#[derive(Debug, Clone)]
pub struct FetchResponseV13 {
    pub throttle_time_ms: i32,
    pub error_code: i16,
    pub session_id: i32,
    pub responses: Vec<FetchTopicResp>,
}

impl FetchResponseV13 {
    pub fn encode_frame(&self, header: &ResponseHeaderV1) -> BytesMut {
        let mut payload = BytesMut::with_capacity(4096);
        header.encode(&mut payload);
        payload.put_i32(self.throttle_time_ms);
        payload.put_i16(self.error_code);
        payload.put_i32(self.session_id);
        put_compact_array_len(&mut payload, Some(self.responses.len()));
        for tr in &self.responses {
            payload.put_slice(&tr.topic_id);
            put_compact_array_len(&mut payload, Some(tr.partitions.len()));
            for pr in &tr.partitions {
                payload.put_i32(pr.partition_index);
                payload.put_i16(pr.error_code);
                payload.put_i64(pr.high_watermark);
                payload.put_i64(pr.last_stable_offset);
                payload.put_i64(pr.log_start_offset);
                // aborted_transactions (empty compact array)
                put_compact_array_len(&mut payload, Some(0));
                payload.put_i32(pr.preferred_read_replica);
                put_compact_nullable_bytes(&mut payload, pr.records_wire.as_deref());
                put_tagged_fields(&mut payload, &[]);
            }
            put_tagged_fields(&mut payload, &[]);
        }
        put_tagged_fields(&mut payload, &[]);

        let mut frame = BytesMut::with_capacity(4 + payload.len());
        frame.put_i32(payload.len() as i32);
        frame.put_slice(&payload);
        frame
    }

    pub fn decode_frame(frame: &[u8]) -> CodecResult<(ResponseHeaderV1, Self)> {
        let mut cur = WireCursor::new(frame);
        let msg_len = cur.read_i32()?;
        if msg_len < 0 || msg_len as usize != cur.remaining() {
            return Err(CodecError::InvalidLength(msg_len as i64));
        }
        let header = ResponseHeaderV1::decode(&mut cur)?;
        let throttle_time_ms = cur.read_i32()?;
        let error_code = cur.read_i16()?;
        let session_id = cur.read_i32()?;
        let topic_count = cur.read_compact_array_len()?.unwrap_or(0);
        let mut responses = Vec::with_capacity(topic_count);
        for _ in 0..topic_count {
            let topic_id = cur.read_uuid()?;
            let part_count = cur.read_compact_array_len()?.unwrap_or(0);
            let mut partitions = Vec::with_capacity(part_count);
            for _ in 0..part_count {
                let partition_index = cur.read_i32()?;
                let error_code = cur.read_i16()?;
                let high_watermark = cur.read_i64()?;
                let last_stable_offset = cur.read_i64()?;
                let log_start_offset = cur.read_i64()?;
                let aborted_cnt = cur.read_compact_array_len()?.unwrap_or(0);
                for _ in 0..aborted_cnt {
                    let _ = cur.read_i64()?;
                    let _ = cur.read_i64()?;
                    let _ = cur.read_tagged_fields()?;
                }
                let preferred_read_replica = cur.read_i32()?;
                let records_wire = cur.read_compact_nullable_bytes()?.map(|s| s.to_vec());
                let _ = cur.read_tagged_fields()?;
                partitions.push(FetchPartitionResp {
                    partition_index,
                    error_code,
                    high_watermark,
                    last_stable_offset,
                    log_start_offset,
                    preferred_read_replica,
                    records_wire,
                });
            }
            let _ = cur.read_tagged_fields()?;
            responses.push(FetchTopicResp {
                topic_id,
                partitions,
            });
        }
        let _ = cur.read_tagged_fields()?;
        Ok((
            header,
            Self {
                throttle_time_ms,
                error_code,
                session_id,
                responses,
            },
        ))
    }
}

// =========================================================================
// In-Memory Broker Log Partition Store
// =========================================================================

#[derive(Default)]
struct PartitionLog {
    next_offset: i64,
    leader_epoch: i32,
    batches: Vec<(i64, i64, Vec<u8>)>, // (base_offset, last_offset, re-encoded wire bytes)
    producer_next_seq: BTreeMap<i64, i32>,
}

pub struct BrokerLog {
    topic_ids: BTreeMap<String, [u8; 16]>,
    id_to_name: BTreeMap<[u8; 16], String>,
    partitions: BTreeMap<(String, i32), PartitionLog>,
    pub rejected_crc_batches: u32,
    pub duplicate_seq_batches: u32,
    pub total_appended_records: u64,
}

impl BrokerLog {
    pub fn new() -> Self {
        Self {
            topic_ids: BTreeMap::new(),
            id_to_name: BTreeMap::new(),
            partitions: BTreeMap::new(),
            rejected_crc_batches: 0,
            duplicate_seq_batches: 0,
            total_appended_records: 0,
        }
    }

    pub fn register_topic(&mut self, name: &str, topic_id: [u8; 16], num_partitions: i32) {
        self.topic_ids.insert(name.to_owned(), topic_id);
        self.id_to_name.insert(topic_id, name.to_owned());
        for p in 0..num_partitions {
            self.partitions.insert(
                (name.to_owned(), p),
                PartitionLog {
                    next_offset: 0,
                    leader_epoch: 7,
                    batches: Vec::new(),
                    producer_next_seq: BTreeMap::new(),
                },
            );
        }
    }

    pub fn handle_produce(&mut self, req: &ProduceRequestV9) -> ProduceResponseV9 {
        let mut topic_resps = Vec::with_capacity(req.topic_data.len());
        for td in &req.topic_data {
            let mut part_resps = Vec::with_capacity(td.partitions.len());
            for pd in &td.partitions {
                let key = (td.name.clone(), pd.index);
                let Some(plog) = self.partitions.get_mut(&key) else {
                    part_resps.push(ProducePartitionResponse {
                        index: pd.index,
                        error_code: ERR_UNKNOWN_TOPIC_OR_PARTITION,
                        base_offset: -1,
                        log_append_time_ms: -1,
                        log_start_offset: -1,
                        record_errors: Vec::new(),
                        error_message: Some("unknown partition".to_owned()),
                        tagged_fields: Vec::new(),
                    });
                    continue;
                };

                let Some(raw_bytes) = pd.records_wire.as_deref() else {
                    part_resps.push(ProducePartitionResponse {
                        index: pd.index,
                        error_code: ERR_NONE,
                        base_offset: plog.next_offset,
                        log_append_time_ms: -1,
                        log_start_offset: 0,
                        record_errors: Vec::new(),
                        error_message: None,
                        tagged_fields: Vec::new(),
                    });
                    continue;
                };

                let mut cur = WireCursor::new(raw_bytes);
                let assigned_first_offset = plog.next_offset;
                let mut err_code = ERR_NONE;
                let mut err_msg: Option<String> = None;
                let mut rec_errs = Vec::new();
                let mut batch_idx = 0i32;

                while cur.remaining() > 0 {
                    match RecordBatch::decode(&mut cur) {
                        Ok(mut batch) => {
                            // Idempotent producer sequence validation
                            if batch.header.producer_id >= 0 && batch.header.base_sequence >= 0 {
                                let expected_seq = plog
                                    .producer_next_seq
                                    .get(&batch.header.producer_id)
                                    .copied()
                                    .unwrap_or(0);
                                if batch.header.base_sequence < expected_seq {
                                    self.duplicate_seq_batches += 1;
                                    err_code = ERR_DUPLICATE_SEQUENCE;
                                    err_msg = Some("duplicate producer sequence".to_owned());
                                    break;
                                } else if batch.header.base_sequence > expected_seq {
                                    err_code = ERR_OUT_OF_ORDER_SEQUENCE;
                                    err_msg = Some("out of order sequence".to_owned());
                                    break;
                                }
                                let next_seq = batch
                                    .header
                                    .base_sequence
                                    .wrapping_add(batch.records.len() as i32);
                                plog.producer_next_seq
                                    .insert(batch.header.producer_id, next_seq);
                            }

                            // Assign broker offsets and leader epoch, then re-encode with fresh CRC32C
                            let base_off = plog.next_offset;
                            let count = batch.records.len() as i64;
                            batch.header.base_offset = base_off;
                            batch.header.partition_leader_epoch = plog.leader_epoch;
                            batch.header.last_offset_delta = (count - 1).max(0) as i32;

                            let mut reencoded = BytesMut::new();
                            if batch.encode(&mut reencoded).is_err() {
                                err_code = ERR_CORRUPT_MESSAGE;
                                err_msg = Some("re-encode failure".to_owned());
                                break;
                            }
                            let last_off = base_off + count - 1;
                            plog.batches.push((base_off, last_off, reencoded.to_vec()));
                            plog.next_offset = base_off + count;
                            self.total_appended_records += count as u64;
                        }
                        Err(CodecError::CrcMismatch { .. }) => {
                            self.rejected_crc_batches += 1;
                            err_code = ERR_CORRUPT_MESSAGE;
                            err_msg = Some("crc32c mismatch".to_owned());
                            rec_errs.push((batch_idx, Some("bad batch crc".to_owned())));
                            break;
                        }
                        Err(_) => {
                            err_code = ERR_CORRUPT_MESSAGE;
                            err_msg = Some("corrupt record batch".to_owned());
                            rec_errs.push((batch_idx, Some("malformed batch".to_owned())));
                            break;
                        }
                    }
                    batch_idx += 1;
                }

                part_resps.push(ProducePartitionResponse {
                    index: pd.index,
                    error_code: err_code,
                    base_offset: if err_code == ERR_NONE {
                        assigned_first_offset
                    } else {
                        -1
                    },
                    log_append_time_ms: -1,
                    log_start_offset: 0,
                    record_errors: rec_errs,
                    error_message: err_msg,
                    tagged_fields: Vec::new(),
                });
            }
            topic_resps.push(ProduceTopicResponse {
                name: td.name.clone(),
                partitions: part_resps,
                tagged_fields: Vec::new(),
            });
        }

        ProduceResponseV9 {
            responses: topic_resps,
            throttle_time_ms: 0,
            tagged_fields: Vec::new(),
        }
    }

    pub fn handle_fetch(&self, req: &FetchRequestV13) -> FetchResponseV13 {
        let mut remaining_global = req.max_bytes.max(0) as usize;
        let mut topic_resps = Vec::with_capacity(req.topics.len());

        for t in &req.topics {
            let topic_name = self.id_to_name.get(&t.topic_id);
            let mut part_resps = Vec::with_capacity(t.partitions.len());
            for p in &t.partitions {
                let plog = topic_name
                    .and_then(|name| self.partitions.get(&(name.clone(), p.partition)));
                let Some(plog) = plog else {
                    part_resps.push(FetchPartitionResp {
                        partition_index: p.partition,
                        error_code: ERR_UNKNOWN_TOPIC_OR_PARTITION,
                        high_watermark: -1,
                        last_stable_offset: -1,
                        log_start_offset: -1,
                        preferred_read_replica: -1,
                        records_wire: None,
                    });
                    continue;
                };

                let mut out = BytesMut::new();
                let mut part_budget = (p.partition_max_bytes.max(0) as usize).min(remaining_global);
                for (base_off, last_off, raw) in &plog.batches {
                    if *last_off < p.fetch_offset {
                        continue;
                    }
                    if !out.is_empty() && raw.len() > part_budget {
                        break;
                    }
                    out.put_slice(raw);
                    part_budget = part_budget.saturating_sub(raw.len());
                    remaining_global = remaining_global.saturating_sub(raw.len());
                    let _ = base_off;
                }

                part_resps.push(FetchPartitionResp {
                    partition_index: p.partition,
                    error_code: ERR_NONE,
                    high_watermark: plog.next_offset,
                    last_stable_offset: plog.next_offset,
                    log_start_offset: 0,
                    preferred_read_replica: -1,
                    records_wire: if out.is_empty() {
                        None
                    } else {
                        Some(out.to_vec())
                    },
                });
            }
            topic_resps.push(FetchTopicResp {
                topic_id: t.topic_id,
                partitions: part_resps,
            });
        }

        FetchResponseV13 {
            throttle_time_ms: 0,
            error_code: ERR_NONE,
            session_id: req.session_id,
            responses: topic_resps,
        }
    }
}
