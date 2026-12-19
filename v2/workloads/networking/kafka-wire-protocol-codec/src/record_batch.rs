use bytes::{BufMut, BytesMut};
use crc::{Crc, CRC_32_ISCSI};

use crate::varint::{put_varint32, put_varint64, CodecError, CodecResult, WireCursor};

/// Kafka v2 RecordBatch Castagnoli CRC32C (RFC 3720 / KIP-98).
pub const KAFKA_CRC32C: Crc<u32> = Crc::<u32>::new(&CRC_32_ISCSI);

pub const RECORD_BATCH_MAGIC_V2: i8 = 2;
/// Fixed header size: 8 (baseOffset) + 4 (batchLength) + 4 (partitionLeaderEpoch)
/// + 1 (magic) + 4 (crc) + 2 (attributes) + 4 (lastOffsetDelta) + 8 (baseTimestamp)
/// + 8 (maxTimestamp) + 8 (producerId) + 2 (producerEpoch) + 4 (baseSequence) + 4 (recordsCount)
pub const RECORD_BATCH_HEADER_BYTES: usize = 61;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum CompressionCodec {
    None = 0,
    Lz4 = 3,
}

impl CompressionCodec {
    pub fn from_attributes(attr: i16) -> CodecResult<Self> {
        match (attr & 0x07) as u8 {
            0 => Ok(CompressionCodec::None),
            3 => Ok(CompressionCodec::Lz4),
            other => Err(CodecError::UnsupportedCompression(other)),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecordHeader {
    pub key: String,
    pub value: Option<Vec<u8>>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Record {
    pub attributes: i8,
    pub timestamp_delta: i64,
    pub offset_delta: i32,
    pub key: Option<Vec<u8>>,
    pub value: Option<Vec<u8>>,
    pub headers: Vec<RecordHeader>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecordBatchHeader {
    pub base_offset: i64,
    pub batch_length: i32,
    pub partition_leader_epoch: i32,
    pub magic: i8,
    pub crc: u32,
    pub attributes: i16,
    pub last_offset_delta: i32,
    pub base_timestamp: i64,
    pub max_timestamp: i64,
    pub producer_id: i64,
    pub producer_epoch: i16,
    pub base_sequence: i32,
    pub records_count: i32,
}

impl RecordBatchHeader {
    pub fn compression(&self) -> CodecResult<CompressionCodec> {
        CompressionCodec::from_attributes(self.attributes)
    }

    pub fn is_transactional(&self) -> bool {
        (self.attributes & (1 << 4)) != 0
    }

    pub fn is_control(&self) -> bool {
        (self.attributes & (1 << 5)) != 0
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecordBatch {
    pub header: RecordBatchHeader,
    pub records: Vec<Record>,
}

impl RecordBatch {
    /// Encode this v2 RecordBatch into Kafka wire bytes, computing CRC32C over [attributes..end].
    pub fn encode(&self, out: &mut BytesMut) -> CodecResult<u32> {
        let compression = self.header.compression()?;
        let mut raw_records = BytesMut::with_capacity(self.records.len() * 64);
        for rec in &self.records {
            encode_record(rec, &mut raw_records);
        }

        let payload: Vec<u8> = match compression {
            CompressionCodec::None => raw_records.to_vec(),
            CompressionCodec::Lz4 => {
                // Size-prepended LZ4 block framing (fast, portable, deterministic).
                lz4_flex::block::compress_prepend_size(&raw_records)
            }
        };

        // Bytes covered by CRC32C start at `attributes` (offset 21 in the 61-byte header).
        let crc_section_len = (RECORD_BATCH_HEADER_BYTES - 21) + payload.len();
        let mut crc_buf = BytesMut::with_capacity(crc_section_len);
        crc_buf.put_i16(self.header.attributes);
        crc_buf.put_i32(self.header.last_offset_delta);
        crc_buf.put_i64(self.header.base_timestamp);
        crc_buf.put_i64(self.header.max_timestamp);
        crc_buf.put_i64(self.header.producer_id);
        crc_buf.put_i16(self.header.producer_epoch);
        crc_buf.put_i32(self.header.base_sequence);
        crc_buf.put_i32(self.records.len() as i32);
        crc_buf.put_slice(&payload);

        let crc = KAFKA_CRC32C.checksum(&crc_buf);
        // batchLength covers partitionLeaderEpoch(4) + magic(1) + crc(4) + crc_buf
        let batch_length = (4 + 1 + 4 + crc_buf.len()) as i32;

        out.reserve(12 + batch_length as usize);
        out.put_i64(self.header.base_offset);
        out.put_i32(batch_length);
        out.put_i32(self.header.partition_leader_epoch);
        out.put_i8(RECORD_BATCH_MAGIC_V2);
        out.put_u32(crc);
        out.put_slice(&crc_buf);
        Ok(crc)
    }

    /// Decode a single v2 RecordBatch from a WireCursor, strictly validating magic, framing, and CRC32C.
    pub fn decode(cur: &mut WireCursor<'_>) -> CodecResult<Self> {
        let base_offset = cur.read_i64()?;
        let batch_length = cur.read_i32()?;
        if batch_length < (RECORD_BATCH_HEADER_BYTES as i32 - 12) {
            return Err(CodecError::InvalidLength(batch_length as i64));
        }
        let body = cur.read_bytes_exact(batch_length as usize)?;
        let mut body_cur = WireCursor::new(body);

        let partition_leader_epoch = body_cur.read_i32()?;
        let magic = body_cur.read_i8()?;
        if magic != RECORD_BATCH_MAGIC_V2 {
            return Err(CodecError::InvalidMagic(magic));
        }
        let crc = body_cur.read_u32()?;

        // CRC32C covers everything in the batch after the crc field (body[9..]).
        let crc_region = body_cur.remaining_slice();
        let actual_crc = KAFKA_CRC32C.checksum(crc_region);
        if actual_crc != crc {
            return Err(CodecError::CrcMismatch {
                expected: crc,
                actual: actual_crc,
            });
        }

        let attributes = body_cur.read_i16()?;
        let last_offset_delta = body_cur.read_i32()?;
        let base_timestamp = body_cur.read_i64()?;
        let max_timestamp = body_cur.read_i64()?;
        let producer_id = body_cur.read_i64()?;
        let producer_epoch = body_cur.read_i16()?;
        let base_sequence = body_cur.read_i32()?;
        let records_count = body_cur.read_i32()?;
        if records_count < 0 {
            return Err(CodecError::InvalidLength(records_count as i64));
        }

        let compression = CompressionCodec::from_attributes(attributes)?;
        let raw_payload = body_cur.remaining_slice();
        let decompressed_buf: Vec<u8>;
        let records_slice: &[u8] = match compression {
            CompressionCodec::None => raw_payload,
            CompressionCodec::Lz4 => {
                decompressed_buf = lz4_flex::block::decompress_size_prepended(raw_payload)
                    .map_err(|_| CodecError::DecompressionFailed)?;
                &decompressed_buf
            }
        };

        let mut rec_cur = WireCursor::new(records_slice);
        let mut records = Vec::with_capacity(records_count as usize);
        for _ in 0..records_count {
            records.push(decode_record(&mut rec_cur)?);
        }
        if rec_cur.remaining() != 0 {
            return Err(CodecError::BatchLengthMismatch);
        }
        if records.len() as i32 != records_count {
            return Err(CodecError::RecordCountMismatch);
        }

        Ok(RecordBatch {
            header: RecordBatchHeader {
                base_offset,
                batch_length,
                partition_leader_epoch,
                magic,
                crc,
                attributes,
                last_offset_delta,
                base_timestamp,
                max_timestamp,
                producer_id,
                producer_epoch,
                base_sequence,
                records_count,
            },
            records,
        })
    }
}

fn encode_record(rec: &Record, out: &mut BytesMut) {
    let mut body = BytesMut::with_capacity(
        16 + rec.key.as_ref().map_or(0, |k| k.len())
            + rec.value.as_ref().map_or(0, |v| v.len())
            + rec.headers.len() * 16,
    );
    body.put_i8(rec.attributes);
    put_varint64(&mut body, rec.timestamp_delta);
    put_varint32(&mut body, rec.offset_delta);

    match &rec.key {
        None => put_varint32(&mut body, -1),
        Some(k) => {
            put_varint32(&mut body, k.len() as i32);
            body.put_slice(k);
        }
    }
    match &rec.value {
        None => put_varint32(&mut body, -1),
        Some(v) => {
            put_varint32(&mut body, v.len() as i32);
            body.put_slice(v);
        }
    }

    put_varint32(&mut body, rec.headers.len() as i32);
    for hdr in &rec.headers {
        put_varint32(&mut body, hdr.key.len() as i32);
        body.put_slice(hdr.key.as_bytes());
        match &hdr.value {
            None => put_varint32(&mut body, -1),
            Some(v) => {
                put_varint32(&mut body, v.len() as i32);
                body.put_slice(v);
            }
        }
    }

    put_varint32(out, body.len() as i32);
    out.put_slice(&body);
}

fn decode_record(cur: &mut WireCursor<'_>) -> CodecResult<Record> {
    let rec_len = cur.read_varint32()?;
    if rec_len < 0 {
        return Err(CodecError::InvalidLength(rec_len as i64));
    }
    let slice = cur.read_bytes_exact(rec_len as usize)?;
    let mut rcur = WireCursor::new(slice);

    let attributes = rcur.read_i8()?;
    let timestamp_delta = rcur.read_varint64()?;
    let offset_delta = rcur.read_varint32()?;

    let key_len = rcur.read_varint32()?;
    let key = if key_len < 0 {
        None
    } else {
        Some(rcur.read_bytes_exact(key_len as usize)?.to_vec())
    };

    let val_len = rcur.read_varint32()?;
    let value = if val_len < 0 {
        None
    } else {
        Some(rcur.read_bytes_exact(val_len as usize)?.to_vec())
    };

    let hdr_count = rcur.read_varint32()?;
    if hdr_count < 0 {
        return Err(CodecError::InvalidLength(hdr_count as i64));
    }
    let mut headers = Vec::with_capacity(hdr_count as usize);
    for _ in 0..hdr_count {
        let hk_len = rcur.read_varint32()?;
        if hk_len < 0 {
            return Err(CodecError::InvalidLength(hk_len as i64));
        }
        let hk_raw = rcur.read_bytes_exact(hk_len as usize)?;
        let hk = core::str::from_utf8(hk_raw)
            .map_err(|_| CodecError::InvalidUtf8)?
            .to_owned();
        let hv_len = rcur.read_varint32()?;
        let hv = if hv_len < 0 {
            None
        } else {
            Some(rcur.read_bytes_exact(hv_len as usize)?.to_vec())
        };
        headers.push(RecordHeader { key: hk, value: hv });
    }

    Ok(Record {
        attributes,
        timestamp_delta,
        offset_delta,
        key,
        value,
        headers,
    })
}

/// Wasm SIMD128-accelerated payload telemetry scanner:
/// counts JSON/CSV structural delimiters (`{`, `:`, `,`) and computes a 128-bit lane-folded
/// integrity fingerprint over record payloads in 16-byte vectors.
#[cfg(target_arch = "wasm32")]
pub fn simd_scan_payload(data: &[u8]) -> (u32, u64) {
    use core::arch::wasm32::*;
    unsafe {
        let mut acc_lo = u64x2_splat(0x9e37_79b9_7f4a_7c15u64);
        let mut acc_hi = u64x2_splat(0xbf58_476d_1ce4_e5b9u64);
        let v_comma = u8x16_splat(b',');
        let v_colon = u8x16_splat(b':');
        let v_brace = u8x16_splat(b'{');
        let mut delim_count = 0u32;

        let chunks = data.len() / 16;
        let ptr = data.as_ptr();
        for i in 0..chunks {
            let chunk = v128_load(ptr.add(i * 16) as *const v128);
            let m1 = u8x16_eq(chunk, v_comma);
            let m2 = u8x16_eq(chunk, v_colon);
            let m3 = u8x16_eq(chunk, v_brace);
            let any = v128_or(v128_or(m1, m2), m3);
            delim_count += (u8x16_bitmask(any) as u32).count_ones();

            let mixed = i64x2_add(v128_xor(acc_lo, chunk), u64x2_shl(acc_hi, 7));
            acc_hi = v128_xor(acc_hi, u64x2_shr(mixed, 13));
            acc_lo = i64x2_add(mixed, acc_hi);
        }

        let mut h = u64x2_extract_lane::<0>(acc_lo)
            ^ u64x2_extract_lane::<1>(acc_lo).rotate_left(19)
            ^ u64x2_extract_lane::<0>(acc_hi).rotate_left(37)
            ^ u64x2_extract_lane::<1>(acc_hi).rotate_left(51);

        for &b in &data[chunks * 16..] {
            if b == b',' || b == b':' || b == b'{' {
                delim_count += 1;
            }
            h = h.wrapping_mul(0x100000001b3).wrapping_add(b as u64);
        }
        (delim_count, h)
    }
}

#[cfg(not(target_arch = "wasm32"))]
pub fn simd_scan_payload(data: &[u8]) -> (u32, u64) {
    let mut delim_count = 0u32;
    let mut h = 0x9e37_79b9_7f4a_7c15u64;
    for &b in data {
        if b == b',' || b == b':' || b == b'{' {
            delim_count += 1;
        }
        h = h.wrapping_mul(0x100000001b3).wrapping_add(b as u64);
    }
    (delim_count, h)
}
