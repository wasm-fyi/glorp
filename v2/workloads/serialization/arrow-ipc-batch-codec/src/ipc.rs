use alloc::vec;
use alloc::vec::Vec;
use lz4_flex::block::{compress_prepend_size, decompress_size_prepended};

use crate::arena::{align_up, AlignedBuffer, ARROW_ALIGNMENT};
use crate::array::{ArrayData, DictionaryBatch, DictionaryTracker, RecordBatch};
use crate::bitmap::{
    and_bitmaps_simd, bitmap_byte_len, bitmap_is_valid, count_nulls_simd, sum_valid_f64_simd,
    sum_valid_i64_simd, validate_offsets_simd,
};
use crate::flatbuf_ipc::{
    decode_ipc_message, encode_ipc_message, BodyCompressionMeta, BufferMeta, FieldNodeMeta,
    WireDictionaryBatch, WireField, WireMessage, WireMessageHeader, WireRecordBatch, WireSchema,
    WireType, ARROW_METADATA_V5, COMPRESSION_LZ4_FRAME, COMPRESSION_METHOD_BUFFER,
    IPC_CONTINUATION,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum IpcError {
    BadContinuation = 1,
    TruncatedStream = 2,
    InvalidFlatbuffer = 3,
    MissingSchema = 4,
    BufferOutOfBounds = 5,
    InvalidOffsets = 6,
    NullCountMismatch = 7,
    DecompressFailed = 8,
    BadFieldCount = 9,
}

pub struct IpcStreamWriter {
    out: AlignedBuffer,
    compress_lz4: bool,
}

impl IpcStreamWriter {
    pub fn new(compress_lz4: bool) -> Self {
        Self {
            out: AlignedBuffer::with_capacity(64 * 1024),
            compress_lz4,
        }
    }

    fn write_message_envelope(&mut self, msg: &WireMessage, body: &[u8]) {
        let meta = encode_ipc_message(msg);
        let padded_meta_len = align_up(meta.len(), 8);

        // Arrow IPC continuation marker + padded metadata size
        self.out.extend_from_slice(&IPC_CONTINUATION.to_le_bytes());
        self.out.extend_from_slice(&(padded_meta_len as u32).to_le_bytes());
        self.out.extend_from_slice(&meta);
        self.out.pad_to_8();

        if !body.is_empty() {
            self.out.extend_from_slice(body);
        }
    }

    pub fn write_schema(&mut self, schema: &WireSchema) {
        let msg = WireMessage {
            version: ARROW_METADATA_V5,
            header: WireMessageHeader::Schema(schema.clone()),
            body_length: 0,
        };
        self.write_message_envelope(&msg, &[]);
    }

    fn append_body_buffer(
        &self,
        body: &mut AlignedBuffer,
        buffers: &mut Vec<BufferMeta>,
        raw: &[u8],
    ) {
        body.pad_to_64();
        let off = body.len() as i64;
        if self.compress_lz4 && !raw.is_empty() {
            // Arrow IPC buffer compression: uncompressed_length (i64) + LZ4 payload
            let comp = compress_prepend_size(raw);
            body.extend_from_slice(&(raw.len() as i64).to_le_bytes());
            body.extend_from_slice(&comp);
            let len = (8 + comp.len()) as i64;
            buffers.push(BufferMeta { offset: off, length: len });
        } else {
            body.extend_from_slice(raw);
            buffers.push(BufferMeta {
                offset: off,
                length: raw.len() as i64,
            });
        }
    }

    fn flatten_array(
        &self,
        arr: &ArrayData,
        field: &WireField,
        nodes: &mut Vec<FieldNodeMeta>,
        buffers: &mut Vec<BufferMeta>,
        body: &mut AlignedBuffer,
    ) {
        nodes.push(FieldNodeMeta {
            length: arr.len as i64,
            null_count: arr.null_count as i64,
        });

        // Buffer 0: validity bitmap (always recorded in IPC buffer list, length 0 if none)
        if let Some(ref bm) = arr.validity {
            self.append_body_buffer(body, buffers, bm.as_slice());
        } else {
            body.pad_to_64();
            buffers.push(BufferMeta {
                offset: body.len() as i64,
                length: 0,
            });
        }

        // Value/offset buffers
        for b in &arr.buffers {
            self.append_body_buffer(body, buffers, b.as_slice());
        }

        // Recurse into nested children (List values, Struct fields)
        for (child_arr, child_field) in arr.children.iter().zip(field.children.iter()) {
            self.flatten_array(child_arr, child_field, nodes, buffers, body);
        }
    }

    pub fn write_record_batch(&mut self, schema: &WireSchema, batch: &RecordBatch) {
        let mut nodes = Vec::with_capacity(16);
        let mut buffers = Vec::with_capacity(32);
        let mut body = AlignedBuffer::with_capacity(32 * 1024);

        for (col, field) in batch.columns.iter().zip(schema.fields.iter()) {
            self.flatten_array(col, field, &mut nodes, &mut buffers, &mut body);
        }
        body.pad_to_64();

        let compression = if self.compress_lz4 {
            Some(BodyCompressionMeta {
                codec: COMPRESSION_LZ4_FRAME,
                method: COMPRESSION_METHOD_BUFFER,
            })
        } else {
            None
        };

        let rb = WireRecordBatch {
            length: batch.num_rows as i64,
            nodes,
            buffers,
            compression,
        };
        let msg = WireMessage {
            version: ARROW_METADATA_V5,
            header: WireMessageHeader::RecordBatch(rb),
            body_length: body.len() as i64,
        };
        self.write_message_envelope(&msg, body.as_slice());
    }

    pub fn write_dictionary_batch(&mut self, dict_field: &WireField, db: &DictionaryBatch) {
        let mut nodes = Vec::with_capacity(2);
        let mut buffers = Vec::with_capacity(4);
        let mut body = AlignedBuffer::with_capacity(1024);

        self.flatten_array(&db.values, dict_field, &mut nodes, &mut buffers, &mut body);
        body.pad_to_64();

        let compression = if self.compress_lz4 {
            Some(BodyCompressionMeta {
                codec: COMPRESSION_LZ4_FRAME,
                method: COMPRESSION_METHOD_BUFFER,
            })
        } else {
            None
        };

        let rb = WireRecordBatch {
            length: db.values.len as i64,
            nodes,
            buffers,
            compression,
        };
        let msg = WireMessage {
            version: ARROW_METADATA_V5,
            header: WireMessageHeader::DictionaryBatch(WireDictionaryBatch {
                id: db.dict_id,
                data: rb,
                is_delta: db.is_delta,
            }),
            body_length: body.len() as i64,
        };
        self.write_message_envelope(&msg, body.as_slice());
    }

    pub fn finish(mut self) -> AlignedBuffer {
        // Arrow IPC End-Of-Stream marker: continuation + 0 metadata length
        self.out.extend_from_slice(&IPC_CONTINUATION.to_le_bytes());
        self.out.extend_from_slice(&0u32.to_le_bytes());
        self.out
    }
}

/* -------------------------------------------------------------------------
 * Validating Arrow IPC Stream Reader
 * ------------------------------------------------------------------------- */

pub struct DecodedStream {
    pub schema: WireSchema,
    pub dictionaries: DictionaryTracker,
    pub batches: Vec<RecordBatch>,
    pub total_compressed_body_bytes: usize,
}

fn read_buffer(
    body: &[u8],
    meta: BufferMeta,
    compressed: bool,
) -> Result<AlignedBuffer, IpcError> {
    if meta.offset < 0 || meta.length < 0 {
        return Err(IpcError::BufferOutOfBounds);
    }
    let off = meta.offset as usize;
    let len = meta.length as usize;
    if off % ARROW_ALIGNMENT != 0 {
        return Err(IpcError::BufferOutOfBounds);
    }
    let end = off.checked_add(len).ok_or(IpcError::BufferOutOfBounds)?;
    let slice = body.get(off..end).ok_or(IpcError::BufferOutOfBounds)?;
    if len == 0 {
        return Ok(AlignedBuffer::with_capacity(ARROW_ALIGNMENT));
    }
    if compressed {
        if slice.len() < 8 {
            return Err(IpcError::DecompressFailed);
        }
        let expected_len = i64::from_le_bytes([
            slice[0], slice[1], slice[2], slice[3], slice[4], slice[5], slice[6], slice[7],
        ]);
        if expected_len < 0 {
            return Err(IpcError::DecompressFailed);
        }
        let raw = decompress_size_prepended(&slice[8..]).map_err(|_| IpcError::DecompressFailed)?;
        if raw.len() != expected_len as usize {
            return Err(IpcError::DecompressFailed);
        }
        Ok(AlignedBuffer::from_slice(&raw))
    } else {
        Ok(AlignedBuffer::from_slice(slice))
    }
}

fn unflatten_array(
    field: &WireField,
    is_dict_values: bool,
    nodes: &[FieldNodeMeta],
    buffers: &[BufferMeta],
    body: &[u8],
    compressed: bool,
    node_idx: &mut usize,
    buf_idx: &mut usize,
) -> Result<ArrayData, IpcError> {
    let node = *nodes.get(*node_idx).ok_or(IpcError::BadFieldCount)?;
    *node_idx += 1;
    if node.length < 0 || node.null_count < 0 || node.null_count > node.length {
        return Err(IpcError::NullCountMismatch);
    }
    let len = node.length as usize;
    let expected_nulls = node.null_count as usize;

    // Buffer 0: validity bitmap
    let bm_meta = *buffers.get(*buf_idx).ok_or(IpcError::BufferOutOfBounds)?;
    *buf_idx += 1;
    let validity = if bm_meta.length > 0 {
        let bm = read_buffer(body, bm_meta, compressed)?;
        if bm.len() < bitmap_byte_len(len) {
            return Err(IpcError::BufferOutOfBounds);
        }
        // Strictly validate null_count via SIMD128 i8x16_popcnt!
        let actual_nulls = count_nulls_simd(bm.as_slice(), len);
        if actual_nulls != expected_nulls {
            return Err(IpcError::NullCountMismatch);
        }
        Some(bm)
    } else {
        if expected_nulls != 0 {
            return Err(IpcError::NullCountMismatch);
        }
        None
    };

    // Dictionary-encoded column in a RecordBatch stores integer keys (not Utf8 values)
    if field.dictionary.is_some() && !is_dict_values {
        let d = field.dictionary.as_ref().unwrap();
        let elem_bytes = (d.index_bit_width / 8) as usize;
        let vmeta = *buffers.get(*buf_idx).ok_or(IpcError::BufferOutOfBounds)?;
        *buf_idx += 1;
        let vals = read_buffer(body, vmeta, compressed)?;
        if vals.len() < len * elem_bytes {
            return Err(IpcError::BufferOutOfBounds);
        }
        return Ok(ArrayData {
            len,
            null_count: expected_nulls,
            validity,
            buffers: vec![vals],
            children: Vec::new(),
        });
    }

    match field.wire_type {
        WireType::Int { bit_width, .. } => {
            let elem_bytes = (bit_width / 8) as usize;
            let vmeta = *buffers.get(*buf_idx).ok_or(IpcError::BufferOutOfBounds)?;
            *buf_idx += 1;
            let vals = read_buffer(body, vmeta, compressed)?;
            if vals.len() < len * elem_bytes {
                return Err(IpcError::BufferOutOfBounds);
            }
            Ok(ArrayData {
                len,
                null_count: expected_nulls,
                validity,
                buffers: vec![vals],
                children: Vec::new(),
            })
        }
        WireType::Float64 => {
            let vmeta = *buffers.get(*buf_idx).ok_or(IpcError::BufferOutOfBounds)?;
            *buf_idx += 1;
            let vals = read_buffer(body, vmeta, compressed)?;
            if vals.len() < len * 8 {
                return Err(IpcError::BufferOutOfBounds);
            }
            Ok(ArrayData {
                len,
                null_count: expected_nulls,
                validity,
                buffers: vec![vals],
                children: Vec::new(),
            })
        }
        WireType::Utf8 => {
            let ometa = *buffers.get(*buf_idx).ok_or(IpcError::BufferOutOfBounds)?;
            let dmeta = *buffers.get(*buf_idx + 1).ok_or(IpcError::BufferOutOfBounds)?;
            *buf_idx += 2;
            let offsets = read_buffer(body, ometa, compressed)?;
            let data = read_buffer(body, dmeta, compressed)?;
            if offsets.len() < (len + 1) * 4 {
                return Err(IpcError::InvalidOffsets);
            }
            // Strictly validate monotonic offsets via SIMD128!
            if !validate_offsets_simd(&offsets.as_i32_slice()[..len + 1], len, data.len()) {
                return Err(IpcError::InvalidOffsets);
            }
            Ok(ArrayData {
                len,
                null_count: expected_nulls,
                validity,
                buffers: vec![offsets, data],
                children: Vec::new(),
            })
        }
        WireType::List => {
            let ometa = *buffers.get(*buf_idx).ok_or(IpcError::BufferOutOfBounds)?;
            *buf_idx += 1;
            let offsets = read_buffer(body, ometa, compressed)?;
            if offsets.len() < (len + 1) * 4 {
                return Err(IpcError::InvalidOffsets);
            }
            let child_field = field.children.first().ok_or(IpcError::BadFieldCount)?;
            let child_arr = unflatten_array(
                child_field,
                false,
                nodes,
                buffers,
                body,
                compressed,
                node_idx,
                buf_idx,
            )?;
            if !validate_offsets_simd(&offsets.as_i32_slice()[..len + 1], len, child_arr.len) {
                return Err(IpcError::InvalidOffsets);
            }
            Ok(ArrayData {
                len,
                null_count: expected_nulls,
                validity,
                buffers: vec![offsets],
                children: vec![child_arr],
            })
        }
        WireType::Struct => {
            let mut children = Vec::with_capacity(field.children.len());
            for cf in &field.children {
                children.push(unflatten_array(
                    cf, false, nodes, buffers, body, compressed, node_idx, buf_idx,
                )?);
            }
            Ok(ArrayData {
                len,
                null_count: expected_nulls,
                validity,
                buffers: Vec::new(),
                children,
            })
        }
    }
}

pub fn read_ipc_stream(stream: &[u8]) -> Result<DecodedStream, IpcError> {
    let mut pos = 0usize;
    let mut schema: Option<WireSchema> = None;
    let mut dictionaries = DictionaryTracker::new();
    let mut batches = Vec::new();
    let mut total_compressed_body_bytes = 0usize;

    while pos < stream.len() {
        if pos + 8 > stream.len() {
            return Err(IpcError::TruncatedStream);
        }
        let cont = u32::from_le_bytes([stream[pos], stream[pos + 1], stream[pos + 2], stream[pos + 3]]);
        if cont != IPC_CONTINUATION {
            return Err(IpcError::BadContinuation);
        }
        let meta_len = u32::from_le_bytes([
            stream[pos + 4],
            stream[pos + 5],
            stream[pos + 6],
            stream[pos + 7],
        ]) as usize;
        pos += 8;
        if meta_len == 0 {
            break; // End-of-stream marker
        }
        if pos + meta_len > stream.len() {
            return Err(IpcError::TruncatedStream);
        }
        let msg = decode_ipc_message(&stream[pos..pos + meta_len])
            .ok_or(IpcError::InvalidFlatbuffer)?;
        pos += meta_len;

        if msg.body_length < 0 {
            return Err(IpcError::BufferOutOfBounds);
        }
        let body_len = msg.body_length as usize;
        if pos + body_len > stream.len() {
            return Err(IpcError::TruncatedStream);
        }
        let body = &stream[pos..pos + body_len];
        pos += body_len;

        match msg.header {
            WireMessageHeader::Schema(s) => {
                schema = Some(s);
            }
            WireMessageHeader::DictionaryBatch(db) => {
                let s = schema.as_ref().ok_or(IpcError::MissingSchema)?;
                let dict_field = s
                    .fields
                    .iter()
                    .find(|f| f.dictionary.as_ref().map(|d| d.id) == Some(db.id))
                    .ok_or(IpcError::BadFieldCount)?;
                let compressed = db.data.compression.is_some();
                if compressed {
                    total_compressed_body_bytes += body_len;
                }
                let mut ni = 0usize;
                let mut bi = 0usize;
                let arr = unflatten_array(
                    dict_field,
                    true,
                    &db.data.nodes,
                    &db.data.buffers,
                    body,
                    compressed,
                    &mut ni,
                    &mut bi,
                )?;
                dictionaries.insert_utf8_dict(db.id, db.is_delta, &arr);
            }
            WireMessageHeader::RecordBatch(rb) => {
                let s = schema.as_ref().ok_or(IpcError::MissingSchema)?;
                let compressed = rb.compression.is_some();
                if compressed {
                    total_compressed_body_bytes += body_len;
                }
                let mut ni = 0usize;
                let mut bi = 0usize;
                let mut columns = Vec::with_capacity(s.fields.len());
                for f in &s.fields {
                    columns.push(unflatten_array(
                        f,
                        false,
                        &rb.nodes,
                        &rb.buffers,
                        body,
                        compressed,
                        &mut ni,
                        &mut bi,
                    )?);
                }
                batches.push(RecordBatch {
                    num_rows: rb.length as usize,
                    columns,
                });
            }
        }
    }

    let schema = schema.ok_or(IpcError::MissingSchema)?;
    Ok(DecodedStream {
        schema,
        dictionaries,
        batches,
        total_compressed_body_bytes,
    })
}

/// Runs SIMD columnar analytical queries across decoded Arrow RecordBatches & DictionaryTracker.
pub fn analyze_decoded_stream(decoded: &DecodedStream) -> u64 {
    let mut hash: u64 = 0xCBF2_9CE4_8422_2325;
    let dict_size = decoded.dictionaries.dict_len(101);
    let mut dict_counts = vec![0u64; dict_size.max(1)];
    let mut dict_price_sums = vec![0.0f64; dict_size.max(1)];

    for batch in &decoded.batches {
        let ts_col = &batch.columns[1];
        let price_col = &batch.columns[2];
        let sym_col = &batch.columns[3];
        let exch_col = &batch.columns[4];
        let bids_col = &batch.columns[5];
        let route_col = &batch.columns[6];

        // 1. SIMD128 masked columnar reductions
        let ts_sum = sum_valid_i64_simd(
            ts_col.buffers[0].as_i64_slice(),
            ts_col.validity.as_ref().map(|b| b.as_slice()),
        );
        let price_sum = sum_valid_f64_simd(
            price_col.buffers[0].as_f64_slice(),
            price_col.validity.as_ref().map(|b| b.as_slice()),
        );
        hash = hash.wrapping_mul(0x100_0000_01B3) ^ (ts_sum as u64);
        hash = hash.wrapping_mul(0x100_0000_01B3) ^ price_sum.to_bits();

        // 2. SIMD128 bitmap intersection between struct parent validity & child latency validity
        if let (Some(ref p_bm), Some(ref c_bm)) = (&route_col.validity, &route_col.children[1].validity) {
            let combined = and_bitmaps_simd(p_bm.as_slice(), c_bm.as_slice(), batch.num_rows);
            let combined_nulls = count_nulls_simd(combined.as_slice(), batch.num_rows);
            let lat_sum = sum_valid_f64_simd(
                route_col.children[1].buffers[0].as_f64_slice(),
                Some(combined.as_slice()),
            );
            hash = hash.wrapping_mul(0x100_0000_01B3) ^ (combined_nulls as u64);
            hash = hash.wrapping_mul(0x100_0000_01B3) ^ lat_sum.to_bits();
        }

        // 3. Dictionary group-by rollup + Utf8 symbol hashing + List<Float64> aggregation
        let prices = price_col.buffers[0].as_f64_slice();
        let exch_keys = exch_col.buffers[0].as_i16_slice();
        let bid_offs = bids_col.buffers[0].as_i32_slice();
        let bid_vals = bids_col.children[0].buffers[0].as_f64_slice();

        let mut bid_total = 0.0f64;
        for row in 0..batch.num_rows {
            if bitmap_is_valid(exch_col.validity.as_ref().map(|b| b.as_slice()), row)
                && bitmap_is_valid(price_col.validity.as_ref().map(|b| b.as_slice()), row)
            {
                let k = exch_keys[row] as usize;
                if k < dict_counts.len() {
                    dict_counts[k] += 1;
                    dict_price_sums[k] += prices[row];
                }
            }
            if bitmap_is_valid(sym_col.validity.as_ref().map(|b| b.as_slice()), row) {
                let s = sym_col.utf8_value(row);
                for &b in s.as_bytes() {
                    hash = (hash ^ (b as u64)).wrapping_mul(0x100_0000_01B3);
                }
            }
            if bitmap_is_valid(bids_col.validity.as_ref().map(|b| b.as_slice()), row) {
                let lo = bid_offs[row] as usize;
                let hi = bid_offs[row + 1] as usize;
                for idx in lo..hi {
                    bid_total += bid_vals[idx];
                }
            }
        }
        hash = hash.wrapping_mul(0x100_0000_01B3) ^ bid_total.to_bits();
    }

    for k in 0..dict_counts.len() {
        if let Some(exch_name) = decoded.dictionaries.lookup(101, k as i16) {
            for &b in exch_name.as_bytes() {
                hash = (hash ^ (b as u64)).wrapping_mul(0x100_0000_01B3);
            }
        }
        hash = hash.wrapping_mul(0x100_0000_01B3) ^ dict_counts[k];
        hash = hash.wrapping_mul(0x100_0000_01B3) ^ dict_price_sums[k].to_bits();
    }
    hash
}
