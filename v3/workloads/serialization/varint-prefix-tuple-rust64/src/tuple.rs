use alloc::string::String;
use alloc::vec::Vec;
use core::cmp::Ordering;
use smallvec::SmallVec;

pub const TAG_NULL: u8 = 0x00;
pub const TAG_BYTES: u8 = 0x01;
pub const TAG_STRING: u8 = 0x02;
pub const TAG_NESTED: u8 = 0x05;
pub const TAG_INT_ZERO: u8 = 0x14;
pub const TAG_FLOAT32: u8 = 0x20;
pub const TAG_FLOAT64: u8 = 0x21;
pub const TAG_FALSE: u8 = 0x26;
pub const TAG_TRUE: u8 = 0x27;
pub const TAG_UUID: u8 = 0x30;

pub type KeyBuf = SmallVec<[u8; 96]>;

#[derive(Clone, Debug)]
pub enum TupleElem {
    Null,
    Bytes(Vec<u8>),
    Utf8(String),
    Nested(Vec<TupleElem>),
    Int(i64),
    Float32(f32),
    Float64(f64),
    Bool(bool),
    Uuid([u8; 16]),
}

impl TupleElem {
    #[inline]
    fn type_rank(&self) -> u8 {
        match self {
            TupleElem::Null => 0,
            TupleElem::Bytes(_) => 1,
            TupleElem::Utf8(_) => 2,
            TupleElem::Nested(_) => 3,
            TupleElem::Int(_) => 4,
            TupleElem::Float32(_) => 5,
            TupleElem::Float64(_) => 6,
            TupleElem::Bool(_) => 7,
            TupleElem::Uuid(_) => 8,
        }
    }
}

#[inline]
fn f32_order_bits(v: f32) -> u32 {
    let bits = v.to_bits();
    if (bits & 0x8000_0000) != 0 {
        !bits
    } else {
        bits ^ 0x8000_0000
    }
}

#[inline]
fn f32_from_order_bits(ord: u32) -> f32 {
    let bits = if (ord & 0x8000_0000) != 0 {
        ord ^ 0x8000_0000
    } else {
        !ord
    };
    f32::from_bits(bits)
}

#[inline]
fn f64_order_bits(v: f64) -> u64 {
    let bits = v.to_bits();
    if (bits & 0x8000_0000_0000_0000) != 0 {
        !bits
    } else {
        bits ^ 0x8000_0000_0000_0000
    }
}

#[inline]
fn f64_from_order_bits(ord: u64) -> f64 {
    let bits = if (ord & 0x8000_0000_0000_0000) != 0 {
        ord ^ 0x8000_0000_0000_0000
    } else {
        !ord
    };
    f64::from_bits(bits)
}

impl PartialEq for TupleElem {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}

impl Eq for TupleElem {}

impl PartialOrd for TupleElem {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for TupleElem {
    fn cmp(&self, other: &Self) -> Ordering {
        let ra = self.type_rank();
        let rb = other.type_rank();
        if ra != rb {
            return ra.cmp(&rb);
        }
        match (self, other) {
            (TupleElem::Null, TupleElem::Null) => Ordering::Equal,
            (TupleElem::Bytes(a), TupleElem::Bytes(b)) => a.cmp(b),
            (TupleElem::Utf8(a), TupleElem::Utf8(b)) => a.as_bytes().cmp(b.as_bytes()),
            (TupleElem::Nested(a), TupleElem::Nested(b)) => compare_slice(a, b),
            (TupleElem::Int(a), TupleElem::Int(b)) => a.cmp(b),
            (TupleElem::Float32(a), TupleElem::Float32(b)) => {
                f32_order_bits(*a).cmp(&f32_order_bits(*b))
            }
            (TupleElem::Float64(a), TupleElem::Float64(b)) => {
                f64_order_bits(*a).cmp(&f64_order_bits(*b))
            }
            (TupleElem::Bool(a), TupleElem::Bool(b)) => a.cmp(b),
            (TupleElem::Uuid(a), TupleElem::Uuid(b)) => a.cmp(b),
            _ => Ordering::Equal,
        }
    }
}

pub fn compare_slice(a: &[TupleElem], b: &[TupleElem]) -> Ordering {
    let n = a.len().min(b.len());
    for i in 0..n {
        let c = a[i].cmp(&b[i]);
        if c != Ordering::Equal {
            return c;
        }
    }
    a.len().cmp(&b.len())
}

fn encode_escaped_bytes(out: &mut KeyBuf, data: &[u8]) {
    for &b in data {
        out.push(b);
        if b == 0x00 {
            out.push(0xFF);
        }
    }
    out.push(0x00);
}

fn encode_int64(out: &mut KeyBuf, val: i64) {
    if val == 0 {
        out.push(TAG_INT_ZERO);
        return;
    }
    if val > 0 {
        let be = (val as u64).to_be_bytes();
        let start = be.iter().position(|&b| b != 0).unwrap_or(7);
        let len = 8 - start;
        out.push(TAG_INT_ZERO + (len as u8));
        out.extend_from_slice(&be[start..]);
    } else {
        let mag = 0u64.wrapping_sub(val as u64);
        let be = mag.to_be_bytes();
        let start = be.iter().position(|&b| b != 0).unwrap_or(7);
        let len = 8 - start;
        out.push(TAG_INT_ZERO - (len as u8));
        for &b in &be[start..] {
            out.push(b ^ 0xFF);
        }
    }
}

pub fn encode_elem(out: &mut KeyBuf, elem: &TupleElem, nested: bool) {
    match elem {
        TupleElem::Null => {
            out.push(TAG_NULL);
            if nested {
                out.push(0xFF);
            }
        }
        TupleElem::Bytes(b) => {
            out.push(TAG_BYTES);
            encode_escaped_bytes(out, b);
        }
        TupleElem::Utf8(s) => {
            out.push(TAG_STRING);
            encode_escaped_bytes(out, s.as_bytes());
        }
        TupleElem::Nested(items) => {
            out.push(TAG_NESTED);
            for item in items {
                encode_elem(out, item, true);
            }
            out.push(0x00);
        }
        TupleElem::Int(v) => encode_int64(out, *v),
        TupleElem::Float32(v) => {
            out.push(TAG_FLOAT32);
            out.extend_from_slice(&f32_order_bits(*v).to_be_bytes());
        }
        TupleElem::Float64(v) => {
            out.push(TAG_FLOAT64);
            out.extend_from_slice(&f64_order_bits(*v).to_be_bytes());
        }
        TupleElem::Bool(false) => out.push(TAG_FALSE),
        TupleElem::Bool(true) => out.push(TAG_TRUE),
        TupleElem::Uuid(u) => {
            out.push(TAG_UUID);
            out.extend_from_slice(u);
        }
    }
}

pub fn encode_tuple(elems: &[TupleElem]) -> KeyBuf {
    let mut out = KeyBuf::new();
    for elem in elems {
        encode_elem(&mut out, elem, false);
    }
    out
}

fn decode_escaped_bytes(input: &[u8], pos: &mut usize) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    while *pos < input.len() {
        let b = input[*pos];
        *pos += 1;
        if b == 0x00 {
            if *pos < input.len() && input[*pos] == 0xFF {
                *pos += 1;
                out.push(0x00);
            } else {
                return Some(out);
            }
        } else {
            out.push(b);
        }
    }
    None
}

