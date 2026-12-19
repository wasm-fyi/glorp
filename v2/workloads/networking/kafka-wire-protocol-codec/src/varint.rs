use bytes::{BufMut, BytesMut};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CodecError {
    UnexpectedEof,
    VarintOverflow,
    InvalidMagic(i8),
    CrcMismatch { expected: u32, actual: u32 },
    UnsupportedCompression(u8),
    DecompressionFailed,
    InvalidLength(i64),
    UnsupportedApiKey(i16),
    UnsupportedApiVersion(i16),
    InvalidUtf8,
    BatchLengthMismatch,
    RecordCountMismatch,
}

pub type CodecResult<T> = Result<T, CodecError>;

/// Zero-copy read cursor over Kafka wire-protocol frames.
pub struct WireCursor<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> WireCursor<'a> {
    #[inline]
    pub fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    #[inline]
    pub fn remaining(&self) -> usize {
        self.buf.len().saturating_sub(self.pos)
    }

    #[inline]
    pub fn remaining_slice(&self) -> &'a [u8] {
        &self.buf[self.pos..]
    }

    #[inline]
    pub fn read_u8(&mut self) -> CodecResult<u8> {
        if self.pos >= self.buf.len() {
            return Err(CodecError::UnexpectedEof);
        }
        let v = self.buf[self.pos];
        self.pos += 1;
        Ok(v)
    }

    #[inline]
    pub fn read_i8(&mut self) -> CodecResult<i8> {
        Ok(self.read_u8()? as i8)
    }

    #[inline]
    pub fn read_i16(&mut self) -> CodecResult<i16> {
        let s = self.read_bytes_exact(2)?;
        Ok(i16::from_be_bytes([s[0], s[1]]))
    }

    #[inline]
    pub fn read_i32(&mut self) -> CodecResult<i32> {
        let s = self.read_bytes_exact(4)?;
        Ok(i32::from_be_bytes([s[0], s[1], s[2], s[3]]))
    }

    #[inline]
    pub fn read_u32(&mut self) -> CodecResult<u32> {
        let s = self.read_bytes_exact(4)?;
        Ok(u32::from_be_bytes([s[0], s[1], s[2], s[3]]))
    }

    #[inline]
    pub fn read_i64(&mut self) -> CodecResult<i64> {
        let s = self.read_bytes_exact(8)?;
        Ok(i64::from_be_bytes([
            s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7],
        ]))
    }

    #[inline]
    pub fn read_uuid(&mut self) -> CodecResult<[u8; 16]> {
        let s = self.read_bytes_exact(16)?;
        let mut out = [0u8; 16];
        out.copy_from_slice(s);
        Ok(out)
    }

    #[inline]
    pub fn read_bytes_exact(&mut self, len: usize) -> CodecResult<&'a [u8]> {
        if self.remaining() < len {
            return Err(CodecError::UnexpectedEof);
        }
        let start = self.pos;
        self.pos += len;
        Ok(&self.buf[start..self.pos])
    }

    /// Unsigned LEB128 varint (used by Kafka KIP-482 flexible versions for compact lengths & tags).
    #[inline]
    pub fn read_uvarint32(&mut self) -> CodecResult<u32> {
        let mut value = 0u32;
        let mut shift = 0u32;
        for _ in 0..5 {
            let b = self.read_u8()?;
            value |= ((b & 0x7f) as u32) << shift;
            if (b & 0x80) == 0 {
                return Ok(value);
            }
            shift += 7;
        }
        Err(CodecError::VarintOverflow)
    }

    /// Unsigned LEB128 varint64.
    #[inline]
    pub fn read_uvarint64(&mut self) -> CodecResult<u64> {
        let mut value = 0u64;
        let mut shift = 0u32;
        for _ in 0..10 {
            let b = self.read_u8()?;
            value |= ((b & 0x7f) as u64) << shift;
            if (b & 0x80) == 0 {
                return Ok(value);
            }
            shift += 7;
        }
        Err(CodecError::VarintOverflow)
    }

    /// Kafka signed ZigZag varint32 (used inside v2 Record frames).
    #[inline]
    pub fn read_varint32(&mut self) -> CodecResult<i32> {
        let u = self.read_uvarint32()?;
        Ok(((u >> 1) as i32) ^ -((u & 1) as i32))
    }

    /// Kafka signed ZigZag varlong (used for timestampDelta inside v2 Record frames).
    #[inline]
    pub fn read_varint64(&mut self) -> CodecResult<i64> {
        let u = self.read_uvarint64()?;
        Ok(((u >> 1) as i64) ^ -((u & 1) as i64))
    }

    /// Legacy nullable string (INT16 length, -1 = null). Used in RequestHeader v2 client_id.
    pub fn read_nullable_string(&mut self) -> CodecResult<Option<String>> {
        let len = self.read_i16()?;
        if len < 0 {
            return Ok(None);
        }
        let raw = self.read_bytes_exact(len as usize)?;
        let s = core::str::from_utf8(raw).map_err(|_| CodecError::InvalidUtf8)?;
        Ok(Some(s.to_owned()))
    }

    /// Compact string (UVARINT len+1, non-null).
    pub fn read_compact_string(&mut self) -> CodecResult<String> {
        let len_plus_one = self.read_uvarint32()?;
        if len_plus_one == 0 {
            return Err(CodecError::InvalidLength(-1));
        }
        let raw = self.read_bytes_exact((len_plus_one - 1) as usize)?;
        let s = core::str::from_utf8(raw).map_err(|_| CodecError::InvalidUtf8)?;
        Ok(s.to_owned())
    }

    /// Compact nullable string (UVARINT 0 = null, N+1 = string of length N).
    pub fn read_compact_nullable_string(&mut self) -> CodecResult<Option<String>> {
        let len_plus_one = self.read_uvarint32()?;
        if len_plus_one == 0 {
            return Ok(None);
        }
        let raw = self.read_bytes_exact((len_plus_one - 1) as usize)?;
        let s = core::str::from_utf8(raw).map_err(|_| CodecError::InvalidUtf8)?;
        Ok(Some(s.to_owned()))
    }

    /// Compact nullable bytes (UVARINT 0 = null, N+1 = N bytes).
    pub fn read_compact_nullable_bytes(&mut self) -> CodecResult<Option<&'a [u8]>> {
        let len_plus_one = self.read_uvarint32()?;
        if len_plus_one == 0 {
            return Ok(None);
        }
        let raw = self.read_bytes_exact((len_plus_one - 1) as usize)?;
        Ok(Some(raw))
    }

    /// Compact array length (returns None for null array, Some(len) otherwise).
    pub fn read_compact_array_len(&mut self) -> CodecResult<Option<usize>> {
        let len_plus_one = self.read_uvarint32()?;
        if len_plus_one == 0 {
            Ok(None)
        } else {
            Ok(Some((len_plus_one - 1) as usize))
        }
    }

    /// Reads KIP-482 tagged fields section; returns (tag_id, raw_bytes) pairs.
    pub fn read_tagged_fields(&mut self) -> CodecResult<Vec<(u32, Vec<u8>)>> {
        let count = self.read_uvarint32()? as usize;
        let mut out = Vec::with_capacity(count);
        for _ in 0..count {
            let tag = self.read_uvarint32()?;
            let size = self.read_uvarint32()? as usize;
            let data = self.read_bytes_exact(size)?;
            out.push((tag, data.to_vec()));
        }
        Ok(out)
    }
}

