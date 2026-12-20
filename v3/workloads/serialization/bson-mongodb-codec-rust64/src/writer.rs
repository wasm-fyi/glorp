use alloc::format;
use alloc::string::{String, ToString};
use alloc::vec::Vec;
use byteorder::{ByteOrder, LittleEndian};
use serde::ser::{
    Serialize, SerializeMap, SerializeSeq, SerializeStruct, SerializeTuple,
    SerializeTupleStruct, Serializer,
};

use crate::types::{BinarySubtype, BsonDocument, BsonError, BsonValue, Decimal128, ElementType, ObjectId};

/// BSON encoder featuring an explicit backpatching 32-bit length stack so nested
/// documents and arrays stream directly into a single contiguous output buffer.
pub struct BsonWriter {
    buf: Vec<u8>,
    size_stack: Vec<usize>,
}

impl BsonWriter {
    pub fn with_capacity(cap: usize) -> Self {
        Self {
            buf: Vec::with_capacity(cap),
            size_stack: Vec::with_capacity(16),
        }
    }

    pub fn clear(&mut self) {
        self.buf.clear();
        self.size_stack.clear();
    }

    pub fn push_doc_frame(&mut self) {
        let pos = self.buf.len();
        self.size_stack.push(pos);
        self.buf.extend_from_slice(&[0u8; 4]);
    }

    pub fn pop_doc_frame(&mut self) -> Result<(), BsonError> {
        let start = self.size_stack.pop().ok_or(BsonError::UnclosedFrame)?;
        self.buf.push(0x00); // Document EOO terminator
        let total_len = self.buf.len() - start;
        if total_len > i32::MAX as usize {
            return Err(BsonError::InvalidDocumentSize);
        }
        LittleEndian::write_i32(&mut self.buf[start..start + 4], total_len as i32);
        Ok(())
    }

    pub fn finish(self) -> Result<Vec<u8>, BsonError> {
        if !self.size_stack.is_empty() {
            return Err(BsonError::UnclosedFrame);
        }
        Ok(self.buf)
    }

    pub fn as_bytes(&self) -> &[u8] {
        &self.buf
    }

    fn write_cstring(&mut self, s: &str) -> Result<(), BsonError> {
        if s.as_bytes().contains(&0) {
            return Err(BsonError::InteriorNullInCString);
        }
        self.buf.extend_from_slice(s.as_bytes());
        self.buf.push(0x00);
        Ok(())
    }

    fn write_bstring(&mut self, s: &str) -> Result<(), BsonError> {
        let len_with_nul = s.len() + 1;
        if len_with_nul > i32::MAX as usize {
            return Err(BsonError::InvalidStringLength);
        }
        let mut tmp = [0u8; 4];
        LittleEndian::write_i32(&mut tmp, len_with_nul as i32);
        self.buf.extend_from_slice(&tmp);
        self.buf.extend_from_slice(s.as_bytes());
        self.buf.push(0x00);
        Ok(())
    }

    fn write_header(&mut self, elem: ElementType, key: &str) -> Result<(), BsonError> {
        self.buf.push(elem as u8);
        self.write_cstring(key)
    }

    pub fn write_double(&mut self, key: &str, v: f64) -> Result<(), BsonError> {
        self.write_header(ElementType::Double, key)?;
        let mut tmp = [0u8; 8];
        LittleEndian::write_f64(&mut tmp, v);
        self.buf.extend_from_slice(&tmp);
        Ok(())
    }

    pub fn write_string(&mut self, key: &str, v: &str) -> Result<(), BsonError> {
        self.write_header(ElementType::Utf8String, key)?;
        self.write_bstring(v)
    }

    pub fn write_bool(&mut self, key: &str, v: bool) -> Result<(), BsonError> {
        self.write_header(ElementType::Boolean, key)?;
        self.buf.push(if v { 1 } else { 0 });
        Ok(())
    }

    pub fn write_i32(&mut self, key: &str, v: i32) -> Result<(), BsonError> {
        self.write_header(ElementType::Int32, key)?;
        let mut tmp = [0u8; 4];
        LittleEndian::write_i32(&mut tmp, v);
        self.buf.extend_from_slice(&tmp);
        Ok(())
    }

    pub fn write_i64(&mut self, key: &str, v: i64) -> Result<(), BsonError> {
        self.write_header(ElementType::Int64, key)?;
        let mut tmp = [0u8; 8];
        LittleEndian::write_i64(&mut tmp, v);
        self.buf.extend_from_slice(&tmp);
        Ok(())
    }