fn decode_elem(input: &[u8], pos: &mut usize, nested: bool) -> Option<TupleElem> {
    if *pos >= input.len() {
        return None;
    }
    let tag = input[*pos];
    *pos += 1;
    match tag {
        TAG_NULL => {
            if nested {
                if *pos < input.len() && input[*pos] == 0xFF {
                    *pos += 1;
                } else {
                    return None;
                }
            }
            Some(TupleElem::Null)
        }
        TAG_BYTES => {
            let bytes = decode_escaped_bytes(input, pos)?;
            Some(TupleElem::Bytes(bytes))
        }
        TAG_STRING => {
            let bytes = decode_escaped_bytes(input, pos)?;
            let s = String::from_utf8(bytes).ok()?;
            Some(TupleElem::Utf8(s))
        }
        TAG_NESTED => {
            let mut items = Vec::new();
            while *pos < input.len() {
                if input[*pos] == 0x00 {
                    if *pos + 1 < input.len() && input[*pos + 1] == 0xFF {
                        *pos += 2;
                        items.push(TupleElem::Null);
                        continue;
                    }
                    *pos += 1;
                    return Some(TupleElem::Nested(items));
                }
                items.push(decode_elem(input, pos, true)?);
            }
            None
        }
        0x0C..=0x13 => {
            let len = (TAG_INT_ZERO - tag) as usize;
            if *pos + len > input.len() {
                return None;
            }
            let mut mag = 0u64;
            for i in 0..len {
                mag = (mag << 8) | ((input[*pos + i] ^ 0xFF) as u64);
            }
            *pos += len;
            Some(TupleElem::Int(0u64.wrapping_sub(mag) as i64))
        }
        TAG_INT_ZERO => Some(TupleElem::Int(0)),
        0x15..=0x1C => {
            let len = (tag - TAG_INT_ZERO) as usize;
            if *pos + len > input.len() {
                return None;
            }
            let mut mag = 0u64;
            for i in 0..len {
                mag = (mag << 8) | (input[*pos + i] as u64);
            }
            *pos += len;
            Some(TupleElem::Int(mag as i64))
        }
        TAG_FLOAT32 => {
            if *pos + 4 > input.len() {
                return None;
            }
            let ord = u32::from_be_bytes([input[*pos], input[*pos + 1], input[*pos + 2], input[*pos + 3]]);
            *pos += 4;
            Some(TupleElem::Float32(f32_from_order_bits(ord)))
        }
        TAG_FLOAT64 => {
            if *pos + 8 > input.len() {
                return None;
            }
            let ord = u64::from_be_bytes([
                input[*pos], input[*pos + 1], input[*pos + 2], input[*pos + 3],
                input[*pos + 4], input[*pos + 5], input[*pos + 6], input[*pos + 7],
            ]);
            *pos += 8;
            Some(TupleElem::Float64(f64_from_order_bits(ord)))
        }
        TAG_FALSE => Some(TupleElem::Bool(false)),
        TAG_TRUE => Some(TupleElem::Bool(true)),
        TAG_UUID => {
            if *pos + 16 > input.len() {
                return None;
            }
            let mut u = [0u8; 16];
            u.copy_from_slice(&input[*pos..*pos + 16]);
            *pos += 16;
            Some(TupleElem::Uuid(u))
        }
        _ => None,
    }
}

pub fn decode_tuple(input: &[u8]) -> Option<Vec<TupleElem>> {
    let mut pos = 0usize;
    let mut elems = Vec::new();
    while pos < input.len() {
        elems.push(decode_elem(input, &mut pos, false)?);
    }
    Some(elems)
}