/// Encode unsigned LEB128 varint32 into a BytesMut buffer.
#[inline]
pub fn put_uvarint32(buf: &mut BytesMut, mut v: u32) {
    while (v & !0x7f) != 0 {
        buf.put_u8(((v & 0x7f) as u8) | 0x80);
        v >>= 7;
    }
    buf.put_u8(v as u8);
}

/// Encode unsigned LEB128 varint64 into a BytesMut buffer.
#[inline]
pub fn put_uvarint64(buf: &mut BytesMut, mut v: u64) {
    while (v & !0x7f) != 0 {
        buf.put_u8(((v & 0x7f) as u8) | 0x80);
        v >>= 7;
    }
    buf.put_u8(v as u8);
}

/// Encode signed ZigZag varint32.
#[inline]
pub fn put_varint32(buf: &mut BytesMut, v: i32) {
    let zz = ((v << 1) ^ (v >> 31)) as u32;
    put_uvarint32(buf, zz);
}

/// Encode signed ZigZag varint64.
#[inline]
pub fn put_varint64(buf: &mut BytesMut, v: i64) {
    let zz = ((v << 1) ^ (v >> 63)) as u64;
    put_uvarint64(buf, zz);
}

pub fn put_nullable_string(buf: &mut BytesMut, s: Option<&str>) {
    match s {
        None => buf.put_i16(-1),
        Some(text) => {
            buf.put_i16(text.len() as i16);
            buf.put_slice(text.as_bytes());
        }
    }
}

pub fn put_compact_string(buf: &mut BytesMut, s: &str) {
    put_uvarint32(buf, (s.len() + 1) as u32);
    buf.put_slice(s.as_bytes());
}

pub fn put_compact_nullable_string(buf: &mut BytesMut, s: Option<&str>) {
    match s {
        None => put_uvarint32(buf, 0),
        Some(text) => {
            put_uvarint32(buf, (text.len() + 1) as u32);
            buf.put_slice(text.as_bytes());
        }
    }
}

pub fn put_compact_nullable_bytes(buf: &mut BytesMut, b: Option<&[u8]>) {
    match b {
        None => put_uvarint32(buf, 0),
        Some(slice) => {
            put_uvarint32(buf, (slice.len() + 1) as u32);
            buf.put_slice(slice);
        }
    }
}

pub fn put_compact_array_len(buf: &mut BytesMut, len: Option<usize>) {
    match len {
        None => put_uvarint32(buf, 0),
        Some(n) => put_uvarint32(buf, (n + 1) as u32),
    }
}

pub fn put_tagged_fields(buf: &mut BytesMut, tags: &[(u32, Vec<u8>)]) {
    put_uvarint32(buf, tags.len() as u32);
    for (tag, data) in tags {
        put_uvarint32(buf, *tag);
        put_uvarint32(buf, data.len() as u32);
        buf.put_slice(data);
    }
}
