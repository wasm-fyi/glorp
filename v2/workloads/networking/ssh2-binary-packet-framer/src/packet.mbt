pub fn read_u32_be(buf : Array[Byte], off : Int) -> UInt {
  let b0 = buf[off].to_uint()
  let b1 = buf[off + 1].to_uint()
  let b2 = buf[off + 2].to_uint()
  let b3 = buf[off + 3].to_uint()
  (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

pub fn write_u32_be(out : Array[Byte], v : UInt) -> Unit {
  out.push(((v >> 24) & 0xFFU).to_byte())
  out.push(((v >> 16) & 0xFFU).to_byte())
  out.push(((v >> 8) & 0xFFU).to_byte())
  out.push((v & 0xFFU).to_byte())
}

pub fn write_ssh_string(out : Array[Byte], data : Array[Byte]) -> Unit {
  write_u32_be(out, data.length().reinterpret_as_uint())
  for i = 0; i < data.length(); i = i + 1 {
    out.push(data[i])
  }
}

pub fn write_ssh_ascii(out : Array[Byte], s : String) -> Unit {
  let len = s.length()
  write_u32_be(out, len.reinterpret_as_uint())
  for i = 0; i < len; i = i + 1 {
    out.push((s[i].to_int() & 0xFF).to_byte())
  }
}

pub struct ByteCursor {
  buf : Array[Byte]
  mut pos : Int
  end : Int
}

pub fn ByteCursor::new(buf : Array[Byte], start : Int, end : Int) -> ByteCursor {
  { buf, pos: start, end }
}

pub fn ByteCursor::remaining(self : ByteCursor) -> Int {
  self.end - self.pos
}

pub fn ByteCursor::read_u8(self : ByteCursor) -> Int? {
  if self.pos >= self.end {
    return None
  }
  let v = self.buf[self.pos].to_int()
  self.pos = self.pos + 1
  Some(v)
}

pub fn ByteCursor::read_u32(self : ByteCursor) -> UInt? {
  if self.pos + 4 > self.end {
    return None
  }
  let v = read_u32_be(self.buf, self.pos)
  self.pos = self.pos + 4
  Some(v)
}

pub fn ByteCursor::read_bytes(self : ByteCursor, n : Int) -> Array[Byte]? {
  if n < 0 || self.pos + n > self.end {
    return None
  }
  let res : Array[Byte] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    res.push(self.buf[self.pos + i])
  }
  self.pos = self.pos + n
  Some(res)
}

pub fn ByteCursor::read_ssh_string(self : ByteCursor) -> Array[Byte]? {
  match self.read_u32() {
    None => None
    Some(len_u) => {
      let len = len_u.reinterpret_as_int()
      if len < 0 || len > 65536 {
        return None
      }
      self.read_bytes(len)
    }
  }
}

pub fn compute_packet_mac(seq : UInt, pkt_bytes : Array[Byte], start : Int, total_len : Int) -> UInt64 {
  let mut h = 14695981039346656037UL ^ seq.to_uint64()
  h = h * 1099511628211UL
  for i = 0; i < total_len; i = i + 1 {
    h = (h ^ pkt_bytes[start + i].to_uint64()) * 1099511628211UL
  }
  h
}

pub fn frame_ssh_packet(
  payload : Array[Byte],
  block_size : Int,
  seq : UInt,
  with_mac : Bool,
  seed : UInt64
) -> Array[Byte] {
  let bs = if block_size < 8 { 8 } else { block_size }
  let body_min = 4 + 1 + payload.length()
  let rem = body_min % bs
  let mut pad_len = if rem == 0 { 0 } else { bs - rem }
  if pad_len < 4 {
    pad_len = pad_len + bs
  }
  let packet_len = 1 + payload.length() + pad_len
  let out : Array[Byte] = Array(capacity=4 + packet_len + 8)
  write_u32_be(out, packet_len.reinterpret_as_uint())
  out.push((pad_len & 0xFF).to_byte())
  for i = 0; i < payload.length(); i = i + 1 {
    out.push(payload[i])
  }
  let mut x = seed ^ seq.to_uint64()
  for _i = 0; _i < pad_len; _i = _i + 1 {
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    out.push((x & 0xFFUL).to_byte())
  }
  if with_mac {
    let mac = compute_packet_mac(seq, out, 0, 4 + packet_len)
    write_u32_be(out, ((mac >> 32) & 0xFFFFFFFFUL).to_uint())
    write_u32_be(out, (mac & 0xFFFFFFFFUL).to_uint())
  }
  out
}

pub struct ParsedPacket {
  msg_type : Int
  payload_start : Int
  payload_end : Int
  padding_len : Int
  mac_ok : Bool
}

pub enum FrameStatus {
  Incomplete
  Invalid(Int)
  Ready(ParsedPacket, Int)
}

pub struct StreamFramer {
  buf : Array[Byte]
  mut head : Int
  mut seq_num : UInt
  block_size : Int
  mac_len : Int
}

pub fn StreamFramer::new(block_size : Int, mac_len : Int) -> StreamFramer {
  { buf: Array(capacity=4096), head: 0, seq_num: 0U, block_size, mac_len }
}

pub fn StreamFramer::feed(self : StreamFramer, chunk : Array[Byte], offset : Int, len : Int) -> Unit {
  if self.head > 2048 {
    let rem = self.buf.length() - self.head
    for i = 0; i < rem; i = i + 1 {
      self.buf[i] = self.buf[self.head + i]
    }
    self.buf.truncate(rem)
    self.head = 0
  }
  for i = 0; i < len; i = i + 1 {
    self.buf.push(chunk[offset + i])
  }
}

pub fn StreamFramer::next_packet(self : StreamFramer) -> FrameStatus {
  let avail = self.buf.length() - self.head
  if avail < 5 {
    return Incomplete
  }
  let pkt_len = read_u32_be(self.buf, self.head).reinterpret_as_int()
  if pkt_len < 2 || pkt_len > 35000 {
    return Invalid(1)
  }
  let total_wire = 4 + pkt_len
  if total_wire % self.block_size != 0 {
    return Invalid(2)
  }
  if avail < total_wire + self.mac_len {
    return Incomplete
  }
  let pad_len = self.buf[self.head + 4].to_int()
  if pad_len < 4 || pad_len >= pkt_len {
    return Invalid(3)
  }
  let payload_len = pkt_len - 1 - pad_len
  if payload_len < 1 {
    return Invalid(4)
  }
  let mut mac_ok = true
  if self.mac_len == 8 {
    let expected = compute_packet_mac(self.seq_num, self.buf, self.head, total_wire)
    let hi = read_u32_be(self.buf, self.head + total_wire).to_uint64()
    let lo = read_u32_be(self.buf, self.head + total_wire + 4).to_uint64()
    let got = (hi << 32) | lo
    mac_ok = expected == got
  }
  let payload_start = self.head + 5
  let payload_end = payload_start + payload_len
  let msg_type = self.buf[payload_start].to_int()
  let consumed = total_wire + self.mac_len
  self.head = self.head + consumed
  self.seq_num = self.seq_num + 1U
  Ready({ msg_type, payload_start, payload_end, padding_len: pad_len, mac_ok }, consumed)
}
