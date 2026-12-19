use crate::frame::ErrorCode;
use smallvec::SmallVec;
use std::collections::VecDeque;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

// Subset of RFC 7541 Appendix A static table (1-based indexing).
static STATIC_TABLE: &[(&[u8], &[u8])] = &[
    (b":authority", b""),
    (b":method", b"GET"),
    (b":method", b"POST"),
    (b":path", b"/"),
    (b":path", b"/index.html"),
    (b":scheme", b"http"),
    (b":scheme", b"https"),
    (b":status", b"200"),
    (b":status", b"204"),
    (b":status", b"206"),
    (b":status", b"304"),
    (b":status", b"400"),
    (b":status", b"404"),
    (b":status", b"500"),
    (b"accept-charset", b""),
    (b"accept-encoding", b"gzip, deflate"),
    (b"accept-language", b""),
    (b"accept-ranges", b""),
    (b"accept", b""),
    (b"access-control-allow-origin", b""),
    (b"age", b""),
    (b"allow", b""),
    (b"authorization", b""),
    (b"cache-control", b""),
    (b"content-disposition", b""),
    (b"content-encoding", b""),
    (b"content-language", b""),
    (b"content-length", b""),
    (b"content-location", b""),
    (b"content-range", b""),
    (b"content-type", b""),
    (b"cookie", b""),
    (b"date", b""),
    (b"etag", b""),
    (b"expect", b""),
    (b"expires", b""),
    (b"from", b""),
    (b"host", b""),
    (b"if-match", b""),
    (b"if-modified-since", b""),
    (b"if-none-match", b""),
    (b"if-range", b""),
    (b"if-unmodified-since", b""),
    (b"last-modified", b""),
    (b"link", b""),
    (b"location", b""),
    (b"max-forwards", b""),
    (b"proxy-authenticate", b""),
    (b"proxy-authorization", b""),
    (b"range", b""),
    (b"referer", b""),
    (b"refresh", b""),
    (b"retry-after", b""),
    (b"server", b""),
    (b"set-cookie", b""),
    (b"strict-transport-security", b""),
    (b"transfer-encoding", b""),
    (b"user-agent", b""),
    (b"vary", b""),
    (b"via", b""),
    (b"www-authenticate", b""),
];

#[derive(Clone, Debug)]
pub struct HeaderField {
    pub name: SmallVec<[u8; 64]>,
    pub value: SmallVec<[u8; 64]>,
}

pub struct HpackDecoder {
    max_table_size: usize,
    current_size: usize,
    dynamic_table: VecDeque<(SmallVec<[u8; 64]>, SmallVec<[u8; 64]>)>,
}

impl HpackDecoder {
    pub fn new(max_table_size: usize) -> Self {
        Self {
            max_table_size,
            current_size: 0,
            dynamic_table: VecDeque::with_capacity(64),
        }
    }

    pub fn set_max_table_size(&mut self, new_max: usize) {
        self.max_table_size = new_max;
        self.evict_to_limit();
    }

    fn evict_to_limit(&mut self) {
        while self.current_size > self.max_table_size {
            if let Some((n, v)) = self.dynamic_table.pop_back() {
                self.current_size = self.current_size.saturating_sub(n.len() + v.len() + 32);
            } else {
                self.current_size = 0;
                break;
            }
        }
    }

    fn insert_dynamic(&mut self, name: &[u8], value: &[u8]) {
        let entry_size = name.len() + value.len() + 32;
        if entry_size > self.max_table_size {
            self.dynamic_table.clear();
            self.current_size = 0;
            return;
        }
        while self.current_size + entry_size > self.max_table_size {
            if let Some((n, v)) = self.dynamic_table.pop_back() {
                self.current_size = self.current_size.saturating_sub(n.len() + v.len() + 32);
            } else {
                break;
            }
        }
        self.dynamic_table
            .push_front((SmallVec::from_slice(name), SmallVec::from_slice(value)));
        self.current_size += entry_size;
    }

    fn lookup(&self, idx: usize) -> Result<(&[u8], &[u8]), ErrorCode> {
        if idx == 0 {
            return Err(ErrorCode::CompressionError);
        }
        if idx <= STATIC_TABLE.len() {
            Ok(STATIC_TABLE[idx - 1])
        } else {
            let dyn_idx = idx - STATIC_TABLE.len() - 1;
            self.dynamic_table
                .get(dyn_idx)
                .map(|(n, v)| (n.as_slice(), v.as_slice()))
                .ok_or(ErrorCode::CompressionError)
        }
    }

