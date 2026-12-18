use alloc::string::ToString;
use alloc::vec::Vec;
use byteorder::{ByteOrder, LittleEndian};

use crate::types::{BinarySubtype, BsonDocument, BsonError, BsonValue, Decimal128, ElementType, ObjectId};

const MAX_DEPTH: usize = 64;

#[derive(Debug, Clone)]
pub struct CStringIndexEntry<'a> {
    pub key: &'a str,
    pub elem_type: ElementType,
    pub value_offset: usize,
}

/// Zero-copy CString key index built in a single scan over a BSON document header+fields
/// so callers can jump directly to any top-level key without decoding sibling subtrees.
pub struct CStringKeyIndex<'a> {
    buf: &'a [u8],
    pub entries: Vec<CStringIndexEntry<'a>>,
}

impl<'a> CStringKeyIndex<'a> {
    pub fn build(buf: &'a [u8]) -> Result<Self, BsonError> {
        if buf.len() < 5 {
            return Err(BsonError::UnexpectedEof);
        }
        let doc_len = LittleEndian::read_i32(&buf[0..4]);
        if doc_len < 5 || doc_len as usize != buf.len() {
            return Err(BsonError::InvalidDocumentSize);
        }
        if buf[buf.len() - 1] != 0x00 {
            return Err(BsonError::MissingNullTerminator);
        }

        let mut entries = Vec::new();
        let mut pos = 4usize;
        let end = buf.len() - 1;
        while pos < end {
            let tag_byte = buf[pos];
            pos += 1;
            let elem_type = ElementType::from_u8(tag_byte).ok_or(BsonError::InvalidElementType(tag_byte))?;
            let (key, next_pos) = read_cstring_slice(buf, pos, end)?;
            pos = next_pos;
            let value_offset = pos;
            let val_len = skip_value(buf, elem_type, pos, end)?;
            pos += val_len;
            entries.push(CStringIndexEntry {
                key,
                elem_type,
                value_offset,
            });
        }
        if pos != end {
            return Err(BsonError::InvalidDocumentSize);
        }
        Ok(Self { buf, entries })
    }

    pub fn lookup(&self, key: &str) -> Option<&CStringIndexEntry<'a>> {
        self.entries.iter().find(|e| e.key == key)
    }

    pub fn read_i64(&self, key: &str) -> Option<i64> {
        let e = self.lookup(key)?;
        if e.elem_type != ElementType::Int64 || e.value_offset + 8 > self.buf.len() {
            return None;
        }
        Some(LittleEndian::read_i64(&self.buf[e.value_offset..e.value_offset + 8]))
    }

    pub fn read_str(&self, key: &str) -> Option<&'a str> {
        let e = self.lookup(key)?;
        if e.elem_type != ElementType::Utf8String || e.value_offset + 4 > self.buf.len() {
            return None;
        }
        let slen = LittleEndian::read_i32(&self.buf[e.value_offset..e.value_offset + 4]);
        if slen < 1 {
            return None;
        }
        let start = e.value_offset + 4;
        let end = start + (slen as usize) - 1;
        if end >= self.buf.len() || self.buf[end] != 0 {
            return None;
        }
        core::str::from_utf8(&self.buf[start..end]).ok()
    }
}

fn read_cstring_slice<'a>(buf: &'a [u8], start: usize, limit: usize) -> Result<(&'a str, usize), BsonError> {
    let mut i = start;
    while i < limit {
        if buf[i] == 0x00 {
            let s = core::str::from_utf8(&buf[start..i]).map_err(|_| BsonError::InvalidUtf8)?;
            return Ok((s, i + 1));
        }
        i += 1;
    }
    Err(BsonError::MissingNullTerminator)
}

