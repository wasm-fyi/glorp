// Heatshrink bounded-RAM streaming LZSS encoder & decoder state machines.
// Implements explicit finite-state streaming via multi-value (status, count) tuples
// over pre-allocated static sliding-window buffers and index tables.

priv enum SinkStatus {
  SinkOk
  SinkFull
  SinkMisuse
}

priv enum PollStatus {
  PollEmpty
  PollMore
  PollMisuse
}

priv enum FinishStatus {
  FinishDone
  FinishMore
}

priv enum EncState {
  EncNotFull
  EncFilled
  EncSearch
  EncYieldTagBit
  EncYieldLiteral
  EncYieldBrIndex
  EncYieldBrLength
  EncSaveBacklog
  EncFlushBits
  EncDone
}

priv enum DecState {
  DecTagBit
  DecYieldLiteral
  DecBackrefIndexMsb
  DecBackrefIndexLsb
  DecBackrefCountMsb
  DecBackrefCountLsb
  DecYieldBackref
}

let hs_literal_marker : Int = 1
let hs_backref_marker : Int = 0
let hs_no_bits : Int = -1
let hs_match_not_found : Int = 0xFFFF

priv struct HeatshrinkEncoder {
  window_sz2 : Int
  lookahead_sz2 : Int
  window_len : Int
  lookahead_sz : Int
  mut input_size : Int
  mut match_scan_index : Int
  mut match_length : Int
  mut match_pos : Int
  mut outgoing_bits : Int
  mut outgoing_bits_count : Int
  mut finishing : Bool
  mut state : EncState
  mut current_byte : Int
  mut bit_index : Int
  buffer : FixedArray[Byte]
  index : FixedArray[Int]
  last_seen : FixedArray[Int]
}

fn HeatshrinkEncoder::new(window_sz2 : Int, lookahead_sz2 : Int) -> HeatshrinkEncoder {
  let wlen = 1 << window_sz2
  let buf_sz = 2 * wlen
  {
    window_sz2,
    lookahead_sz2,
    window_len: wlen,
    lookahead_sz: 1 << lookahead_sz2,
    input_size: 0,
    match_scan_index: 0,
    match_length: 0,
    match_pos: 0,
    outgoing_bits: 0,
    outgoing_bits_count: 0,
    finishing: false,
    state: EncNotFull,
    current_byte: 0,
    bit_index: 0x80,
    buffer: FixedArray::make(buf_sz, b'\x00'),
    index: FixedArray::make(buf_sz, -1),
    last_seen: FixedArray::make(256, -1),
  }
}

fn HeatshrinkEncoder::reset(self : HeatshrinkEncoder) -> Unit {
  self.buffer.fill(b'\x00')
  self.input_size = 0
  self.match_scan_index = 0
  self.match_length = 0
  self.match_pos = 0
  self.outgoing_bits = 0
  self.outgoing_bits_count = 0
  self.finishing = false
  self.state = EncNotFull
  self.current_byte = 0
  self.bit_index = 0x80
}

fn HeatshrinkEncoder::sink(
  self : HeatshrinkEncoder,
  in_buf : FixedArray[Byte],
  in_off : Int,
  size : Int
) -> (SinkStatus, Int) {
  if self.finishing {
    return (SinkMisuse, 0)
  }
  match self.state {
    EncNotFull => ()
    _ => return (SinkMisuse, 0)
  }
  let write_off = self.window_len + self.input_size
  let rem = self.window_len - self.input_size
  let cp_sz = if rem < size { rem } else { size }
  if cp_sz > 0 {
    in_buf.blit_to(self.buffer, len=cp_sz, src_offset=in_off, dst_offset=write_off)
    self.input_size = self.input_size + cp_sz
  }
  if cp_sz == rem {
    self.state = EncFilled
  }
  (SinkOk, cp_sz)
}

fn HeatshrinkEncoder::do_indexing(self : HeatshrinkEncoder) -> Unit {
  self.last_seen.fill(-1)
  let end = self.window_len + self.input_size
  for i = 0; i < end; i = i + 1 {
    let v = self.buffer[i].to_int()
    self.index[i] = self.last_seen[v]
    self.last_seen[v] = i
  }
}

fn HeatshrinkEncoder::find_longest_match(
  self : HeatshrinkEncoder,
  start : Int,
  end : Int,
  maxlen : Int
) -> (Int, Int) {
  let mut match_maxlen = 0
  let mut match_index = hs_match_not_found
  let mut pos = self.index[end]

  while pos >= start {
    if self.buffer[pos + match_maxlen] == self.buffer[end + match_maxlen] {
      let mut len = 0
      while len < maxlen && self.buffer[pos + len] == self.buffer[end + len] {
        len = len + 1
      }
      if len > match_maxlen {
        match_maxlen = len
        match_index = pos
        if len == maxlen {
          break
        }
      }
    }
    pos = self.index[pos]
  }

  let break_even_point = 1 + self.window_sz2 + self.lookahead_sz2
  if match_maxlen > break_even_point / 8 {
    (end - match_index, match_maxlen)
  } else {
    (hs_match_not_found, 0)
  }
}

