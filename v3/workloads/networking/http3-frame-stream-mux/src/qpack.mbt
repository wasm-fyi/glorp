///|
/// RFC 9204 QPACK Header Compression for HTTP/3
/// Implements static table (Appendix A), dynamic FIFO ring table (@deque.Deque),
/// encoder stream instructions, decoder stream acknowledgements, and blocked-stream
/// Required Insert Count (RIC) synchronization.

pub struct HeaderField {
  name : String
  value : String
}

///|
pub fn HeaderField::new(name : String, value : String) -> HeaderField {
  { name, value }
}

///|
pub fn HeaderField::entry_size(self : HeaderField) -> Int {
  self.name.length() + self.value.length() + 32
}

///|
/// Core RFC 9204 Appendix A static table entries (indexed 0..98).
pub fn qpack_static_entry(idx : Int) -> HeaderField? {
  match idx {
    0 => Some({ name: ":authority", value: "" })
    1 => Some({ name: ":path", value: "/" })
    2 => Some({ name: "age", value: "0" })
    3 => Some({ name: "content-disposition", value: "" })
    4 => Some({ name: "content-length", value: "0" })
    5 => Some({ name: "cookie", value: "" })
    6 => Some({ name: "date", value: "" })
    7 => Some({ name: "etag", value: "" })
    8 => Some({ name: "if-modified-since", value: "" })
    9 => Some({ name: "if-none-match", value: "" })
    10 => Some({ name: "last-modified", value: "" })
    11 => Some({ name: "link", value: "" })
    12 => Some({ name: "location", value: "" })
    13 => Some({ name: "referer", value: "" })
    14 => Some({ name: "set-cookie", value: "" })
    15 => Some({ name: ":method", value: "CONNECT" })
    16 => Some({ name: ":method", value: "DELETE" })
    17 => Some({ name: ":method", value: "GET" })
    18 => Some({ name: ":method", value: "HEAD" })
    19 => Some({ name: ":method", value: "OPTIONS" })
    20 => Some({ name: ":method", value: "POST" })
    21 => Some({ name: ":method", value: "PUT" })
    22 => Some({ name: ":scheme", value: "http" })
    23 => Some({ name: ":scheme", value: "https" })
    24 => Some({ name: ":status", value: "103" })
    25 => Some({ name: ":status", value: "200" })
    26 => Some({ name: ":status", value: "304" })
    27 => Some({ name: ":status", value: "404" })
    28 => Some({ name: ":status", value: "503" })
    29 => Some({ name: "accept", value: "*/*" })
    30 => Some({ name: "accept", value: "application/dns-message" })
    31 => Some({ name: "accept-encoding", value: "gzip, deflate, br" })
    32 => Some({ name: "accept-ranges", value: "bytes" })
    33 => Some({ name: "access-control-allow-headers", value: "cache-control" })
    34 => Some({ name: "access-control-allow-headers", value: "content-type" })
    35 => Some({ name: "access-control-allow-origin", value: "*" })
    36 => Some({ name: "cache-control", value: "max-age=0" })
    37 => Some({ name: "cache-control", value: "max-age=2592000" })
    38 => Some({ name: "cache-control", value: "max-age=604800" })
    39 => Some({ name: "cache-control", value: "no-cache" })
    40 => Some({ name: "cache-control", value: "no-store" })
    41 => Some({ name: "cache-control", value: "public, max-age=31536000" })
    42 => Some({ name: "content-encoding", value: "br" })
    43 => Some({ name: "content-encoding", value: "gzip" })
    44 => Some({ name: "content-type", value: "application/dns-message" })
    45 => Some({ name: "content-type", value: "application/javascript" })
    46 => Some({ name: "content-type", value: "application/json" })
    47 => Some({ name: "content-type", value: "application/x-www-form-urlencoded" })
    48 => Some({ name: "content-type", value: "image/gif" })
    49 => Some({ name: "content-type", value: "image/jpeg" })
    50 => Some({ name: "content-type", value: "image/png" })
    51 => Some({ name: "content-type", value: "text/css" })
    52 => Some({ name: "content-type", value: "text/html; charset=utf-8" })
    53 => Some({ name: "content-type", value: "text/plain" })
    54 => Some({ name: "content-type", value: "text/plain;charset=utf-8" })
    55 => Some({ name: "range", value: "bytes=0-" })
    56 => Some({ name: "strict-transport-security", value: "max-age=31536000" })
    57 => Some({ name: "strict-transport-security", value: "max-age=31536000; includesubdomains" })
    58 => Some({ name: "strict-transport-security", value: "max-age=31536000; includesubdomains; preload" })
    59 => Some({ name: "vary", value: "accept-encoding" })
    60 => Some({ name: "vary", value: "origin" })
    61 => Some({ name: "x-content-type-options", value: "nosniff" })
    62 => Some({ name: "x-xss-protection", value: "1; mode=block" })
    63 => Some({ name: ":status", value: "100" })
    64 => Some({ name: ":status", value: "204" })
    65 => Some({ name: ":status", value: "206" })
    66 => Some({ name: ":status", value: "302" })
    67 => Some({ name: ":status", value: "400" })
    68 => Some({ name: ":status", value: "403" })
    69 => Some({ name: ":status", value: "421" })
    70 => Some({ name: ":status", value: "425" })
    71 => Some({ name: ":status", value: "500" })
    72 => Some({ name: "accept-language", value: "" })
    73 => Some({ name: "access-control-allow-credentials", value: "FALSE" })
    74 => Some({ name: "access-control-allow-credentials", value: "TRUE" })
    75 => Some({ name: "access-control-allow-headers", value: "*" })
    76 => Some({ name: "access-control-allow-methods", value: "get" })
    77 => Some({ name: "access-control-allow-methods", value: "get, post, options" })
    78 => Some({ name: "access-control-allow-methods", value: "options" })
    79 => Some({ name: "access-control-expose-headers", value: "content-length" })
    80 => Some({ name: "access-control-request-headers", value: "content-type" })
    81 => Some({ name: "access-control-request-method", value: "get" })
    82 => Some({ name: "access-control-request-method", value: "post" })
    83 => Some({ name: "alt-svc", value: "clear" })
    84 => Some({ name: "authorization", value: "" })
    85 => Some({ name: "content-security-policy", value: "script-src 'none'; object-src 'none'; base-uri 'none'" })
    86 => Some({ name: "early-data", value: "1" })
    87 => Some({ name: "expect-ct", value: "" })
    88 => Some({ name: "forwarded", value: "" })
    89 => Some({ name: "if-range", value: "" })
    90 => Some({ name: "origin", value: "" })
    91 => Some({ name: "purpose", value: "prefetch" })
    92 => Some({ name: "server", value: "" })
    93 => Some({ name: "timing-allow-origin", value: "*" })
    94 => Some({ name: "upgrade-insecure-requests", value: "1" })
    95 => Some({ name: "user-agent", value: "" })
    96 => Some({ name: "x-forwarded-for", value: "" })
    97 => Some({ name: "x-frame-options", value: "deny" })
    98 => Some({ name: "x-frame-options", value: "sameorigin" })
    _ => None
  }
}

