pub struct Writer<'a> {
    buf: &'a mut [u8],
    pos: usize,
    err: bool,
}

impl<'a> Writer<'a> {
    pub fn new(buf: &'a mut [u8]) -> Self {
        Self { buf, pos: 0, err: false }
    }

    pub fn len(&self) -> usize {
        self.pos
    }

    pub fn is_err(&self) -> bool {
        self.err
    }

    pub fn as_bytes(&self) -> &[u8] {
        &self.buf[..self.pos]
    }

    #[inline]
    pub fn write_u8(&mut self, b: u8) {
        if self.err || self.pos >= self.buf.len() {
            self.err = true;
            return;
        }
        self.buf[self.pos] = b;
        self.pos += 1;
    }

    pub fn write_bytes(&mut self, src: &[u8]) {
        if self.err || self.pos + src.len() > self.buf.len() {
            self.err = true;
            return;
        }
        let mut i = 0;
        while i < src.len() {
            self.buf[self.pos + i] = src[i];
            i += 1;
        }
        self.pos += src.len();
    }

    #[inline]
    pub fn write_u64_le(&mut self, v: u64) {
        self.write_bytes(&v.to_le_bytes());
    }
}

pub struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    pub fn new(buf: &'a [u8]) -> Self {
        Self { buf, pos: 0 }
    }

    pub fn remaining(&self) -> usize {
        self.buf.len() - self.pos
    }

    #[inline]
    pub fn read_u8(&mut self) -> Option<u8> {
        if self.pos >= self.buf.len() {
            return None;
        }
        let b = self.buf[self.pos];
        self.pos += 1;
        Some(b)
    }

    pub fn read_bytes(&mut self, len: usize) -> Option<&'a [u8]> {
        if self.pos + len > self.buf.len() {
            return None;
        }
        let s = &self.buf[self.pos..self.pos + len];
        self.pos += len;
        Some(s)
    }

    pub fn read_u64_le(&mut self) -> Option<u64> {
        let s = self.read_bytes(8)?;
        Some(u64::from_le_bytes([s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]]))
    }
}

pub fn encode_compact_u128(w: &mut Writer, v: u128) {
    if v < 64 {
        w.write_u8(((v as u8) << 2) | 0x00);
    } else if v < 16384 {
        let enc = ((v as u16) << 2) | 0x01;
        w.write_bytes(&enc.to_le_bytes());
    } else if v < (1u128 << 30) {
        let enc = ((v as u32) << 2) | 0x02;
        w.write_bytes(&enc.to_le_bytes());
    } else {
        let le = v.to_le_bytes();
        let mut byte_len = 16usize;
        while byte_len > 4 && le[byte_len - 1] == 0 {
            byte_len -= 1;
        }
        let header = (((byte_len - 4) as u8) << 2) | 0x03;
        w.write_u8(header);
        w.write_bytes(&le[..byte_len]);
    }
}

pub fn encode_compact_u64(w: &mut Writer, v: u64) {
    encode_compact_u128(w, v as u128);
}

pub fn encode_compact_u32(w: &mut Writer, v: u32) {
    encode_compact_u128(w, v as u128);
}

pub fn decode_compact_u128(r: &mut Reader) -> Option<u128> {
    let b0 = r.read_u8()?;
    match b0 & 0x03 {
        0x00 => Some((b0 >> 2) as u128),
        0x01 => {
            let b1 = r.read_u8()?;
            let raw = u16::from_le_bytes([b0, b1]);
            let val = (raw >> 2) as u128;
            if val < 64 {
                return None;
            }
            Some(val)
        }
        0x02 => {
            let rest = r.read_bytes(3)?;
            let raw = u32::from_le_bytes([b0, rest[0], rest[1], rest[2]]);
            let val = (raw >> 2) as u128;
            if val < 16384 {
                return None;
            }
            Some(val)
        }
        0x03 => {
            let byte_len = ((b0 >> 2) as usize) + 4;
            if byte_len > 16 {
                return None;
            }
            let bytes = r.read_bytes(byte_len)?;
            /* Canonical check: highest byte in LE (last byte) must be non-zero */
            if bytes[byte_len - 1] == 0 {
                return None;
            }
            let mut le = [0u8; 16];
            let mut i = 0;
            while i < byte_len {
                le[i] = bytes[i];
                i += 1;
            }
            let val = u128::from_le_bytes(le);
            if val < (1u128 << 30) {
                return None;
            }
            Some(val)
        }
        _ => None,
    }
}

pub fn decode_compact_u64(r: &mut Reader) -> Option<u64> {
    let v = decode_compact_u128(r)?;
    if v > u64::MAX as u128 {
        return None;
    }
    Some(v as u64)
}

pub fn decode_compact_u32(r: &mut Reader) -> Option<u32> {
    let v = decode_compact_u128(r)?;
    if v > u32::MAX as u128 {
        return None;
    }
    Some(v as u32)
}

pub fn encode_option_bool(w: &mut Writer, v: Option<bool>) {
    match v {
        None => w.write_u8(0x00),
        Some(false) => w.write_u8(0x01),
        Some(true) => w.write_u8(0x02),
    }
}

pub fn decode_option_bool(r: &mut Reader) -> Option<Option<bool>> {
    match r.read_u8()? {
        0x00 => Some(None),
        0x01 => Some(Some(false)),
        0x02 => Some(Some(true)),
        _ => None,
    }
}