fn HeatshrinkEncoder::push_bits(
  self : HeatshrinkEncoder,
  count : Int,
  bits : Int,
  out_buf : FixedArray[Byte],
  out_off : Int,
  out_written : Int
) -> Int {
  let mut written = out_written
  if count == 8 && self.bit_index == 0x80 {
    out_buf[out_off + written] = (bits & 0xFF).to_byte()
    return written + 1
  }
  let mut i = count - 1
  while i >= 0 {
    if (bits & (1 << i)) != 0 {
      self.current_byte = self.current_byte | self.bit_index
    }
    self.bit_index = self.bit_index >> 1
    if self.bit_index == 0 {
      self.bit_index = 0x80
      out_buf[out_off + written] = self.current_byte.to_byte()
      written = written + 1
      self.current_byte = 0
    }
    i = i - 1
  }
  written
}

fn HeatshrinkEncoder::push_outgoing_bits(
  self : HeatshrinkEncoder,
  out_buf : FixedArray[Byte],
  out_off : Int,
  out_written : Int
) -> (Int, Int) {
  let count : Int = if self.outgoing_bits_count > 8 {
    8
  } else {
    self.outgoing_bits_count
  }
  let bits : Int = if self.outgoing_bits_count > 8 {
    self.outgoing_bits >> (self.outgoing_bits_count - 8)
  } else {
    self.outgoing_bits
  }
  let mut written = out_written
  if count > 0 {
    written = self.push_bits(count, bits, out_buf, out_off, written)
    self.outgoing_bits_count = self.outgoing_bits_count - count
  }
  (count, written)
}

fn HeatshrinkEncoder::save_backlog(self : HeatshrinkEncoder) -> Unit {
  let msi = self.match_scan_index
  let rem = self.window_len - msi
  let shift_sz = self.window_len + rem
  self.buffer.blit_to(self.buffer, len=shift_sz, src_offset=msi, dst_offset=0)
  self.match_scan_index = 0
  self.input_size = self.input_size - msi
}

fn HeatshrinkEncoder::poll(
  self : HeatshrinkEncoder,
  out_buf : FixedArray[Byte],
  out_off : Int,
  out_cap : Int
) -> (PollStatus, Int) {
  if out_cap <= 0 {
    return (PollMisuse, 0)
  }
  let mut written = 0
  while true {
    let prev_state = self.state
    match prev_state {
      EncNotFull => return (PollEmpty, written)
      EncFilled => {
        self.do_indexing()
        self.state = EncSearch
      }
      EncSearch => {
        let msi = self.match_scan_index
        let cutoff = self.input_size - (if self.finishing { 1 } else { self.lookahead_sz })
        if msi > cutoff {
          self.state = if self.finishing { EncFlushBits } else { EncSaveBacklog }
        } else {
          let end = self.window_len + msi
          let start = end - self.window_len
          let rem_in = self.input_size - msi
          let max_possible = if rem_in < self.lookahead_sz {
            rem_in
          } else {
            self.lookahead_sz
          }
          let (mpos, mlen) = self.find_longest_match(start, end, max_possible)
          if mpos == hs_match_not_found {
            self.match_scan_index = msi + 1
            self.match_length = 0
          } else {
            self.match_pos = mpos
            self.match_length = mlen
          }
          self.state = EncYieldTagBit
        }
      }
      EncYieldTagBit => {
        if written < out_cap {
          if self.match_length == 0 {
            written = self.push_bits(1, hs_literal_marker, out_buf, out_off, written)
            self.state = EncYieldLiteral
          } else {
            written = self.push_bits(1, hs_backref_marker, out_buf, out_off, written)
            self.outgoing_bits = self.match_pos - 1
            self.outgoing_bits_count = self.window_sz2
            self.state = EncYieldBrIndex
          }
        }
      }
      EncYieldLiteral => {
        if written < out_cap {
          let c = self.buffer[self.window_len + self.match_scan_index - 1].to_int()
          written = self.push_bits(8, c, out_buf, out_off, written)
          self.state = EncSearch
        }
      }
      EncYieldBrIndex => {
        if written < out_cap {
          let (pushed, next_w) = self.push_outgoing_bits(out_buf, out_off, written)
          written = next_w
          if pushed == 0 {
            self.outgoing_bits = self.match_length - 1
            self.outgoing_bits_count = self.lookahead_sz2
            self.state = EncYieldBrLength
          }
        }
      }
      EncYieldBrLength => {
        if written < out_cap {
          let (pushed, next_w) = self.push_outgoing_bits(out_buf, out_off, written)
          written = next_w
          if pushed == 0 {
            self.match_scan_index = self.match_scan_index + self.match_length
            self.match_length = 0
            self.state = EncSearch
          }
        }
      }
      EncSaveBacklog => {
        self.save_backlog()
        self.state = EncNotFull
      }
      EncFlushBits => {
        if self.bit_index == 0x80 {
          self.state = EncDone
          return (PollEmpty, written)
        } else if written < out_cap {
          out_buf[out_off + written] = self.current_byte.to_byte()
          written = written + 1
          self.bit_index = 0x80
          self.state = EncDone
          return (PollEmpty, written)
        }
      }
      EncDone => return (PollEmpty, written)
    }
    if self.state == prev_state && written == out_cap {
      return (PollMore, written)
    }
  }
  (PollEmpty, written)
}