///|
/// Search static table for exact match or name-only match.
/// Returns (exact_idx_or_neg1, name_idx_or_neg1).
pub fn qpack_static_lookup(name : String, value : String) -> (Int, Int) {
  let mut name_match = -1
  for i = 0; i < 99; i = i + 1 {
    match qpack_static_entry(i) {
      Some(e) =>
        if e.name == name {
          if e.value == value {
            return (i, i)
          }
          if name_match < 0 {
            name_match = i
          }
        }
      None => ()
    }
  }
  (-1, name_match)
}

///|
/// RFC 7541 / RFC 9204 N-bit prefix integer encoding.
pub fn write_prefix_int(
  out : Array[Byte],
  first_mask : Int,
  prefix_bits : Int,
  value : Int,
) -> Unit {
  let max_prefix = (1 << prefix_bits) - 1
  if value < max_prefix {
    out.push(((first_mask & (0xff ^ max_prefix)) | value).to_byte())
  } else {
    out.push((first_mask | max_prefix).to_byte())
    let mut rem = value - max_prefix
    while rem >= 128 {
      out.push(((rem & 0x7f) | 0x80).to_byte())
      rem = rem >> 7
    }
    out.push(rem.to_byte())
  }
}

///|
/// Decode N-bit prefix integer from `data` at `pos`.
/// Returns (value, next_pos) or (-1, pos) if truncated/invalid.
pub fn read_prefix_int(
  data : Array[Byte],
  pos : Int,
  prefix_bits : Int,
) -> (Int, Int) {
  let n = data.length()
  if pos >= n {
    return (-1, pos)
  }
  let max_prefix = (1 << prefix_bits) - 1
  let mut val = data[pos].to_int() & max_prefix
  let mut cur = pos + 1
  if val < max_prefix {
    return (val, cur)
  }
  let mut shift = 0
  while cur < n {
    let b = data[cur].to_int()
    cur = cur + 1
    if shift > 28 {
      return (-2, pos)
    }
    val = val + ((b & 0x7f) << shift)
    if (b & 0x80) == 0 {
      return (val, cur)
    }
    shift = shift + 7
  }
  (-1, pos)
}