fn skip_value(buf: &[u8], elem: ElementType, pos: usize, limit: usize) -> Result<usize, BsonError> {
    let need = |n: usize| -> Result<usize, BsonError> {
        if pos.checked_add(n).map_or(true, |e| e > limit) {
            Err(BsonError::UnexpectedEof)
        } else {
            Ok(n)
        }
    };
    match elem {
        ElementType::Double | ElementType::UtcDateTime | ElementType::Timestamp | ElementType::Int64 => need(8),
        ElementType::Int32 => need(4),
        ElementType::Boolean => need(1),
        ElementType::Null | ElementType::MinKey | ElementType::MaxKey => Ok(0),
        ElementType::ObjectId => need(12),
        ElementType::Decimal128 => need(16),
        ElementType::Utf8String => {
            need(4)?;
            let slen = LittleEndian::read_i32(&buf[pos..pos + 4]);
            if slen < 1 {
                return Err(BsonError::InvalidStringLength);
            }
            let total = 4usize + (slen as usize);
            need(total)?;
            if buf[pos + total - 1] != 0x00 {
                return Err(BsonError::MissingNullTerminator);
            }
            Ok(total)
        }
        ElementType::Document | ElementType::Array => {
            need(4)?;
            let dlen = LittleEndian::read_i32(&buf[pos..pos + 4]);
            if dlen < 5 {
                return Err(BsonError::InvalidDocumentSize);
            }
            let total = dlen as usize;
            need(total)?;
            if buf[pos + total - 1] != 0x00 {
                return Err(BsonError::MissingNullTerminator);
            }
            Ok(total)
        }
        ElementType::Binary => {
            need(5)?;
            let blen = LittleEndian::read_i32(&buf[pos..pos + 4]);
            if blen < 0 {
                return Err(BsonError::InvalidStringLength);
            }
            need(5 + blen as usize)
        }
        ElementType::Regex => {
            let (_, p1) = read_cstring_slice(buf, pos, limit)?;
            let (_, p2) = read_cstring_slice(buf, p1, limit)?;
            Ok(p2 - pos)
        }
    }
}

pub fn decode_document(buf: &[u8]) -> Result<BsonDocument, BsonError> {
    let (doc, consumed) = decode_doc_at(buf, 0)?;
    if consumed != buf.len() {
        return Err(BsonError::TrailingBytes);
    }
    Ok(doc)
}

fn decode_doc_at(buf: &[u8], depth: usize) -> Result<(BsonDocument, usize), BsonError> {
    if depth > MAX_DEPTH {
        return Err(BsonError::DepthExceeded);
    }
    if buf.len() < 5 {
        return Err(BsonError::UnexpectedEof);
    }
    let total_len = LittleEndian::read_i32(&buf[0..4]);
    if total_len < 5 || (total_len as usize) > buf.len() {
        return Err(BsonError::InvalidDocumentSize);
    }
    let doc_end = total_len as usize;
    if buf[doc_end - 1] != 0x00 {
        return Err(BsonError::MissingNullTerminator);
    }

    let mut pos = 4usize;
    let body_end = doc_end - 1;
    let mut doc = BsonDocument::new();

    while pos < body_end {
        let tag_byte = buf[pos];
        pos += 1;
        let elem = ElementType::from_u8(tag_byte).ok_or(BsonError::InvalidElementType(tag_byte))?;
        let (key, next_pos) = read_cstring_slice(buf, pos, body_end)?;
        pos = next_pos;
        let (val, val_len) = decode_value(&buf[pos..body_end], elem, depth)?;
        pos += val_len;
        doc.insert(key.to_string(), val);
    }

    if pos != body_end {
        return Err(BsonError::InvalidDocumentSize);
    }
    Ok((doc, doc_end))
}