    pub fn write_utc_datetime(&mut self, key: &str, millis: i64) -> Result<(), BsonError> {
        self.write_header(ElementType::UtcDateTime, key)?;
        let mut tmp = [0u8; 8];
        LittleEndian::write_i64(&mut tmp, millis);
        self.buf.extend_from_slice(&tmp);
        Ok(())
    }

    pub fn write_timestamp(&mut self, key: &str, inc: u32, ts: u32) -> Result<(), BsonError> {
        self.write_header(ElementType::Timestamp, key)?;
        let mut tmp = [0u8; 8];
        LittleEndian::write_u32(&mut tmp[0..4], inc);
        LittleEndian::write_u32(&mut tmp[4..8], ts);
        self.buf.extend_from_slice(&tmp);
        Ok(())
    }

    pub fn write_object_id(&mut self, key: &str, oid: &ObjectId) -> Result<(), BsonError> {
        self.write_header(ElementType::ObjectId, key)?;
        self.buf.extend_from_slice(&oid.bytes);
        Ok(())
    }

    pub fn write_decimal128(&mut self, key: &str, dec: &Decimal128) -> Result<(), BsonError> {
        self.write_header(ElementType::Decimal128, key)?;
        self.buf.extend_from_slice(&dec.bytes);
        Ok(())
    }

    pub fn write_binary(&mut self, key: &str, subtype: BinarySubtype, data: &[u8]) -> Result<(), BsonError> {
        self.write_header(ElementType::Binary, key)?;
        let mut tmp = [0u8; 4];
        let payload_len = data.len();
        if matches!(subtype, BinarySubtype::BinaryOld) {
            LittleEndian::write_i32(&mut tmp, (payload_len + 4) as i32);
            self.buf.extend_from_slice(&tmp);
            self.buf.push(subtype.to_u8());
            LittleEndian::write_i32(&mut tmp, payload_len as i32);
            self.buf.extend_from_slice(&tmp);
        } else {
            LittleEndian::write_i32(&mut tmp, payload_len as i32);
            self.buf.extend_from_slice(&tmp);
            self.buf.push(subtype.to_u8());
        }
        self.buf.extend_from_slice(data);
        Ok(())
    }

    pub fn write_null(&mut self, key: &str) -> Result<(), BsonError> {
        self.write_header(ElementType::Null, key)
    }

    pub fn write_regex(&mut self, key: &str, pattern: &str, options: &str) -> Result<(), BsonError> {
        self.write_header(ElementType::Regex, key)?;
        self.write_cstring(pattern)?;
        self.write_cstring(options)
    }

    pub fn write_value(&mut self, key: &str, val: &BsonValue) -> Result<(), BsonError> {
        match val {
            BsonValue::Double(v) => self.write_double(key, *v),
            BsonValue::String(s) => self.write_string(key, s),
            BsonValue::Document(doc) => {
                self.write_header(ElementType::Document, key)?;
                self.write_document_body(doc)
            }
            BsonValue::Array(items) => {
                self.write_header(ElementType::Array, key)?;
                self.push_doc_frame();
                for (idx, item) in items.iter().enumerate() {
                    let k = format!("{}", idx);
                    self.write_value(&k, item)?;
                }
                self.pop_doc_frame()
            }
            BsonValue::Binary { subtype, data } => self.write_binary(key, *subtype, data),
            BsonValue::ObjectId(oid) => self.write_object_id(key, oid),
            BsonValue::Boolean(b) => self.write_bool(key, *b),
            BsonValue::UtcDateTime(ms) => self.write_utc_datetime(key, *ms),
            BsonValue::Null => self.write_null(key),
            BsonValue::Regex { pattern, options } => self.write_regex(key, pattern, options),
            BsonValue::Int32(v) => self.write_i32(key, *v),
            BsonValue::Timestamp { increment, timestamp } => {
                self.write_timestamp(key, *increment, *timestamp)
            }
            BsonValue::Int64(v) => self.write_i64(key, *v),
            BsonValue::Decimal128(d) => self.write_decimal128(key, d),
            BsonValue::MinKey => self.write_header(ElementType::MinKey, key),
            BsonValue::MaxKey => self.write_header(ElementType::MaxKey, key),
        }
    }

    pub fn write_document_body(&mut self, doc: &BsonDocument) -> Result<(), BsonError> {
        self.push_doc_frame();
        for (k, v) in &doc.entries {
            self.write_value(k, v)?;
        }
        self.pop_doc_frame()
    }

    pub fn encode_document(&mut self, doc: &BsonDocument) -> Result<(), BsonError> {
        self.clear();
        self.write_document_body(doc)
    }
}

#[derive(Debug)]
pub struct SerdeBsonError(pub String);