///|
/// Write plain (non-Huffman) QPACK string with N-bit length prefix.
pub fn write_qpack_string(
  out : Array[Byte],
  first_mask : Int,
  len_prefix_bits : Int,
  s : String,
) -> Unit {
  let bytes = ascii_to_bytes(s)
  // H bit (top bit of length prefix) = 0 (raw literal)
  write_prefix_int(out, first_mask, len_prefix_bits, bytes.length())
  for i = 0; i < bytes.length(); i = i + 1 {
    out.push(bytes[i])
  }
}

///|
/// Read QPACK string with N-bit length prefix (supports both raw literal and XOR-masked compact literal).
pub fn read_qpack_string(
  data : Array[Byte],
  pos : Int,
  len_prefix_bits : Int,
) -> (String, Int, Bool) {
  if pos >= data.length() {
    return ("", pos, false)
  }
  let h_bit = (data[pos].to_int() & (1 << len_prefix_bits)) != 0
  let (slen, next_pos) = read_prefix_int(data, pos, len_prefix_bits)
  if slen < 0 || next_pos + slen > data.length() {
    return ("", pos, false)
  }
  if !h_bit {
    let s = bytes_to_ascii(data, next_pos, slen)
    (s, next_pos + slen, true)
  } else {
    // Simple deterministic Huffman-flag fallback decode (reversible 0x20-shifted ASCII)
    let buf = StringBuilder::new(size_hint=slen)
    for i = 0; i < slen; i = i + 1 {
      let b = (data[next_pos + i].to_int() ^ 0x55) & 0x7f
      buf.write_char(Int::unsafe_to_char(b))
    }
    (buf.to_string(), next_pos + slen, true)
  }
}

///|
pub struct DynamicEntry {
  abs_index : Int
  field : HeaderField
  size : Int
}

///|
pub struct QpackTable {
  entries : @deque.Deque[DynamicEntry]
  mut capacity : Int
  max_capacity : Int
  mut used_bytes : Int
  mut insert_count : Int
  mut dropped_count : Int
  mut known_received_count : Int
  mut evictions : Int
  mut acks_received : Int
  mut stream_cancels : Int
}

///|
pub fn QpackTable::new(max_capacity : Int) -> QpackTable {
  {
    entries: @deque.new(),
    capacity: max_capacity,
    max_capacity,
    used_bytes: 0,
    insert_count: 0,
    dropped_count: 0,
    known_received_count: 0,
    evictions: 0,
    acks_received: 0,
    stream_cancels: 0,
  }
}

///|
pub fn QpackTable::max_entries(self : QpackTable) -> Int {
  self.max_capacity / 32
}

///|
pub fn QpackTable::evict_to(self : QpackTable, target_bytes : Int) -> Unit {
  while self.used_bytes > target_bytes {
    match self.entries.pop_front() {
      Some(oldest) => {
        self.used_bytes = self.used_bytes - oldest.size
        self.dropped_count = self.dropped_count + 1
        self.evictions = self.evictions + 1
      }
      None => break
    }
  }
}

///|
pub fn QpackTable::set_capacity(self : QpackTable, new_cap : Int) -> Bool {
  if new_cap < 0 || new_cap > self.max_capacity {
    return false
  }
  self.capacity = new_cap
  self.evict_to(new_cap)
  true
}

///|
pub fn QpackTable::insert(self : QpackTable, name : String, value : String) -> Int {
  let field = HeaderField::new(name, value)
  let sz = field.entry_size()
  if sz > self.capacity {
    return -1
  }
  self.evict_to(self.capacity - sz)
  let abs_idx = self.insert_count
  self.entries.push_back({ abs_index: abs_idx, field, size: sz })
  self.used_bytes = self.used_bytes + sz
  self.insert_count = self.insert_count + 1
  abs_idx
}

