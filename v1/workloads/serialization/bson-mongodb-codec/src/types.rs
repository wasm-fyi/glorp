use alloc::string::String;
use alloc::vec::Vec;
use byteorder::{BigEndian, ByteOrder, LittleEndian};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum ElementType {
    Double = 0x01,
    Utf8String = 0x02,
    Document = 0x03,
    Array = 0x04,
    Binary = 0x05,
    ObjectId = 0x07,
    Boolean = 0x08,
    UtcDateTime = 0x09,
    Null = 0x0A,
    Regex = 0x0B,
    Int32 = 0x10,
    Timestamp = 0x11,
    Int64 = 0x12,
    Decimal128 = 0x13,
    MinKey = 0xFF,
    MaxKey = 0x7F,
}

impl ElementType {
    pub fn from_u8(b: u8) -> Option<Self> {
        match b {
            0x01 => Some(Self::Double),
            0x02 => Some(Self::Utf8String),
            0x03 => Some(Self::Document),
            0x04 => Some(Self::Array),
            0x05 => Some(Self::Binary),
            0x07 => Some(Self::ObjectId),
            0x08 => Some(Self::Boolean),
            0x09 => Some(Self::UtcDateTime),
            0x0A => Some(Self::Null),
            0x0B => Some(Self::Regex),
            0x10 => Some(Self::Int32),
            0x11 => Some(Self::Timestamp),
            0x12 => Some(Self::Int64),
            0x13 => Some(Self::Decimal128),
            0xFF => Some(Self::MinKey),
            0x7F => Some(Self::MaxKey),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum BinarySubtype {
    Generic = 0x00,
    Function = 0x01,
    BinaryOld = 0x02,
    UuidOld = 0x03,
    Uuid = 0x04,
    Md5 = 0x05,
    Encrypted = 0x06,
    CompressedTimeSeries = 0x07,
    UserDefined(u8),
}

impl BinarySubtype {
    pub fn to_u8(self) -> u8 {
        match self {
            Self::Generic => 0x00,
            Self::Function => 0x01,
            Self::BinaryOld => 0x02,
            Self::UuidOld => 0x03,
            Self::Uuid => 0x04,
            Self::Md5 => 0x05,
            Self::Encrypted => 0x06,
            Self::CompressedTimeSeries => 0x07,
            Self::UserDefined(v) => v,
        }
    }

    pub fn from_u8(v: u8) -> Result<Self, BsonError> {
        match v {
            0x00 => Ok(Self::Generic),
            0x01 => Ok(Self::Function),
            0x02 => Ok(Self::BinaryOld),
            0x03 => Ok(Self::UuidOld),
            0x04 => Ok(Self::Uuid),
            0x05 => Ok(Self::Md5),
            0x06 => Ok(Self::Encrypted),
            0x07 => Ok(Self::CompressedTimeSeries),
            0x80..=0xFF => Ok(Self::UserDefined(v)),
            _ => Err(BsonError::InvalidBinarySubtype(v)),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ObjectId {
    pub bytes: [u8; 12],
}

impl ObjectId {
    pub fn from_parts(timestamp_sec: u32, random_proc: u64, counter: u32) -> Self {
        let mut bytes = [0u8; 12];
        BigEndian::write_u32(&mut bytes[0..4], timestamp_sec);
        bytes[4] = ((random_proc >> 32) & 0xFF) as u8;
        bytes[5] = ((random_proc >> 24) & 0xFF) as u8;
        bytes[6] = ((random_proc >> 16) & 0xFF) as u8;
        bytes[7] = ((random_proc >> 8) & 0xFF) as u8;
        bytes[8] = (random_proc & 0xFF) as u8;
        bytes[9] = ((counter >> 16) & 0xFF) as u8;
        bytes[10] = ((counter >> 8) & 0xFF) as u8;
        bytes[11] = (counter & 0xFF) as u8;
        Self { bytes }
    }

    pub fn timestamp(&self) -> u32 {
        BigEndian::read_u32(&self.bytes[0..4])
    }
}

/// IEEE 754-2008 128-bit decimal floating point in Binary Integer Decimal (BID) encoding,
/// stored in BSON as 16 little-endian bytes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Decimal128 {
    pub bytes: [u8; 16],
}

impl Decimal128 {
    pub const BIAS: i32 = 6176;

    pub fn from_scaled_i128(coeff: i128, exp: i32) -> Result<Self, BsonError> {
        let sign = coeff < 0;
        let abs_coeff: u128 = coeff.unsigned_abs();
        let biased_exp = exp + Self::BIAS;
        if !(0..=12287).contains(&biased_exp) {
            return Err(BsonError::InvalidDecimal128);
        }
        // Standard BID encoding when top 4 bits of 113-bit significand < 2^113
        if abs_coeff >= (1u128 << 113) {
            return Err(BsonError::InvalidDecimal128);
        }
        let exp_bits = (biased_exp as u128) << 113;
        let sign_bit = if sign { 1u128 << 127 } else { 0 };
        let raw = sign_bit | exp_bits | abs_coeff;
        let mut bytes = [0u8; 16];
        LittleEndian::write_u128(&mut bytes, raw);
        Ok(Self { bytes })
    }

    pub fn decode_parts(&self) -> (bool, i32, u128) {
        let raw = LittleEndian::read_u128(&self.bytes);
        let sign = (raw >> 127) != 0;
        let top2 = (raw >> 125) & 0x3;
        if top2 == 3 {
            // 114-bit significand or special (Inf/NaN) in IEEE 754-2008 BID
            let exp_bits = ((raw >> 111) & 0x3FFF) as i32;
            let coeff = (raw & ((1u128 << 111) - 1)) | (1u128 << 113);
            (sign, exp_bits - Self::BIAS, coeff)
        } else {
            let exp_bits = ((raw >> 113) & 0x3FFF) as i32;
            let coeff = raw & ((1u128 << 113) - 1);
            (sign, exp_bits - Self::BIAS, coeff)
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum BsonValue {
    Double(f64),
    String(String),
    Document(BsonDocument),
    Array(Vec<BsonValue>),
    Binary { subtype: BinarySubtype, data: Vec<u8> },
    ObjectId(ObjectId),
    Boolean(bool),
    UtcDateTime(i64),
    Null,
    Regex { pattern: String, options: String },
    Int32(i32),
    Timestamp { increment: u32, timestamp: u32 },
    Int64(i64),
    Decimal128(Decimal128),
    MinKey,
    MaxKey,
}

#[derive(Debug, Clone, PartialEq)]
pub struct BsonDocument {
    pub entries: Vec<(String, BsonValue)>,
}

impl BsonDocument {
    pub fn new() -> Self {
        Self { entries: Vec::new() }
    }

    pub fn insert(&mut self, key: impl Into<String>, value: BsonValue) {
        self.entries.push((key.into(), value));
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BsonError {
    UnexpectedEof,
    InvalidDocumentSize,
    MissingNullTerminator,
    InteriorNullInCString,
    InvalidUtf8,
    InvalidElementType(u8),
    InvalidBoolean(u8),
    InvalidBinarySubtype(u8),
    InvalidStringLength,
    InvalidDecimal128,
    InvalidArrayIndex,
    TrailingBytes,
    DepthExceeded,
    UnclosedFrame,
}