impl core::fmt::Display for SerdeBsonError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        f.write_str(&self.0)
    }
}

impl serde::ser::Error for SerdeBsonError {
    fn custom<T: core::fmt::Display>(msg: T) -> Self {
        Self(msg.to_string())
    }
}

impl serde::ser::StdError for SerdeBsonError {}

pub fn to_bson_bytes<T: Serialize>(value: &T) -> Result<Vec<u8>, SerdeBsonError> {
    let mut writer = BsonWriter::with_capacity(512);
    let ser = RootDocSerializer { writer: &mut writer };
    value.serialize(ser)?;
    writer.finish().map_err(|e| SerdeBsonError(format!("{:?}", e)))
}

struct RootDocSerializer<'a> {
    writer: &'a mut BsonWriter,
}

impl<'a> Serializer for RootDocSerializer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;
    type SerializeSeq = serde::ser::Impossible<(), SerdeBsonError>;
    type SerializeTuple = serde::ser::Impossible<(), SerdeBsonError>;
    type SerializeTupleStruct = serde::ser::Impossible<(), SerdeBsonError>;
    type SerializeTupleVariant = serde::ser::Impossible<(), SerdeBsonError>;
    type SerializeMap = DocMapSer<'a>;
    type SerializeStruct = DocStructSer<'a>;
    type SerializeStructVariant = serde::ser::Impossible<(), SerdeBsonError>;

    fn serialize_bool(self, _: bool) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_i8(self, _: i8) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_i16(self, _: i16) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_i32(self, _: i32) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_i64(self, _: i64) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_u8(self, _: u8) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_u16(self, _: u16) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_u32(self, _: u32) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_u64(self, _: u64) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_f32(self, _: f32) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_f64(self, _: f64) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_char(self, _: char) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_str(self, _: &str) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_bytes(self, _: &[u8]) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_none(self) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_some<T: ?Sized + Serialize>(self, v: &T) -> Result<(), Self::Error> { v.serialize(self) }
    fn serialize_unit(self) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_unit_struct(self, _: &'static str) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_unit_variant(self, _: &'static str, _: u32, _: &'static str) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_newtype_struct<T: ?Sized + Serialize>(self, _: &'static str, v: &T) -> Result<(), Self::Error> { v.serialize(self) }
    fn serialize_newtype_variant<T: ?Sized + Serialize>(self, _: &'static str, _: u32, _: &'static str, _: &T) -> Result<(), Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_seq(self, _: Option<usize>) -> Result<Self::SerializeSeq, Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_tuple(self, _: usize) -> Result<Self::SerializeTuple, Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_tuple_struct(self, _: &'static str, _: usize) -> Result<Self::SerializeTupleStruct, Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }
    fn serialize_tuple_variant(self, _: &'static str, _: u32, _: &'static str, _: usize) -> Result<Self::SerializeTupleVariant, Self::Error> { Err(serde::ser::Error::custom("root must be doc")) }

    fn serialize_map(self, _len: Option<usize>) -> Result<Self::SerializeMap, Self::Error> {
        self.writer.push_doc_frame();
        Ok(DocMapSer { writer: self.writer, pending_key: None })
    }

    fn serialize_struct(self, _name: &'static str, _len: usize) -> Result<Self::SerializeStruct, Self::Error> {
        self.writer.push_doc_frame();
        Ok(DocStructSer { writer: self.writer })
    }

    fn serialize_struct_variant(self, _: &'static str, _: u32, _: &'static str, _: usize) -> Result<Self::SerializeStructVariant, Self::Error> {
        Err(serde::ser::Error::custom("root must be doc"))
    }
}

struct FieldSerializer<'a> {
    writer: &'a mut BsonWriter,
    key: &'a str,
}