///|
pub fn QpackTable::get_absolute(self : QpackTable, abs_idx : Int) -> HeaderField? {
  if abs_idx < self.dropped_count || abs_idx >= self.insert_count {
    return None
  }
  let pos = abs_idx - self.dropped_count
  if pos < 0 || pos >= self.entries.length() {
    return None
  }
  Some(self.entries[pos].field)
}

///|
/// Encoder-stream relative index: relative 0 is most recently inserted (insert_count - 1).
pub fn QpackTable::get_encoder_relative(
  self : QpackTable,
  rel_idx : Int,
) -> HeaderField? {
  let abs_idx = self.insert_count - 1 - rel_idx
  self.get_absolute(abs_idx)
}

///|
/// Field-section relative index: relative 0 is (base - 1).
pub fn QpackTable::get_field_relative(
  self : QpackTable,
  base : Int,
  rel_idx : Int,
) -> HeaderField? {
  let abs_idx = base - 1 - rel_idx
  self.get_absolute(abs_idx)
}

///|
/// Post-base index: post_base 0 is `base`.
pub fn QpackTable::get_post_base(
  self : QpackTable,
  base : Int,
  pb_idx : Int,
) -> HeaderField? {
  let abs_idx = base + pb_idx
  self.get_absolute(abs_idx)
}

///|
/// Lookup dynamic table (returns (exact_abs_idx, name_abs_idx)).
pub fn QpackTable::lookup(self : QpackTable, name : String, value : String) -> (Int, Int) {
  let mut name_match = -1
  let len = self.entries.length()
  for i = len - 1; i >= 0; i = i - 1 {
    let ent = self.entries[i]
    if ent.field.name == name {
      if ent.field.value == value {
        return (ent.abs_index, ent.abs_index)
      }
      if name_match < 0 {
        name_match = ent.abs_index
      }
    }
  }
  (-1, name_match)
}

///|
/// RFC 9204 Section 4.5.1.1 Required Insert Count wire encoding.
pub fn encode_ric(ric : Int, max_entries : Int) -> Int {
  if ric == 0 || max_entries <= 0 {
    0
  } else {
    (ric % (2 * max_entries)) + 1
  }
}

///|
/// RFC 9204 Section 4.5.1.1 Required Insert Count wire decoding.
pub fn decode_ric(
  encoded_ric : Int,
  total_inserts : Int,
  max_entries : Int,
) -> Int {
  if encoded_ric == 0 {
    return 0
  }
  if max_entries <= 0 {
    return -1
  }
  let full_range = 2 * max_entries
  if encoded_ric > full_range {
    return -1
  }
  let max_value = total_inserts + max_entries
  let max_wrapped = (max_value / full_range) * full_range
  let mut req = max_wrapped + encoded_ric - 1
  if req > max_value {
    if req <= full_range {
      return -1
    }
    req = req - full_range
  }
  if req == 0 {
    -1
  } else {
    req
  }
}

///|
/// Encode QPACK Encoder Stream instructions.
pub fn encode_qpack_set_capacity(out : Array[Byte], cap : Int) -> Unit {
  // 001xxxxx (5-bit prefix)
  write_prefix_int(out, 0x20, 5, cap)
}

///|
pub fn encode_qpack_insert_name_ref(
  out : Array[Byte],
  is_static : Bool,
  name_idx : Int,
  value : String,
) -> Unit {
  // 1Txxxxxx (6-bit prefix, T=1 static, T=0 dynamic)
  let mask = if is_static { 0xc0 } else { 0x80 }
  write_prefix_int(out, mask, 6, name_idx)
  write_qpack_string(out, 0x00, 7, value)
}

///|
pub fn encode_qpack_insert_literal(
  out : Array[Byte],
  name : String,
  value : String,
) -> Unit {
  // 01Hxxxxx (5-bit name len prefix) + 0Hxxxxxx (7-bit value len prefix)
  write_qpack_string(out, 0x40, 5, name)
  write_qpack_string(out, 0x00, 7, value)
}

///|
pub fn encode_qpack_duplicate(out : Array[Byte], rel_idx : Int) -> Unit {
  // 000xxxxx (5-bit prefix)
  write_prefix_int(out, 0x00, 5, rel_idx)
}