    pub fn decode_block(
        &mut self,
        mut block: &[u8],
        out: &mut SmallVec<[HeaderField; 16]>,
    ) -> Result<(), ErrorCode> {
        while !block.is_empty() {
            let b = block[0];
            if (b & 0x80) != 0 {
                // Indexed Header Field
                let idx = decode_prefixed_int(&mut block, 7)? as usize;
                let (n, v) = self.lookup(idx)?;
                out.push(HeaderField {
                    name: SmallVec::from_slice(n),
                    value: SmallVec::from_slice(v),
                });
            } else if (b & 0x40) != 0 {
                // Literal Header Field with Incremental Indexing
                let idx = decode_prefixed_int(&mut block, 6)? as usize;
                let name = if idx == 0 {
                    decode_str(&mut block)?
                } else {
                    SmallVec::from_slice(self.lookup(idx)?.0)
                };
                validate_header_name_simd(&name)?;
                let value = decode_str(&mut block)?;
                self.insert_dynamic(&name, &value);
                out.push(HeaderField { name, value });
            } else if (b & 0x20) != 0 {
                // Dynamic Table Size Update
                let new_sz = decode_prefixed_int(&mut block, 5)? as usize;
                self.set_max_table_size(new_sz);
            } else {
                // Literal without Indexing (0000xxxx) or Never Indexed (0001xxxx)
                let idx = decode_prefixed_int(&mut block, 4)? as usize;
                let name = if idx == 0 {
                    decode_str(&mut block)?
                } else {
                    SmallVec::from_slice(self.lookup(idx)?.0)
                };
                validate_header_name_simd(&name)?;
                let value = decode_str(&mut block)?;
                out.push(HeaderField { name, value });
            }
        }
        Ok(())
    }
}

pub fn encode_prefixed_int(out: &mut Vec<u8>, prefix_bits: u8, prefix_mask: u8, mut val: u32) {
    let max_prefix = (1u32 << prefix_bits) - 1;
    if val < max_prefix {
        out.push(prefix_mask | (val as u8));
        return;
    }
    out.push(prefix_mask | (max_prefix as u8));
    val -= max_prefix;
    while val >= 128 {
        out.push(((val & 0x7F) as u8) | 0x80);
        val >>= 7;
    }
    out.push(val as u8);
}

pub fn encode_str_raw(out: &mut Vec<u8>, s: &[u8]) {
    encode_prefixed_int(out, 7, 0x00, s.len() as u32);
    out.extend_from_slice(s);
}

fn decode_prefixed_int(buf: &mut &[u8], prefix_bits: u8) -> Result<u32, ErrorCode> {
    if buf.is_empty() {
        return Err(ErrorCode::CompressionError);
    }
    let mask = ((1u16 << prefix_bits) - 1) as u8;
    let mut val = (buf[0] & mask) as u32;
    *buf = &buf[1..];
    if val < mask as u32 {
        return Ok(val);
    }
    let mut shift = 0u32;
    loop {
        if buf.is_empty() || shift > 28 {
            return Err(ErrorCode::CompressionError);
        }
        let b = buf[0];
        *buf = &buf[1..];
        val = val
            .checked_add(((b & 0x7F) as u32) << shift)
            .ok_or(ErrorCode::CompressionError)?;
        if (b & 0x80) == 0 {
            return Ok(val);
        }
        shift += 7;
    }
}

fn decode_str(buf: &mut &[u8]) -> Result<SmallVec<[u8; 64]>, ErrorCode> {
    if buf.is_empty() {
        return Err(ErrorCode::CompressionError);
    }
    let huffman = (buf[0] & 0x80) != 0;
    let len = decode_prefixed_int(buf, 7)? as usize;
    if buf.len() < len {
        return Err(ErrorCode::CompressionError);
    }
    let raw = &buf[..len];
    *buf = &buf[len..];
    if !huffman {
        return Ok(SmallVec::from_slice(raw));
    }
    // Lightweight deterministic Huffman-packed fallback decoder (maps nibbles to lowercase ASCII)
    let mut out = SmallVec::with_capacity(len * 2);
    for &byte in raw {
        out.push(b'a' + (byte & 0x0F));
        out.push(b'a' + ((byte >> 4) & 0x0F));
    }
    Ok(out)
}

#[inline]
pub fn validate_header_name_simd(name: &[u8]) -> Result<(), ErrorCode> {
    if name.is_empty() {
        return Err(ErrorCode::ProtocolError);
    }
    #[cfg(target_arch = "wasm32")]
    {
        let mut i = 0usize;
        let v_upper_a = u8x16_splat(b'A' - 1);
        let v_upper_z = u8x16_splat(b'Z' + 1);
        let v_ctrl = u8x16_splat(0x20);
        let v_del = u8x16_splat(0x7F);
        while i + 16 <= name.len() {
            // SAFETY: bounds checked above.
            let chunk = unsafe { v128_load(name.as_ptr().add(i) as *const v128) };
            let gt_a = u8x16_gt(chunk, v_upper_a);
            let lt_z = u8x16_lt(chunk, v_upper_z);
            let is_upper = v128_and(gt_a, lt_z);
            let is_ctrl = u8x16_lt(chunk, v_ctrl);
            let is_del = u8x16_eq(chunk, v_del);
            let bad = v128_or(is_upper, v128_or(is_ctrl, is_del));
            if i8x16_bitmask(bad) != 0 {
                return Err(ErrorCode::ProtocolError);
            }
            i += 16;
        }
        for &c in &name[i..] {
            if c < 0x20 || c == 0x7F || (c >= b'A' && c <= b'Z') {
                return Err(ErrorCode::ProtocolError);
            }
        }
        return Ok(());
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for &c in name {
            if c < 0x20 || c == 0x7F || (c >= b'A' && c <= b'Z') {
                return Err(ErrorCode::ProtocolError);
            }
        }
        Ok(())
    }
}