fn decode_value(buf: &[u8], elem: ElementType, depth: usize) -> Result<(BsonValue, usize), BsonError> {
    match elem {
        ElementType::Double => {
            if buf.len() < 8 { return Err(BsonError::UnexpectedEof); }
            Ok((BsonValue::Double(LittleEndian::read_f64(&buf[0..8])), 8))
        }
        ElementType::Utf8String => {
            if buf.len() < 4 { return Err(BsonError::UnexpectedEof); }
            let slen = LittleEndian::read_i32(&buf[0..4]);
            if slen < 1 { return Err(BsonError::InvalidStringLength); }
            let total = 4 + (slen as usize);
            if buf.len() < total { return Err(BsonError::UnexpectedEof); }
            if buf[total - 1] != 0x00 { return Err(BsonError::MissingNullTerminator); }
            let s = core::str::from_utf8(&buf[4..total - 1]).map_err(|_| BsonError::InvalidUtf8)?;
            Ok((BsonValue::String(s.to_string()), total))
        }
        ElementType::Document => {
            let (sub, len) = decode_doc_at(buf, depth + 1)?;
            Ok((BsonValue::Document(sub), len))
        }
        ElementType::Array => {
            let (sub, len) = decode_doc_at(buf, depth + 1)?;
            let mut arr = Vec::with_capacity(sub.entries.len());
            for (expected_idx, (k, v)) in sub.entries.into_iter().enumerate() {
                let parsed = k.parse::<usize>().map_err(|_| BsonError::InvalidArrayIndex)?;
                if parsed != expected_idx {
                    return Err(BsonError::InvalidArrayIndex);
                }
                arr.push(v);
            }
            Ok((BsonValue::Array(arr), len))
        }
        ElementType::Binary => {
            if buf.len() < 5 { return Err(BsonError::UnexpectedEof); }
            let blen = LittleEndian::read_i32(&buf[0..4]);
            if blen < 0 { return Err(BsonError::InvalidStringLength); }
            let subtype = BinarySubtype::from_u8(buf[4])?;
            let total = 5 + (blen as usize);
            if buf.len() < total { return Err(BsonError::UnexpectedEof); }
            let payload = if matches!(subtype, BinarySubtype::BinaryOld) {
                if blen < 4 { return Err(BsonError::UnexpectedEof); }
                let inner = LittleEndian::read_i32(&buf[5..9]);
                if inner < 0 || (inner as usize) + 4 != (blen as usize) {
                    return Err(BsonError::InvalidStringLength);
                }
                buf[9..total].to_vec()
            } else {
                buf[5..total].to_vec()
            };
            Ok((BsonValue::Binary { subtype, data: payload }, total))
        }
        ElementType::ObjectId => {
            if buf.len() < 12 { return Err(BsonError::UnexpectedEof); }
            let mut bytes = [0u8; 12];
            bytes.copy_from_slice(&buf[0..12]);
            Ok((BsonValue::ObjectId(ObjectId { bytes }), 12))
        }
        ElementType::Boolean => {
            if buf.is_empty() { return Err(BsonError::UnexpectedEof); }
            match buf[0] {
                0 => Ok((BsonValue::Boolean(false), 1)),
                1 => Ok((BsonValue::Boolean(true), 1)),
                other => Err(BsonError::InvalidBoolean(other)),
            }
        }
        ElementType::UtcDateTime => {
            if buf.len() < 8 { return Err(BsonError::UnexpectedEof); }
            Ok((BsonValue::UtcDateTime(LittleEndian::read_i64(&buf[0..8])), 8))
        }
        ElementType::Null => Ok((BsonValue::Null, 0)),
        ElementType::Regex => {
            let (pat, p1) = read_cstring_slice(buf, 0, buf.len())?;
            let (opts, p2) = read_cstring_slice(buf, p1, buf.len())?;
            Ok((BsonValue::Regex { pattern: pat.to_string(), options: opts.to_string() }, p2))
        }
        ElementType::Int32 => {
            if buf.len() < 4 { return Err(BsonError::UnexpectedEof); }
            Ok((BsonValue::Int32(LittleEndian::read_i32(&buf[0..4])), 4))
        }
        ElementType::Timestamp => {
            if buf.len() < 8 { return Err(BsonError::UnexpectedEof); }
            let inc = LittleEndian::read_u32(&buf[0..4]);
            let ts = LittleEndian::read_u32(&buf[4..8]);
            Ok((BsonValue::Timestamp { increment: inc, timestamp: ts }, 8))
        }
        ElementType::Int64 => {
            if buf.len() < 8 { return Err(BsonError::UnexpectedEof); }
            Ok((BsonValue::Int64(LittleEndian::read_i64(&buf[0..8])), 8))
        }
        ElementType::Decimal128 => {
            if buf.len() < 16 { return Err(BsonError::UnexpectedEof); }
            let mut bytes = [0u8; 16];
            bytes.copy_from_slice(&buf[0..16]);
            Ok((BsonValue::Decimal128(Decimal128 { bytes }), 16))
        }
        ElementType::MinKey => Ok((BsonValue::MinKey, 0)),
        ElementType::MaxKey => Ok((BsonValue::MaxKey, 0)),
    }
}