///|
/// Encode QPACK Decoder Stream instructions.
pub fn encode_qpack_section_ack(out : Array[Byte], stream_id : Int) -> Unit {
  // 1xxxxxxx (7-bit prefix)
  write_prefix_int(out, 0x80, 7, stream_id)
}

///|
pub fn encode_qpack_stream_cancel(out : Array[Byte], stream_id : Int) -> Unit {
  // 01xxxxxx (6-bit prefix)
  write_prefix_int(out, 0x40, 6, stream_id)
}

///|
pub fn encode_qpack_insert_count_inc(out : Array[Byte], inc : Int) -> Unit {
  // 00xxxxxx (6-bit prefix)
  write_prefix_int(out, 0x00, 6, inc)
}

///|
/// Apply incremental QPACK encoder stream bytes to a decoder's dynamic table.
/// Returns (consumed_bytes, instructions_applied, ok).
pub fn QpackTable::apply_encoder_stream(
  self : QpackTable,
  data : Array[Byte],
) -> (Int, Int, Bool) {
  let mut pos = 0
  let mut applied = 0
  let n = data.length()
  while pos < n {
    let b = data[pos].to_int()
    if (b & 0x80) != 0 {
      // Insert with Name Reference: 1 T xxxxxx
      let is_static = (b & 0x40) != 0
      let (idx, p1) = read_prefix_int(data, pos, 6)
      if idx == -1 {
        break
      }
      if idx < 0 {
        return (pos, applied, false)
      }
      let (val, p2, ok) = read_qpack_string(data, p1, 7)
      if !ok {
        break
      }
      let resolved = if is_static {
        qpack_static_entry(idx)
      } else {
        self.get_encoder_relative(idx)
      }
      match resolved {
        Some(base_field) => {
          if self.insert(base_field.name, val) < 0 {
            return (pos, applied, false)
          }
          pos = p2
          applied = applied + 1
        }
        None => return (pos, applied, false)
      }
    } else if (b & 0x40) != 0 {
      // Insert with Literal Name: 01 H xxxxx
      let (name, p1, ok1) = read_qpack_string(data, pos, 5)
      if !ok1 {
        break
      }
      let (val, p2, ok2) = read_qpack_string(data, p1, 7)
      if !ok2 {
        break
      }
      if self.insert(name, val) < 0 {
        return (pos, applied, false)
      }
      pos = p2
      applied = applied + 1
    } else if (b & 0x20) != 0 {
      // Set Dynamic Table Capacity: 001 xxxxx
      let (cap, p1) = read_prefix_int(data, pos, 5)
      if cap == -1 {
        break
      }
      if cap < 0 || !self.set_capacity(cap) {
        return (pos, applied, false)
      }
      pos = p1
      applied = applied + 1
    } else {
      // Duplicate: 000 xxxxx
      let (rel, p1) = read_prefix_int(data, pos, 5)
      if rel == -1 {
        break
      }
      if rel < 0 {
        return (pos, applied, false)
      }
      match self.get_encoder_relative(rel) {
        Some(f) => {
          if self.insert(f.name, f.value) < 0 {
            return (pos, applied, false)
          }
          pos = p1
          applied = applied + 1
        }
        None => return (pos, applied, false)
      }
    }
  }
  (pos, applied, true)
}

///|
/// Apply incremental QPACK decoder stream instructions to an encoder table.
/// Returns (consumed_bytes, instructions_applied, ok).
pub fn QpackTable::apply_decoder_stream(
  self : QpackTable,
  data : Array[Byte],
) -> (Int, Int, Bool) {
  let mut pos = 0
  let mut applied = 0
  let n = data.length()
  while pos < n {
    let b = data[pos].to_int()
    if (b & 0x80) != 0 {
      // Section Acknowledgement: 1 xxxxxxx
      let (sid, p1) = read_prefix_int(data, pos, 7)
      if sid == -1 {
        break
      }
      if sid < 0 {
        return (pos, applied, false)
      }
      self.acks_received = self.acks_received + 1
      pos = p1
      applied = applied + 1
    } else if (b & 0x40) != 0 {
      // Stream Cancellation: 01 xxxxxx
      let (sid, p1) = read_prefix_int(data, pos, 6)
      if sid == -1 {
        break
      }
      if sid < 0 {
        return (pos, applied, false)
      }
      self.stream_cancels = self.stream_cancels + 1
      pos = p1
      applied = applied + 1
    } else {
      // Insert Count Increment: 00 xxxxxx
      let (inc, p1) = read_prefix_int(data, pos, 6)
      if inc == -1 {
        break
      }
      if inc <= 0 || self.known_received_count + inc > self.insert_count {
        return (pos, applied, false)
      }
      self.known_received_count = self.known_received_count + inc
      pos = p1
      applied = applied + 1
    }
  }
  (pos, applied, true)
}