fn HeatshrinkEncoder::finish(self : HeatshrinkEncoder) -> (FinishStatus, Int) {
  self.finishing = true
  match self.state {
    EncNotFull => self.state = EncFilled
    _ => ()
  }
  match self.state {
    EncDone => (FinishDone, self.input_size)
    _ => (FinishMore, self.input_size)
  }
}

priv struct HeatshrinkDecoder {
  window_sz2 : Int
  lookahead_sz2 : Int
  window_mask : Int
  in_cap : Int
  mut input_size : Int
  mut input_index : Int
  mut bit_index : Int
  mut current_byte : Int
  mut output_count : Int
  mut output_index : Int
  mut head_index : Int
  mut state : DecState
  in_buf : FixedArray[Byte]
  window : FixedArray[Byte]
}

fn HeatshrinkDecoder::new(
  in_cap : Int,
  window_sz2 : Int,
  lookahead_sz2 : Int
) -> HeatshrinkDecoder {
  let wlen = 1 << window_sz2
  {
    window_sz2,
    lookahead_sz2,
    window_mask: wlen - 1,
    in_cap,
    input_size: 0,
    input_index: 0,
    bit_index: 0,
    current_byte: 0,
    output_count: 0,
    output_index: 0,
    head_index: 0,
    state: DecTagBit,
    in_buf: FixedArray::make(in_cap, b'\x00'),
    window: FixedArray::make(wlen, b'\x00'),
  }
}

fn HeatshrinkDecoder::reset(self : HeatshrinkDecoder) -> Unit {
  self.in_buf.fill(b'\x00')
  self.window.fill(b'\x00')
  self.input_size = 0
  self.input_index = 0
  self.bit_index = 0
  self.current_byte = 0
  self.output_count = 0
  self.output_index = 0
  self.head_index = 0
  self.state = DecTagBit
}

fn HeatshrinkDecoder::sink(
  self : HeatshrinkDecoder,
  src : FixedArray[Byte],
  src_off : Int,
  size : Int
) -> (SinkStatus, Int) {
  let rem = self.in_cap - self.input_size
  if rem == 0 {
    return (SinkFull, 0)
  }
  let cp_sz = if rem < size { rem } else { size }
  if cp_sz > 0 {
    src.blit_to(self.in_buf, len=cp_sz, src_offset=src_off, dst_offset=self.input_size)
    self.input_size = self.input_size + cp_sz
  }
  (SinkOk, cp_sz)
}

fn HeatshrinkDecoder::get_bits(self : HeatshrinkDecoder, count : Int) -> Int {
  if count > 15 || count <= 0 {
    return hs_no_bits
  }
  if self.input_size == 0 && self.bit_index < (1 << (count - 1)) {
    return hs_no_bits
  }
  let mut acc = 0
  for i = 0; i < count; i = i + 1 {
    if self.bit_index == 0 {
      if self.input_size == 0 {
        return hs_no_bits
      }
      self.current_byte = self.in_buf[self.input_index].to_int()
      self.input_index = self.input_index + 1
      if self.input_index == self.input_size {
        self.input_index = 0
        self.input_size = 0
      }
      self.bit_index = 0x80
    }
    acc = acc << 1
    if (self.current_byte & self.bit_index) != 0 {
      acc = acc | 1
    }
    self.bit_index = self.bit_index >> 1
  }
  acc
}

