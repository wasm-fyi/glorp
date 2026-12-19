use alloc::string::String;
use alloc::vec::Vec;
use crate::arena::AlignedBuffer;
use crate::bitmap::{count_nulls_simd, pack_bools_simd, validate_offsets_simd};
use crate::flatbuf_ipc::{DictEncodingMeta, WireField, WireSchema, WireType};

/// Columnar Arrow array representation with 64-byte aligned buffers & validity bitmaps.
pub struct ArrayData {
    pub len: usize,
    pub null_count: usize,
    pub validity: Option<AlignedBuffer>,
    pub buffers: Vec<AlignedBuffer>,
    pub children: Vec<ArrayData>,
}

impl ArrayData {
    pub fn new_primitive(len: usize, validity: Option<AlignedBuffer>, values: AlignedBuffer) -> Self {
        let null_count = validity
            .as_ref()
            .map(|bm| count_nulls_simd(bm.as_slice(), len))
            .unwrap_or(0);
        Self {
            len,
            null_count,
            validity,
            buffers: alloc::vec![values],
            children: Vec::new(),
        }
    }

    pub fn new_utf8(
        len: usize,
        validity: Option<AlignedBuffer>,
        offsets: AlignedBuffer,
        data: AlignedBuffer,
    ) -> Self {
        debug_assert!(validate_offsets_simd(offsets.as_i32_slice(), len, data.len()));
        let null_count = validity
            .as_ref()
            .map(|bm| count_nulls_simd(bm.as_slice(), len))
            .unwrap_or(0);
        Self {
            len,
            null_count,
            validity,
            buffers: alloc::vec![offsets, data],
            children: Vec::new(),
        }
    }

    pub fn new_list(
        len: usize,
        validity: Option<AlignedBuffer>,
        offsets: AlignedBuffer,
        values: ArrayData,
    ) -> Self {
        debug_assert!(validate_offsets_simd(offsets.as_i32_slice(), len, values.len));
        let null_count = validity
            .as_ref()
            .map(|bm| count_nulls_simd(bm.as_slice(), len))
            .unwrap_or(0);
        Self {
            len,
            null_count,
            validity,
            buffers: alloc::vec![offsets],
            children: alloc::vec![values],
        }
    }

    pub fn new_struct(
        len: usize,
        validity: Option<AlignedBuffer>,
        children: Vec<ArrayData>,
    ) -> Self {
        let null_count = validity
            .as_ref()
            .map(|bm| count_nulls_simd(bm.as_slice(), len))
            .unwrap_or(0);
        Self {
            len,
            null_count,
            validity,
            buffers: Vec::new(),
            children,
        }
    }

    pub fn utf8_value(&self, idx: usize) -> &str {
        let offs = self.buffers[0].as_i32_slice();
        let s = offs[idx] as usize;
        let e = offs[idx + 1] as usize;
        core::str::from_utf8(&self.buffers[1].as_slice()[s..e]).unwrap_or("")
    }
}

pub struct RecordBatch {
    pub num_rows: usize,
    pub columns: Vec<ArrayData>,
}

pub struct DictionaryBatch {
    pub dict_id: i64,
    pub is_delta: bool,
    pub values: ArrayData,
}

/// Tracks active Arrow IPC dictionaries by ID, supporting full replacement and delta appends.
pub struct DictionaryTracker {
    entries: Vec<(i64, Vec<String>)>,
}

impl DictionaryTracker {
    pub fn new() -> Self {
        Self { entries: Vec::new() }
    }

    pub fn insert_utf8_dict(&mut self, dict_id: i64, is_delta: bool, arr: &ArrayData) {
        let mut vals = Vec::with_capacity(arr.len);
        for i in 0..arr.len {
            vals.push(String::from(arr.utf8_value(i)));
        }
        if let Some((_, existing)) = self.entries.iter_mut().find(|(id, _)| *id == dict_id) {
            if is_delta {
                existing.extend(vals);
            } else {
                *existing = vals;
            }
        } else {
            self.entries.push((dict_id, vals));
        }
    }