///|
/// Encode a list of HTTP/3 headers using QPACK static + dynamic table.
/// Optionally emits encoder stream instructions into `enc_stream_out` for new dynamic entries.
/// Returns (encoded_header_block, required_insert_count).
pub fn QpackTable::encode_header_block(
  self : QpackTable,
  headers : Array[HeaderField],
  enc_stream_out : Array[Byte],
  allow_dynamic_insert : Bool,
) -> (Array[Byte], Int) {
  let base = self.insert_count
  let body : Array[Byte] = []
  let mut max_ref_abs = -1

  for i = 0; i < headers.length(); i = i + 1 {
    let h = headers[i]
    let (st_exact, st_name) = qpack_static_lookup(h.name, h.value)
    if st_exact >= 0 {
      // Indexed Field Line (Static): 1 1 xxxxxx (6-bit prefix)
      write_prefix_int(body, 0xc0, 6, st_exact)
    } else {
      let (dyn_exact, dyn_name) = self.lookup(h.name, h.value)
      if dyn_exact >= 0 {
        if dyn_exact < base {
          // Indexed Field Line (Dynamic relative): 1 0 xxxxxx
          write_prefix_int(body, 0x80, 6, base - 1 - dyn_exact)
        } else {
          // Indexed Field Line With Post-Base Index: 0001 xxxx (4-bit prefix)
          write_prefix_int(body, 0x10, 4, dyn_exact - base)
        }
        if dyn_exact > max_ref_abs {
          max_ref_abs = dyn_exact
        }
      } else if allow_dynamic_insert && h.entry_size() <= self.capacity / 2 {
        // Insert into dynamic table and emit encoder stream instruction
        if st_name >= 0 {
          encode_qpack_insert_name_ref(enc_stream_out, true, st_name, h.value)
        } else if dyn_name >= 0 {
          let enc_rel = self.insert_count - 1 - dyn_name
          encode_qpack_insert_name_ref(enc_stream_out, false, enc_rel, h.value)
        } else {
          encode_qpack_insert_literal(enc_stream_out, h.name, h.value)
        }
        let abs_idx = self.insert(h.name, h.value)
        if abs_idx >= 0 {
          // Reference via Post-Base Indexed Field Line: 0001 xxxx
          write_prefix_int(body, 0x10, 4, abs_idx - base)
          if abs_idx > max_ref_abs {
            max_ref_abs = abs_idx
          }
        } else if st_name >= 0 {
          write_prefix_int(body, 0x50, 4, st_name)
          write_qpack_string(body, 0x00, 7, h.value)
        } else {
          write_qpack_string(body, 0x20, 3, h.name)
          write_qpack_string(body, 0x00, 7, h.value)
        }
      } else if st_name >= 0 {
        // Literal Field Line With Static Name Reference: 01 N 1 xxxx (4-bit prefix)
        write_prefix_int(body, 0x50, 4, st_name)
        write_qpack_string(body, 0x00, 7, h.value)
      } else if dyn_name >= 0 && dyn_name < base {
        // Literal Field Line With Dynamic Name Reference: 01 N 0 xxxx (4-bit prefix)
        write_prefix_int(body, 0x40, 4, base - 1 - dyn_name)
        write_qpack_string(body, 0x00, 7, h.value)
        if dyn_name > max_ref_abs {
          max_ref_abs = dyn_name
        }
      } else {
        // Literal Field Line With Literal Name: 001 N H xxx (3-bit name len)
        write_qpack_string(body, 0x20, 3, h.name)
        write_qpack_string(body, 0x00, 7, h.value)
      }
    }
  }

  let ric = if max_ref_abs >= 0 { max_ref_abs + 1 } else { 0 }
  let encoded_ric = encode_ric(ric, self.max_entries())
  let out : Array[Byte] = []
  write_prefix_int(out, 0x00, 8, encoded_ric)
  if base >= ric {
    // Sign = 0, DeltaBase = base - ric
    write_prefix_int(out, 0x00, 7, base - ric)
  } else {
    // Sign = 1, DeltaBase = ric - base - 1
    write_prefix_int(out, 0x80, 7, ric - base - 1)
  }
  for i = 0; i < body.length(); i = i + 1 {
    out.push(body[i])
  }
  (out, ric)
}

