use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;

/// Apache Arrow IPC stream continuation token (0xFFFFFFFF)
pub const IPC_CONTINUATION: u32 = 0xFFFF_FFFF;
/// Arrow MetadataVersion::V5 = 4
pub const ARROW_METADATA_V5: i16 = 4;

/// Arrow MessageHeader union tags
pub const MSG_HEADER_SCHEMA: u8 = 1;
pub const MSG_HEADER_DICTIONARY_BATCH: u8 = 2;
pub const MSG_HEADER_RECORD_BATCH: u8 = 3;

/// Arrow BodyCompression codec/method constants
pub const COMPRESSION_LZ4_FRAME: i8 = 0;
pub const COMPRESSION_METHOD_BUFFER: i8 = 0;

/// Arrow Type union tags (subset used by our schema)
pub const ARROW_TYPE_INT: u8 = 2;
pub const ARROW_TYPE_FLOATING_POINT: u8 = 3;
pub const ARROW_TYPE_UTF8: u8 = 5;
pub const ARROW_TYPE_LIST: u8 = 12;
pub const ARROW_TYPE_STRUCT: u8 = 13;

/// FloatingPoint Precision::DOUBLE = 2
pub const PRECISION_DOUBLE: i16 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FieldNodeMeta {
    pub length: i64,
    pub null_count: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BufferMeta {
    pub offset: i64,
    pub length: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BodyCompressionMeta {
    pub codec: i8,
    pub method: i8,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DictEncodingMeta {
    pub id: i64,
    pub index_bit_width: i32,
    pub is_ordered: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WireType {
    Int { bit_width: i32, is_signed: bool },
    Float64,
    Utf8,
    List,
    Struct,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WireField {
    pub name: String,
    pub nullable: bool,
    pub wire_type: WireType,
    pub dictionary: Option<DictEncodingMeta>,
    pub children: Vec<WireField>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WireSchema {
    pub fields: Vec<WireField>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WireRecordBatch {
    pub length: i64,
    pub nodes: Vec<FieldNodeMeta>,
    pub buffers: Vec<BufferMeta>,
    pub compression: Option<BodyCompressionMeta>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WireDictionaryBatch {
    pub id: i64,
    pub data: WireRecordBatch,
    pub is_delta: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WireMessageHeader {
    Schema(WireSchema),
    RecordBatch(WireRecordBatch),
    DictionaryBatch(WireDictionaryBatch),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WireMessage {
    pub version: i16,
    pub header: WireMessageHeader,
    pub body_length: i64,
}

/* -------------------------------------------------------------------------
 * Compact backward-growing FlatBuffers Encoder for Arrow IPC Message framing
 * ------------------------------------------------------------------------- */

struct MiniFbBuilder {
    buf: Vec<u8>,
    head: usize,
    fields: Vec<(u16, u32)>,
    table_start: u32,
}

impl MiniFbBuilder {
    fn new(cap: usize) -> Self {
        Self {
            buf: vec![0u8; cap],
            head: cap,
            fields: Vec::with_capacity(16),
            table_start: 0,
        }
    }

    fn offset(&self) -> u32 {
        (self.buf.len() - self.head) as u32
    }

    fn grow(&mut self, extra: usize) {
        let used = self.buf.len() - self.head;
        let mut new_cap = self.buf.len() * 2;
        while new_cap - used < extra {
            new_cap *= 2;
        }
        let mut nb = vec![0u8; new_cap];
        let new_head = new_cap - used;
        nb[new_head..].copy_from_slice(&self.buf[self.head..]);
        self.buf = nb;
        self.head = new_head;
    }

    fn prep(&mut self, size: usize, additional: usize) {
        let used = self.buf.len() - self.head;
        let pad = (!(used + additional) + 1) & (size - 1);
        let need = pad + size + additional;
        if self.head < need {
            self.grow(need);
        }
        self.head -= pad;
        for b in &mut self.buf[self.head..self.head + pad] {
            *b = 0;
        }
    }

    fn push_bytes(&mut self, bytes: &[u8]) {
        if self.head < bytes.len() {
            self.grow(bytes.len());
        }
        self.head -= bytes.len();
        self.buf[self.head..self.head + bytes.len()].copy_from_slice(bytes);
    }

    fn push_u8(&mut self, v: u8) {
        self.prep(1, 0);
        self.head -= 1;
        self.buf[self.head] = v;
    }

    fn push_i16(&mut self, v: i16) {
        self.prep(2, 0);
        self.push_bytes(&v.to_le_bytes());
    }

    fn push_u16(&mut self, v: u16) {
        self.prep(2, 0);
        self.push_bytes(&v.to_le_bytes());
    }

    fn push_i32(&mut self, v: i32) {
        self.prep(4, 0);
        self.push_bytes(&v.to_le_bytes());
    }

    fn push_u32(&mut self, v: u32) {
        self.prep(4, 0);
        self.push_bytes(&v.to_le_bytes());
    }

    fn push_i64(&mut self, v: i64) {
        self.prep(8, 0);
        self.push_bytes(&v.to_le_bytes());
    }

    fn push_uoffset(&mut self, off: u32) {
        self.prep(4, 0);
        let cur = self.offset() + 4;
        let rel = cur - off;
        self.push_bytes(&rel.to_le_bytes());
    }

    fn create_string(&mut self, s: &str) -> u32 {
        let b = s.as_bytes();
        self.prep(4, b.len() + 1);
        self.head -= 1;
        self.buf[self.head] = 0;
        self.push_bytes(b);
        self.push_u32(b.len() as u32);
        self.offset()
    }

    fn create_offset_vector(&mut self, offs: &[u32]) -> u32 {
        self.prep(4, offs.len() * 4);
        for &o in offs.iter().rev() {
            self.push_uoffset(o);
        }
        self.push_u32(offs.len() as u32);
        self.offset()
    }

    fn create_struct_pair_i64_vector(&mut self, pairs: &[(i64, i64)]) -> u32 {
        self.prep(4, pairs.len() * 16);
        self.prep(8, pairs.len() * 16);
        for &(a, b) in pairs.iter().rev() {
            self.push_i64(b);
            self.push_i64(a);
        }
        self.push_u32(pairs.len() as u32);
        self.offset()
    }

    fn start_table(&mut self) {
        self.fields.clear();
        self.table_start = self.offset();
    }

    fn add_u8(&mut self, slot: u16, v: u8, def: u8) {
        if v == def { return; }
        self.push_u8(v);
        self.fields.push((slot, self.offset()));
    }

    fn add_i8(&mut self, slot: u16, v: i8, def: i8) {
        self.add_u8(slot, v as u8, def as u8);
    }

    fn add_bool(&mut self, slot: u16, v: bool, def: bool) {
        self.add_u8(slot, v as u8, def as u8);
    }

    fn add_i16(&mut self, slot: u16, v: i16, def: i16) {
        if v == def { return; }
        self.push_i16(v);
        self.fields.push((slot, self.offset()));
    }

    fn add_i32(&mut self, slot: u16, v: i32, def: i32) {
        if v == def { return; }
        self.push_i32(v);
        self.fields.push((slot, self.offset()));
    }

    fn add_i64(&mut self, slot: u16, v: i64, def: i64) {
        if v == def { return; }
        self.push_i64(v);
        self.fields.push((slot, self.offset()));
    }

    fn add_offset(&mut self, slot: u16, off: u32) {
        if off == 0 { return; }
        self.push_uoffset(off);
        self.fields.push((slot, self.offset()));
    }

    fn end_table(&mut self) -> u32 {
        self.push_i32(0);
        let table_off = self.offset();
        let table_size = (table_off - self.table_start) as u16;
        let max_slot = self.fields.iter().map(|&(s, _)| s + 1).max().unwrap_or(0);
        let vt_bytes = 4u16 + max_slot * 2;

        let mut vt = vec![0u16; 2 + max_slot as usize];
        vt[0] = vt_bytes;
        vt[1] = table_size;
        for &(slot, foff) in &self.fields {
            vt[2 + slot as usize] = (table_off - foff) as u16;
        }
        self.prep(2, vt_bytes as usize);
        for &w in vt.iter().rev() {
            self.push_u16(w);
        }
        let vt_off = self.offset();
        let soff = (vt_off as i32) - (table_off as i32);
        let tbl_pos = self.buf.len() - (table_off as usize);
        self.buf[tbl_pos..tbl_pos + 4].copy_from_slice(&soff.to_le_bytes());
        table_off
    }

    fn finish(mut self, root: u32) -> Vec<u8> {
        self.prep(8, 4);
        self.push_uoffset(root);
        self.buf[self.head..].to_vec()
    }
}

fn encode_int_type(b: &mut MiniFbBuilder, bit_width: i32, is_signed: bool) -> u32 {
    b.start_table();
    b.add_i32(0, bit_width, 0);
    b.add_bool(1, is_signed, false);
    b.end_table()
}

fn encode_field(b: &mut MiniFbBuilder, f: &WireField) -> u32 {
    let name_off = b.create_string(&f.name);
    let (type_tag, type_off) = match f.wire_type {
        WireType::Int { bit_width, is_signed } => (ARROW_TYPE_INT, encode_int_type(b, bit_width, is_signed)),
        WireType::Float64 => {
            b.start_table();
            b.add_i16(0, PRECISION_DOUBLE, 0);
            (ARROW_TYPE_FLOATING_POINT, b.end_table())
        }
        WireType::Utf8 => {
            b.start_table();
            (ARROW_TYPE_UTF8, b.end_table())
        }
        WireType::List => {
            b.start_table();
            (ARROW_TYPE_LIST, b.end_table())
        }
        WireType::Struct => {
            b.start_table();
            (ARROW_TYPE_STRUCT, b.end_table())
        }
    };

    let dict_off = if let Some(ref d) = f.dictionary {
        let idx_off = encode_int_type(b, d.index_bit_width, true);
        b.start_table();
        b.add_i64(0, d.id, 0);
        b.add_offset(1, idx_off);
        b.add_bool(2, d.is_ordered, false);
        b.end_table()
    } else {
        0
    };

    let child_offs: Vec<u32> = f.children.iter().map(|c| encode_field(b, c)).collect();
    let children_vec = b.create_offset_vector(&child_offs);

    b.start_table();
    b.add_offset(0, name_off);
    b.add_bool(1, f.nullable, false);
    b.add_u8(2, type_tag, 0);
    b.add_offset(3, type_off);
    if dict_off != 0 {
        b.add_offset(4, dict_off);
    }
    b.add_offset(5, children_vec);
    b.end_table()
}

fn encode_record_batch_table(b: &mut MiniFbBuilder, rb: &WireRecordBatch) -> u32 {
    let node_pairs: Vec<(i64, i64)> = rb.nodes.iter().map(|n| (n.length, n.null_count)).collect();
    let nodes_off = b.create_struct_pair_i64_vector(&node_pairs);
    let buf_pairs: Vec<(i64, i64)> = rb.buffers.iter().map(|bf| (bf.offset, bf.length)).collect();
    let bufs_off = b.create_struct_pair_i64_vector(&buf_pairs);
    let comp_off = if let Some(c) = rb.compression {
        b.start_table();
        b.add_i8(0, c.codec, -1); // always emit codec explicitly
        b.add_i8(1, c.method, -1);
        b.end_table()
    } else {
        0
    };

    b.start_table();
    b.add_i64(0, rb.length, 0);
    b.add_offset(1, nodes_off);
    b.add_offset(2, bufs_off);
    if comp_off != 0 {
        b.add_offset(3, comp_off);
    }
    b.end_table()
}

pub fn encode_ipc_message(msg: &WireMessage) -> Vec<u8> {
    let mut b = MiniFbBuilder::new(512);
    let (hdr_type, hdr_off) = match &msg.header {
        WireMessageHeader::Schema(schema) => {
            let foffs: Vec<u32> = schema.fields.iter().map(|f| encode_field(&mut b, f)).collect();
            let fvec = b.create_offset_vector(&foffs);
            b.start_table();
            // slot 0: endianness = Little (0)
            b.add_offset(1, fvec);
            (MSG_HEADER_SCHEMA, b.end_table())
        }
        WireMessageHeader::RecordBatch(rb) => {
            (MSG_HEADER_RECORD_BATCH, encode_record_batch_table(&mut b, rb))
        }
        WireMessageHeader::DictionaryBatch(db) => {
            let rb_off = encode_record_batch_table(&mut b, &db.data);
            b.start_table();
            b.add_i64(0, db.id, 0);
            b.add_offset(1, rb_off);
            b.add_bool(2, db.is_delta, false);
            (MSG_HEADER_DICTIONARY_BATCH, b.end_table())
        }
    };

    b.start_table();
    b.add_i16(0, msg.version, 0);
    b.add_u8(1, hdr_type, 0);
    b.add_offset(2, hdr_off);
    b.add_i64(3, msg.body_length, 0);
    let root = b.end_table();
    b.finish(root)
}

/* -------------------------------------------------------------------------
 * Strict Bounds-Checked FlatBuffers Decoder for Arrow IPC Messages
 * ------------------------------------------------------------------------- */

struct FbView<'a> {
    buf: &'a [u8],
}

impl<'a> FbView<'a> {
    fn u16_at(&self, pos: usize) -> Option<u16> {
        let s = self.buf.get(pos..pos + 2)?;
        Some(u16::from_le_bytes([s[0], s[1]]))
    }
    fn i16_at(&self, pos: usize) -> Option<i16> {
        let s = self.buf.get(pos..pos + 2)?;
        Some(i16::from_le_bytes([s[0], s[1]]))
    }
    fn u32_at(&self, pos: usize) -> Option<u32> {
        let s = self.buf.get(pos..pos + 4)?;
        Some(u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
    }
    fn i32_at(&self, pos: usize) -> Option<i32> {
        let s = self.buf.get(pos..pos + 4)?;
        Some(i32::from_le_bytes([s[0], s[1], s[2], s[3]]))
    }
    fn i64_at(&self, pos: usize) -> Option<i64> {
        let s = self.buf.get(pos..pos + 8)?;
        Some(i64::from_le_bytes([s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]]))
    }

    fn field_pos(&self, tbl: usize, slot: u16) -> Option<usize> {
        let vt_soff = self.i32_at(tbl)? as isize;
        let vt_pos = (tbl as isize).checked_sub(vt_soff)?;
        if vt_pos < 0 { return None; }
        let vt_pos = vt_pos as usize;
        let vt_len = self.u16_at(vt_pos)? as usize;
        let tbl_len = self.u16_at(vt_pos + 2)? as usize;
        if vt_len < 4 || vt_pos + vt_len > self.buf.len() || tbl + tbl_len > self.buf.len() {
            return None;
        }
        let sbyte = 4 + (slot as usize) * 2;
        if sbyte + 2 > vt_len {
            return None;
        }
        let foff = self.u16_at(vt_pos + sbyte)? as usize;
        if foff == 0 || foff >= tbl_len {
            return None;
        }
        Some(tbl + foff)
    }

    fn get_u8(&self, tbl: usize, slot: u16, def: u8) -> u8 {
        self.field_pos(tbl, slot).and_then(|p| self.buf.get(p).copied()).unwrap_or(def)
    }
    fn get_i16(&self, tbl: usize, slot: u16, def: i16) -> i16 {
        self.field_pos(tbl, slot).and_then(|p| self.i16_at(p)).unwrap_or(def)
    }
    fn get_i32(&self, tbl: usize, slot: u16, def: i32) -> i32 {
        self.field_pos(tbl, slot).and_then(|p| self.i32_at(p)).unwrap_or(def)
    }
    fn get_i64(&self, tbl: usize, slot: u16, def: i64) -> i64 {
        self.field_pos(tbl, slot).and_then(|p| self.i64_at(p)).unwrap_or(def)
    }
    fn get_rel_table(&self, tbl: usize, slot: u16) -> Option<usize> {
        let p = self.field_pos(tbl, slot)?;
        let uoff = self.u32_at(p)? as usize;
        let target = p.checked_add(uoff)?;
        if target + 4 <= self.buf.len() { Some(target) } else { None }
    }
    fn get_string(&self, tbl: usize, slot: u16) -> Option<String> {
        let sp = self.get_rel_table(tbl, slot)?;
        let len = self.u32_at(sp)? as usize;
        let bytes = self.buf.get(sp + 4..sp + 4 + len)?;
        let s = core::str::from_utf8(bytes).ok()?;
        Some(String::from(s))
    }
    fn get_offset_vector(&self, tbl: usize, slot: u16) -> Option<Vec<usize>> {
        let vp = self.get_rel_table(tbl, slot)?;
        let count = self.u32_at(vp)? as usize;
        if count > (self.buf.len() - (vp + 4)) / 4 {
            return None;
        }
        let mut out = Vec::with_capacity(count);
        for i in 0..count {
            let ep = vp + 4 + i * 4;
            let uoff = self.u32_at(ep)? as usize;
            let target = ep.checked_add(uoff)?;
            if target >= self.buf.len() { return None; }
            out.push(target);
        }
        Some(out)
    }
    fn get_pair_i64_vector(&self, tbl: usize, slot: u16) -> Option<Vec<(i64, i64)>> {
        let vp = self.get_rel_table(tbl, slot)?;
        let count = self.u32_at(vp)? as usize;
        if count > (self.buf.len() - (vp + 4)) / 16 {
            return None;
        }
        let mut out = Vec::with_capacity(count);
        for i in 0..count {
            let ep = vp + 4 + i * 16;
            out.push((self.i64_at(ep)?, self.i64_at(ep + 8)?));
        }
        Some(out)
    }
}

fn decode_field(v: &FbView<'_>, tbl: usize) -> Option<WireField> {
    let name = v.get_string(tbl, 0)?;
    let nullable = v.get_u8(tbl, 1, 0) != 0;
    let ttag = v.get_u8(tbl, 2, 0);
    let ttbl = v.get_rel_table(tbl, 3)?;
    let wire_type = match ttag {
        ARROW_TYPE_INT => WireType::Int {
            bit_width: v.get_i32(ttbl, 0, 32),
            is_signed: v.get_u8(ttbl, 1, 0) != 0,
        },
        ARROW_TYPE_FLOATING_POINT => WireType::Float64,
        ARROW_TYPE_UTF8 => WireType::Utf8,
        ARROW_TYPE_LIST => WireType::List,
        ARROW_TYPE_STRUCT => WireType::Struct,
        _ => return None,
    };
    let dictionary = if let Some(dtbl) = v.get_rel_table(tbl, 4) {
        let id = v.get_i64(dtbl, 0, 0);
        let idx_tbl = v.get_rel_table(dtbl, 1)?;
        let index_bit_width = v.get_i32(idx_tbl, 0, 16);
        let is_ordered = v.get_u8(dtbl, 2, 0) != 0;
        Some(DictEncodingMeta { id, index_bit_width, is_ordered })
    } else {
        None
    };
    let mut children = Vec::new();
    if let Some(ch_offs) = v.get_offset_vector(tbl, 5) {
        for c in ch_offs {
            children.push(decode_field(v, c)?);
        }
    }
    Some(WireField { name, nullable, wire_type, dictionary, children })
}

fn decode_record_batch_table(v: &FbView<'_>, tbl: usize) -> Option<WireRecordBatch> {
    let length = v.get_i64(tbl, 0, 0);
    let nodes = v
        .get_pair_i64_vector(tbl, 1)?
        .into_iter()
        .map(|(length, null_count)| FieldNodeMeta { length, null_count })
        .collect();
    let buffers = v
        .get_pair_i64_vector(tbl, 2)?
        .into_iter()
        .map(|(offset, length)| BufferMeta { offset, length })
        .collect();
    let compression = v.get_rel_table(tbl, 3).map(|ctbl| BodyCompressionMeta {
        codec: v.get_u8(ctbl, 0, 0) as i8,
        method: v.get_u8(ctbl, 1, 0) as i8,
    });
    Some(WireRecordBatch { length, nodes, buffers, compression })
}

pub fn decode_ipc_message(buf: &[u8]) -> Option<WireMessage> {
    let v = FbView { buf };
    let root = v.u32_at(0)? as usize;
    if root + 4 > buf.len() {
        return None;
    }
    let version = v.get_i16(root, 0, 0);
    let hdr_type = v.get_u8(root, 1, 0);
    let hdr_tbl = v.get_rel_table(root, 2)?;
    let body_length = v.get_i64(root, 3, 0);

    let header = match hdr_type {
        MSG_HEADER_SCHEMA => {
            let foffs = v.get_offset_vector(hdr_tbl, 1)?;
            let mut fields = Vec::with_capacity(foffs.len());
            for f in foffs {
                fields.push(decode_field(&v, f)?);
            }
            WireMessageHeader::Schema(WireSchema { fields })
        }
        MSG_HEADER_RECORD_BATCH => {
            WireMessageHeader::RecordBatch(decode_record_batch_table(&v, hdr_tbl)?)
        }
        MSG_HEADER_DICTIONARY_BATCH => {
            let id = v.get_i64(hdr_tbl, 0, 0);
            let rbtbl = v.get_rel_table(hdr_tbl, 1)?;
            let data = decode_record_batch_table(&v, rbtbl)?;
            let is_delta = v.get_u8(hdr_tbl, 2, 0) != 0;
            WireMessageHeader::DictionaryBatch(WireDictionaryBatch { id, data, is_delta })
        }
        _ => return None,
    };

    Some(WireMessage { version, header, body_length })
}