impl<'a> Serializer for FieldSerializer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;
    type SerializeSeq = ArraySeqSer<'a>;
    type SerializeTuple = ArraySeqSer<'a>;
    type SerializeTupleStruct = ArraySeqSer<'a>;
    type SerializeTupleVariant = serde::ser::Impossible<(), SerdeBsonError>;
    type SerializeMap = DocMapSer<'a>;
    type SerializeStruct = DocStructSer<'a>;
    type SerializeStructVariant = serde::ser::Impossible<(), SerdeBsonError>;

    fn serialize_bool(self, v: bool) -> Result<(), Self::Error> {
        self.writer.write_bool(self.key, v).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_i8(self, v: i8) -> Result<(), Self::Error> { self.serialize_i32(v as i32) }
    fn serialize_i16(self, v: i16) -> Result<(), Self::Error> { self.serialize_i32(v as i32) }
    fn serialize_i32(self, v: i32) -> Result<(), Self::Error> {
        self.writer.write_i32(self.key, v).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_i64(self, v: i64) -> Result<(), Self::Error> {
        self.writer.write_i64(self.key, v).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_u8(self, v: u8) -> Result<(), Self::Error> { self.serialize_i32(v as i32) }
    fn serialize_u16(self, v: u16) -> Result<(), Self::Error> { self.serialize_i32(v as i32) }
    fn serialize_u32(self, v: u32) -> Result<(), Self::Error> { self.serialize_i64(v as i64) }
    fn serialize_u64(self, v: u64) -> Result<(), Self::Error> { self.serialize_i64(v as i64) }
    fn serialize_f32(self, v: f32) -> Result<(), Self::Error> { self.serialize_f64(v as f64) }
    fn serialize_f64(self, v: f64) -> Result<(), Self::Error> {
        self.writer.write_double(self.key, v).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_char(self, v: char) -> Result<(), Self::Error> {
        let mut b = [0u8; 4];
        self.serialize_str(v.encode_utf8(&mut b))
    }
    fn serialize_str(self, v: &str) -> Result<(), Self::Error> {
        self.writer.write_string(self.key, v).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_bytes(self, v: &[u8]) -> Result<(), Self::Error> {
        self.writer
            .write_binary(self.key, BinarySubtype::Generic, v)
            .map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_none(self) -> Result<(), Self::Error> {
        self.writer.write_null(self.key).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_some<T: ?Sized + Serialize>(self, v: &T) -> Result<(), Self::Error> { v.serialize(self) }
    fn serialize_unit(self) -> Result<(), Self::Error> {
        self.writer.write_null(self.key).map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_unit_struct(self, _: &'static str) -> Result<(), Self::Error> { self.serialize_unit() }
    fn serialize_unit_variant(self, _: &'static str, _: u32, variant: &'static str) -> Result<(), Self::Error> {
        self.serialize_str(variant)
    }
    fn serialize_newtype_struct<T: ?Sized + Serialize>(self, _: &'static str, v: &T) -> Result<(), Self::Error> {
        v.serialize(self)
    }
    fn serialize_newtype_variant<T: ?Sized + Serialize>(self, _: &'static str, _: u32, variant: &'static str, v: &T) -> Result<(), Self::Error> {
        self.writer.write_header(ElementType::Document, self.key).map_err(|e| SerdeBsonError(format!("{:?}", e)))?;
        self.writer.push_doc_frame();
        v.serialize(FieldSerializer { writer: self.writer, key: variant })?;
        self.writer.pop_doc_frame().map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
    fn serialize_seq(self, _: Option<usize>) -> Result<Self::SerializeSeq, Self::Error> {
        self.writer.write_header(ElementType::Array, self.key).map_err(|e| SerdeBsonError(format!("{:?}", e)))?;
        self.writer.push_doc_frame();
        Ok(ArraySeqSer { writer: self.writer, index: 0 })
    }
    fn serialize_tuple(self, len: usize) -> Result<Self::SerializeTuple, Self::Error> {
        self.serialize_seq(Some(len))
    }
    fn serialize_tuple_struct(self, _: &'static str, len: usize) -> Result<Self::SerializeTupleStruct, Self::Error> {
        self.serialize_seq(Some(len))
    }
    fn serialize_tuple_variant(self, _: &'static str, _: u32, _: &'static str, _: usize) -> Result<Self::SerializeTupleVariant, Self::Error> {
        Err(serde::ser::Error::custom("unsupported tuple variant"))
    }
    fn serialize_map(self, _: Option<usize>) -> Result<Self::SerializeMap, Self::Error> {
        self.writer.write_header(ElementType::Document, self.key).map_err(|e| SerdeBsonError(format!("{:?}", e)))?;
        self.writer.push_doc_frame();
        Ok(DocMapSer { writer: self.writer, pending_key: None })
    }
    fn serialize_struct(self, _: &'static str, _: usize) -> Result<Self::SerializeStruct, Self::Error> {
        self.writer.write_header(ElementType::Document, self.key).map_err(|e| SerdeBsonError(format!("{:?}", e)))?;
        self.writer.push_doc_frame();
        Ok(DocStructSer { writer: self.writer })
    }
    fn serialize_struct_variant(self, _: &'static str, _: u32, _: &'static str, _: usize) -> Result<Self::SerializeStructVariant, Self::Error> {
        Err(serde::ser::Error::custom("unsupported struct variant"))
    }
}

struct DocStructSer<'a> {
    writer: &'a mut BsonWriter,
}

impl<'a> SerializeStruct for DocStructSer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;

    fn serialize_field<T: ?Sized + Serialize>(&mut self, key: &'static str, value: &T) -> Result<(), Self::Error> {
        value.serialize(FieldSerializer { writer: self.writer, key })
    }

    fn end(self) -> Result<(), Self::Error> {
        self.writer.pop_doc_frame().map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
}

struct DocMapSer<'a> {
    writer: &'a mut BsonWriter,
    pending_key: Option<String>,
}

struct KeyCapture;
impl Serializer for KeyCapture {
    type Ok = String;
    type Error = SerdeBsonError;
    type SerializeSeq = serde::ser::Impossible<String, SerdeBsonError>;
    type SerializeTuple = serde::ser::Impossible<String, SerdeBsonError>;
    type SerializeTupleStruct = serde::ser::Impossible<String, SerdeBsonError>;
    type SerializeTupleVariant = serde::ser::Impossible<String, SerdeBsonError>;
    type SerializeMap = serde::ser::Impossible<String, SerdeBsonError>;
    type SerializeStruct = serde::ser::Impossible<String, SerdeBsonError>;
    type SerializeStructVariant = serde::ser::Impossible<String, SerdeBsonError>;
    fn serialize_str(self, v: &str) -> Result<String, Self::Error> { Ok(v.to_string()) }
    fn serialize_bool(self, _: bool) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_i8(self, _: i8) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_i16(self, _: i16) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_i32(self, _: i32) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_i64(self, _: i64) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_u8(self, _: u8) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_u16(self, _: u16) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_u32(self, _: u32) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_u64(self, _: u64) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_f32(self, _: f32) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_f64(self, _: f64) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_char(self, _: char) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_bytes(self, _: &[u8]) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_none(self) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_some<T: ?Sized + Serialize>(self, _: &T) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_unit(self) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_unit_struct(self, _: &'static str) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_unit_variant(self, _: &'static str, _: u32, _: &'static str) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_newtype_struct<T: ?Sized + Serialize>(self, _: &'static str, _: &T) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_newtype_variant<T: ?Sized + Serialize>(self, _: &'static str, _: u32, _: &'static str, _: &T) -> Result<String, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_seq(self, _: Option<usize>) -> Result<Self::SerializeSeq, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_tuple(self, _: usize) -> Result<Self::SerializeTuple, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_tuple_struct(self, _: &'static str, _: usize) -> Result<Self::SerializeTupleStruct, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_tuple_variant(self, _: &'static str, _: u32, _: &'static str, _: usize) -> Result<Self::SerializeTupleVariant, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_map(self, _: Option<usize>) -> Result<Self::SerializeMap, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_struct(self, _: &'static str, _: usize) -> Result<Self::SerializeStruct, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
    fn serialize_struct_variant(self, _: &'static str, _: u32, _: &'static str, _: usize) -> Result<Self::SerializeStructVariant, Self::Error> { Err(serde::ser::Error::custom("key must be str")) }
}

impl<'a> SerializeMap for DocMapSer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;

    fn serialize_key<T: ?Sized + Serialize>(&mut self, key: &T) -> Result<(), Self::Error> {
        self.pending_key = Some(key.serialize(KeyCapture)?);
        Ok(())
    }

    fn serialize_value<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        let key = self.pending_key.take().ok_or_else(|| serde::ser::Error::custom("missing key"))?;
        value.serialize(FieldSerializer { writer: self.writer, key: &key })
    }

    fn end(self) -> Result<(), Self::Error> {
        self.writer.pop_doc_frame().map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
}

struct ArraySeqSer<'a> {
    writer: &'a mut BsonWriter,
    index: usize,
}

impl<'a> SerializeSeq for ArraySeqSer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;

    fn serialize_element<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        let k = format!("{}", self.index);
        self.index += 1;
        value.serialize(FieldSerializer { writer: self.writer, key: &k })
    }

    fn end(self) -> Result<(), Self::Error> {
        self.writer.pop_doc_frame().map_err(|e| SerdeBsonError(format!("{:?}", e)))
    }
}

impl<'a> SerializeTuple for ArraySeqSer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;
    fn serialize_element<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        SerializeSeq::serialize_element(self, value)
    }
    fn end(self) -> Result<(), Self::Error> { SerializeSeq::end(self) }
}

impl<'a> SerializeTupleStruct for ArraySeqSer<'a> {
    type Ok = ();
    type Error = SerdeBsonError;
    fn serialize_field<T: ?Sized + Serialize>(&mut self, value: &T) -> Result<(), Self::Error> {
        SerializeSeq::serialize_element(self, value)
    }
    fn end(self) -> Result<(), Self::Error> { SerializeSeq::end(self) }
}