    pub fn lookup(&self, dict_id: i64, key: i16) -> Option<&str> {
        if key < 0 { return None; }
        let (_, vals) = self.entries.iter().find(|(id, _)| *id == dict_id)?;
        vals.get(key as usize).map(|s| s.as_str())
    }

    pub fn dict_len(&self, dict_id: i64) -> usize {
        self.entries
            .iter()
            .find(|(id, _)| *id == dict_id)
            .map(|(_, v)| v.len())
            .unwrap_or(0)
    }
}

/// Helper to build a Utf8 Arrow ArrayData from string slices and validity flags.
pub fn build_utf8_array(items: &[&str], valid_flags: &[u8]) -> ArrayData {
    let n = items.len();
    let total_bytes: usize = items.iter().map(|s| s.len()).sum();
    let mut offsets = AlignedBuffer::with_capacity((n + 1) * 4);
    let mut data = AlignedBuffer::with_capacity(total_bytes.max(64));

    let mut cur: i32 = 0;
    offsets.push_i32(0);
    for (i, &s) in items.iter().enumerate() {
        if valid_flags[i] != 0 {
            data.extend_from_slice(s.as_bytes());
            cur += s.len() as i32;
        }
        offsets.push_i32(cur);
    }
    let validity = Some(pack_bools_simd(valid_flags));
    ArrayData::new_utf8(n, validity, offsets, data)
}

/// Builds the canonical 7-column telemetry/financial Arrow Schema used by the benchmark:
/// 0: trade_id (Int32, nullable)
/// 1: timestamp_ns (Int64, nullable)
/// 2: price (Float64, nullable)
/// 3: symbol (Utf8, nullable)
/// 4: exchange (Dictionary<Int16, Utf8>, dict_id=101, nullable)
/// 5: depth_bids (List<Float64>, nullable)
/// 6: route_meta (Struct { region: Int32, latency_ms: Float64 }, nullable)
pub fn build_telemetry_schema() -> WireSchema {
    WireSchema {
        fields: alloc::vec![
            WireField {
                name: String::from("trade_id"),
                nullable: true,
                wire_type: WireType::Int { bit_width: 32, is_signed: true },
                dictionary: None,
                children: Vec::new(),
            },
            WireField {
                name: String::from("timestamp_ns"),
                nullable: true,
                wire_type: WireType::Int { bit_width: 64, is_signed: true },
                dictionary: None,
                children: Vec::new(),
            },
            WireField {
                name: String::from("price"),
                nullable: true,
                wire_type: WireType::Float64,
                dictionary: None,
                children: Vec::new(),
            },
            WireField {
                name: String::from("symbol"),
                nullable: true,
                wire_type: WireType::Utf8,
                dictionary: None,
                children: Vec::new(),
            },
            WireField {
                name: String::from("exchange"),
                nullable: true,
                wire_type: WireType::Utf8,
                dictionary: Some(DictEncodingMeta {
                    id: 101,
                    index_bit_width: 16,
                    is_ordered: false,
                }),
                children: Vec::new(),
            },
            WireField {
                name: String::from("depth_bids"),
                nullable: true,
                wire_type: WireType::List,
                dictionary: None,
                children: alloc::vec![WireField {
                    name: String::from("item"),
                    nullable: true,
                    wire_type: WireType::Float64,
                    dictionary: None,
                    children: Vec::new(),
                }],
            },
            WireField {
                name: String::from("route_meta"),
                nullable: true,
                wire_type: WireType::Struct,
                dictionary: None,
                children: alloc::vec![
                    WireField {
                        name: String::from("region"),
                        nullable: true,
                        wire_type: WireType::Int { bit_width: 32, is_signed: true },
                        dictionary: None,
                        children: Vec::new(),
                    },
                    WireField {
                        name: String::from("latency_ms"),
                        nullable: true,
                        wire_type: WireType::Float64,
                        dictionary: None,
                        children: Vec::new(),
                    },
                ],
            },
        ],
    }
}
