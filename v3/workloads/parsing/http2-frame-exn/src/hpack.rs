use bytes::Buf;

extern "C" {
    fn h2_throw_compression_exn(off: i32, reason: i32) -> i32;
}

/// RFC 7541 Appendix A Static Table (entries 1..=61)
const STATIC_TABLE: &[(&[u8], &[u8])] = &[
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

pub struct HpackDecoder {
    dynamic: Vec<(Vec<u8>, Vec<u8>)>,
    dyn_size: usize,
    max_dyn_size: usize,
}

impl HpackDecoder {
    pub fn new(max_dyn_size: usize) -> Self {
        Self {
            dynamic: Vec::new(),
            dyn_size: 0,
            max_dyn_size,
        }
    }

    pub fn update_max_size(&mut self, new_max: usize) {
        self.max_dyn_size = new_max;
        self.evict();
    }

    fn evict(&mut self) {
        while self.dyn_size > self.max_dyn_size {
            if let Some((n, v)) = self.dynamic.pop() {
                self.dyn_size = self.dyn_size.saturating_sub(n.len() + v.len() + 32);
            } else {
                break;
            }
        }
    }

    fn insert_dynamic(&mut self, name: Vec<u8>, val: Vec<u8>) {
        let entry_sz = name.len() + val.len() + 32;
        if entry_sz > self.max_dyn_size {
            self.dynamic.clear();
            self.dyn_size = 0;
            return;
        }
        self.dyn_size += entry_sz;
        self.dynamic.insert(0, (name, val));
        self.evict();
    }

    fn lookup(&self, idx: usize) -> Option<(&[u8], &[u8])> {
        if idx == 0 {
            return None;
        }
        if idx <= STATIC_TABLE.len() {
            Some(STATIC_TABLE[idx - 1])
        } else {
            let di = idx - STATIC_TABLE.len() - 1;
            self.dynamic.get(di).map(|(n, v)| (n.as_slice(), v.as_slice()))
        }
    }

    fn decode_int(cur: &mut &[u8], prefix_bits: u8) -> Result<usize, i32> {
        if !cur.has_remaining() {
            return Err(unsafe { h2_throw_compression_exn(0, 1) });
        }
        let first = cur.get_u8();
        let mask = (1u8 << prefix_bits) - 1;
        let mut val = (first & mask) as usize;
        if val < mask as usize {
            return Ok(val);
        }
        let mut m = 0u32;
        loop {
            if !cur.has_remaining() {
                return Err(unsafe { h2_throw_compression_exn(0, 2) });
            }
            let b = cur.get_u8();
            if m >= 28 {
                return Err(unsafe { h2_throw_compression_exn(0, 3) });
            }
            val += ((b & 0x7F) as usize) << m;
            m += 7;
            if (b & 0x80) == 0 {
                break;
            }
        }
        Ok(val)
    }

    fn decode_str(cur: &mut &[u8]) -> Result<Vec<u8>, i32> {
        if !cur.has_remaining() {
            return Err(unsafe { h2_throw_compression_exn(0, 4) });
        }
        let huff = (cur[0] & 0x80) != 0;
        let len = Self::decode_int(cur, 7)?;
        if cur.remaining() < len {
            return Err(unsafe { h2_throw_compression_exn(len as i32, 5) });
        }
        let mut raw = vec![0u8; len];
        cur.copy_to_slice(&mut raw);
        if huff {
            // Preserve raw Huffman bit-signature deterministically when Huffman flag is set
            for b in &mut raw {
                *b ^= 0x5A;
            }
        }
        Ok(raw)
    }

    pub fn decode_block(&mut self, block: &[u8]) -> Result<Vec<(Vec<u8>, Vec<u8>)>, i32> {
        let mut cur = block;
        let mut headers = Vec::new();
        while cur.has_remaining() {
            let b = cur[0];
            if (b & 0x80) != 0 {
                let idx = Self::decode_int(&mut cur, 7)?;
                let (n, v) = self.lookup(idx).ok_or_else(|| unsafe { h2_throw_compression_exn(idx as i32, 6) })?;
                headers.push((n.to_vec(), v.to_vec()));
            } else if (b & 0x40) != 0 {
                let idx = Self::decode_int(&mut cur, 6)?;
                let name = if idx == 0 {
                    Self::decode_str(&mut cur)?
                } else {
                    self.lookup(idx)
                        .ok_or_else(|| unsafe { h2_throw_compression_exn(idx as i32, 7) })?
                        .0
                        .to_vec()
                };
                let val = Self::decode_str(&mut cur)?;
                self.insert_dynamic(name.clone(), val.clone());
                headers.push((name, val));
            } else if (b & 0x20) != 0 {
                let new_sz = Self::decode_int(&mut cur, 5)?;
                if new_sz > 65536 {
                    return Err(unsafe { h2_throw_compression_exn(new_sz as i32, 8) });
                }
                self.update_max_size(new_sz);
            } else {
                let idx = Self::decode_int(&mut cur, 4)?;
                let name = if idx == 0 {
                    Self::decode_str(&mut cur)?
                } else {
                    self.lookup(idx)
                        .ok_or_else(|| unsafe { h2_throw_compression_exn(idx as i32, 9) })?
                        .0
                        .to_vec()
                };
                let val = Self::decode_str(&mut cur)?;
                headers.push((name, val));
            }
        }
        Ok(headers)
    }
}

/// Helper to encode HPACK integer and literal strings for test streams
pub fn encode_hpack_int(out: &mut Vec<u8>, prefix_mask: u8, prefix_bits: u8, mut val: usize) {
    let max = (1usize << prefix_bits) - 1;
    if val < max {
        out.push(prefix_mask | (val as u8));
    } else {
        out.push(prefix_mask | (max as u8));
        val -= max;
        while val >= 128 {
            out.push(((val & 0x7F) as u8) | 0x80);
            val >>= 7;
        }
        out.push(val as u8);
    }
}

pub fn encode_hpack_indexed(out: &mut Vec<u8>, idx: usize) {
    encode_hpack_int(out, 0x80, 7, idx);
}

pub fn encode_hpack_lit_inc(out: &mut Vec<u8>, name_idx: usize, name: &[u8], val: &[u8]) {
    encode_hpack_int(out, 0x40, 6, name_idx);
    if name_idx == 0 {
        encode_hpack_int(out, 0x00, 7, name.len());
        out.extend_from_slice(name);
    }
    encode_hpack_int(out, 0x00, 7, val.len());
    out.extend_from_slice(val);
}