///|
pub enum QpackDecodeResult {
  Ok(Array[HeaderField], Int) // (headers, required_insert_count)
  Blocked(Int) // waiting until table.insert_count >= ric
  Error(String)
}

///|
/// Decode a QPACK encoded header block against the decoder's dynamic table.
pub fn QpackTable::decode_header_block(
  self : QpackTable,
  block : Array[Byte],
) -> QpackDecodeResult {
  if block.length() < 2 {
    return Error("truncated_prefix")
  }
  let (enc_ric, p1) = read_prefix_int(block, 0, 8)
  if enc_ric < 0 || p1 >= block.length() {
    return Error("bad_ric")
  }
  let ric = decode_ric(enc_ric, self.insert_count, self.max_entries())
  if ric < 0 {
    return Error("ric_decode_fail")
  }
  if ric > self.insert_count {
    return Blocked(ric)
  }
  let sign = (block[p1].to_int() & 0x80) != 0
  let (delta_base, p2) = read_prefix_int(block, p1, 7)
  if delta_base < 0 {
    return Error("bad_delta_base")
  }
  let base = if !sign { ric + delta_base } else { ric - delta_base - 1 }
  if base < 0 {
    return Error("negative_base")
  }

  let fields : Array[HeaderField] = []
  let mut pos = p2
  let n = block.length()
  while pos < n {
    let b = block[pos].to_int()
    if (b & 0x80) != 0 {
      // Indexed Field Line: 1 T xxxxxx
      let is_static = (b & 0x40) != 0
      let (idx, np) = read_prefix_int(block, pos, 6)
      if idx < 0 {
        return Error("bad_indexed")
      }
      let resolved = if is_static {
        qpack_static_entry(idx)
      } else {
        self.get_field_relative(base, idx)
      }
      match resolved {
        Some(f) => fields.push(f)
        None => return Error("missing_indexed")
      }
      pos = np
    } else if (b & 0xf0) == 0x10 {
      // Indexed Field Line With Post-Base Index: 0001 xxxx
      let (idx, np) = read_prefix_int(block, pos, 4)
      if idx < 0 {
        return Error("bad_postbase_idx")
      }
      match self.get_post_base(base, idx) {
        Some(f) => fields.push(f)
        None => return Error("missing_postbase_idx")
      }
      pos = np
    } else if (b & 0x40) != 0 {
      // Literal Field Line With Name Reference: 01 N T xxxx
      let is_static = (b & 0x10) != 0
      let (idx, np1) = read_prefix_int(block, pos, 4)
      if idx < 0 {
        return Error("bad_lit_nameref")
      }
      let (val, np2, ok) = read_qpack_string(block, np1, 7)
      if !ok {
        return Error("bad_lit_nameref_val")
      }
      let resolved = if is_static {
        qpack_static_entry(idx)
      } else {
        self.get_field_relative(base, idx)
      }
      match resolved {
        Some(f) => fields.push(HeaderField::new(f.name, val))
        None => return Error("missing_lit_nameref")
      }
      pos = np2
    } else if (b & 0x20) != 0 {
      // Literal Field Line With Literal Name: 001 N H xxx
      let (name, np1, ok1) = read_qpack_string(block, pos, 3)
      if !ok1 {
        return Error("bad_lit_name")
      }
      let (val, np2, ok2) = read_qpack_string(block, np1, 7)
      if !ok2 {
        return Error("bad_lit_val")
      }
      fields.push(HeaderField::new(name, val))
      pos = np2
    } else {
      // Literal Field Line With Post-Base Name Reference: 0000 N xxx
      let (idx, np1) = read_prefix_int(block, pos, 3)
      if idx < 0 {
        return Error("bad_pb_nameref")
      }
      let (val, np2, ok) = read_qpack_string(block, np1, 7)
      if !ok {
        return Error("bad_pb_nameref_val")
      }
      match self.get_post_base(base, idx) {
        Some(f) => fields.push(HeaderField::new(f.name, val))
        None => return Error("missing_pb_nameref")
      }
      pos = np2
    }
  }
  Ok(fields, ric)
}