fn HeatshrinkDecoder::poll(
  self : HeatshrinkDecoder,
  out_buf : FixedArray[Byte],
  out_off : Int,
  out_cap : Int
) -> (PollStatus, Int) {
  let mut written = 0
  while true {
    let prev_state = self.state
    match prev_state {
      DecTagBit => {
        let bits = self.get_bits(1)
        if bits == hs_no_bits {
          ()
        } else if bits != 0 {
          self.state = DecYieldLiteral
        } else if self.window_sz2 > 8 {
          self.state = DecBackrefIndexMsb
        } else {
          self.output_index = 0
          self.state = DecBackrefIndexLsb
        }
      }
      DecYieldLiteral => {
        if written < out_cap {
          let byte_val = self.get_bits(8)
          if byte_val != hs_no_bits {
            let c = (byte_val & 0xFF).to_byte()
            self.window[self.head_index & self.window_mask] = c
            self.head_index = self.head_index + 1
            out_buf[out_off + written] = c
            written = written + 1
            self.state = DecTagBit
          }
        }
      }
      DecBackrefIndexMsb => {
        let bits = self.get_bits(self.window_sz2 - 8)
        if bits != hs_no_bits {
          self.output_index = bits << 8
          self.state = DecBackrefIndexLsb
        }
      }
      DecBackrefIndexLsb => {
        let bit_ct = if self.window_sz2 < 8 { self.window_sz2 } else { 8 }
        let bits = self.get_bits(bit_ct)
        if bits != hs_no_bits {
          self.output_index = (self.output_index | bits) + 1
          self.output_count = 0
          self.state = if self.lookahead_sz2 > 8 {
            DecBackrefCountMsb
          } else {
            DecBackrefCountLsb
          }
        }
      }
      DecBackrefCountMsb => {
        let bits = self.get_bits(self.lookahead_sz2 - 8)
        if bits != hs_no_bits {
          self.output_count = bits << 8
          self.state = DecBackrefCountLsb
        }
      }
      DecBackrefCountLsb => {
        let bit_ct = if self.lookahead_sz2 < 8 { self.lookahead_sz2 } else { 8 }
        let bits = self.get_bits(bit_ct)
        if bits != hs_no_bits {
          self.output_count = (self.output_count | bits) + 1
          self.state = DecYieldBackref
        }
      }
      DecYieldBackref => {
        let avail = out_cap - written
        if avail > 0 {
          let count = if self.output_count < avail {
            self.output_count
          } else {
            avail
          }
          let neg_offset = self.output_index
          for i = 0; i < count; i = i + 1 {
            let c = self.window[(self.head_index - neg_offset) & self.window_mask]
            out_buf[out_off + written] = c
            written = written + 1
            self.window[self.head_index & self.window_mask] = c
            self.head_index = self.head_index + 1
          }
          self.output_count = self.output_count - count
          if self.output_count == 0 {
            self.state = DecTagBit
          }
        }
      }
    }
    if self.state == prev_state {
      if written == out_cap {
        return (PollMore, written)
      }
      return (PollEmpty, written)
    }
  }
  (PollEmpty, written)
}

fn HeatshrinkDecoder::finish(self : HeatshrinkDecoder) -> (FinishStatus, Int) {
  match self.state {
    DecTagBit
    | DecBackrefIndexLsb
    | DecBackrefIndexMsb
    | DecBackrefCountLsb
    | DecBackrefCountMsb
    | DecYieldLiteral =>
      if self.input_size == 0 {
        (FinishDone, self.input_size)
      } else {
        (FinishMore, self.input_size)
      }
    DecYieldBackref => (FinishMore, self.input_size)
  }
}

// Required manual Eq on EncState and DecState for state change detection
impl Eq for EncState with equal(self, other) {
  match (self, other) {
    (EncNotFull, EncNotFull)
    | (EncFilled, EncFilled)
    | (EncSearch, EncSearch)
    | (EncYieldTagBit, EncYieldTagBit)
    | (EncYieldLiteral, EncYieldLiteral)
    | (EncYieldBrIndex, EncYieldBrIndex)
    | (EncYieldBrLength, EncYieldBrLength)
    | (EncSaveBacklog, EncSaveBacklog)
    | (EncFlushBits, EncFlushBits)
    | (EncDone, EncDone) => true
    _ => false
  }
}

impl Eq for DecState with equal(self, other) {
  match (self, other) {
    (DecTagBit, DecTagBit)
    | (DecYieldLiteral, DecYieldLiteral)
    | (DecBackrefIndexMsb, DecBackrefIndexMsb)
    | (DecBackrefIndexLsb, DecBackrefIndexLsb)
    | (DecBackrefCountMsb, DecBackrefCountMsb)
    | (DecBackrefCountLsb, DecBackrefCountLsb)
    | (DecYieldBackref, DecYieldBackref) => true
    _ => false
  }
}
