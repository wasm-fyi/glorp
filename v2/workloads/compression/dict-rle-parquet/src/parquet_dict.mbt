/// Open-addressing hash dictionary and Parquet hybrid RLE/Bit-Packed codec.

fn hash_bytes(b : Bytes) -> UInt {
  let mut h = 2166136261U
  for i = 0; i < b.length(); i = i + 1 {
    h = (h ^ b[i].to_uint()) * 16777619U
  }
  // Avalanche mix for better open-addressing probe distribution
  h = h ^ (h >> 16)
  h = h * 0x85EBCA6BU
  h = h ^ (h >> 13)
  h
}

pub struct OpenAddrDict {
  entries : Array[Bytes]
  hashes : Array[UInt]
  mut slots : FixedArray[Int]
  mut mask : Int
}

pub fn OpenAddrDict::new(initial_cap : Int) -> OpenAddrDict {
  let mut cap = 16
  while cap < initial_cap {
    cap = cap << 1
  }
  {
    entries: [],
    hashes: [],
    slots: FixedArray::make(cap, -1),
    mask: cap - 1,
  }
}

fn OpenAddrDict::rehash(self : OpenAddrDict) -> Unit {
  let new_cap = self.slots.length() << 1
  let new_slots = FixedArray::make(new_cap, -1)
  let new_mask = new_cap - 1
  for id = 0; id < self.entries.length(); id = id + 1 {
    let mut pos = self.hashes[id].reinterpret_as_int() & new_mask
    while new_slots[pos] >= 0 {
      pos = (pos + 1) & new_mask
    }
    new_slots[pos] = id
  }
  self.slots = new_slots
  self.mask = new_mask
}

pub fn OpenAddrDict::intern(self : OpenAddrDict, val : Bytes) -> Int {
  // Maintain <= 65% load factor
  if (self.entries.length() + 1) * 10 > self.slots.length() * 6 {
    self.rehash()
  }
  let h = hash_bytes(val)
  let mut pos = h.reinterpret_as_int() & self.mask
  while true {
    let existing = self.slots[pos]
    if existing < 0 {
      let id = self.entries.length()
      self.entries.push(val)
      self.hashes.push(h)
      self.slots[pos] = id
      return id
    }
    if self.hashes[existing] == h && self.entries[existing] == val {
      return existing
    }
    pos = (pos + 1) & self.mask
  }
  -1
}

fn write_uleb128(buf : Array[Byte], val : UInt) -> Unit {
  let mut v = val
  while true {
    let b = (v & 0x7FU)
    v = v >> 7
    if v == 0U {
      buf.push(b.to_byte())
      break
    } else {
      buf.push((b | 0x80U).to_byte())
    }
  }
}

fn read_uleb128(buf : Array[Byte], pos_ref : FixedArray[Int]) -> UInt {
  let mut res = 0U
  let mut shift = 0
  let mut pos = pos_ref[0]
  while pos < buf.length() {
    let b = buf[pos].to_uint()
    pos = pos + 1
    res = res | ((b & 0x7FU) << shift)
    if (b & 0x80U) == 0U {
      break
    }
    shift = shift + 7
  }
  pos_ref[0] = pos
  res
}

pub fn bit_width_for_cardinality(card : Int) -> Int {
  if card <= 1 {
    return 0
  }
  let mut max_id = card - 1
  let mut w = 0
  while max_id > 0 {
    w = w + 1
    max_id = max_id >> 1
  }
  w
}

/// Emit a Parquet bit-packed run for `count` values (padded to a multiple of 8).
/// When `pad_tail` is false, only complete groups of 8 are bit-packed and any
/// trailing `< 8` values are emitted as short RLE runs so no phantom zeros are
/// inserted mid-stream.
fn flush_bitpack_run(
  out : Array[Byte],
  vals : Array[Int],
  bit_width : Int,
  pad_tail : Bool,
) -> Unit {
  if vals.length() == 0 {
    return
  }
  let full_limit = if pad_tail {
    vals.length()
  } else {
    (vals.length() / 8) * 8
  }
  let mut idx = 0
  // Parquet caps a single bit-packed run at 63 groups (504 values)
  while idx < full_limit {
    let rem = full_limit - idx
    let take = if rem > 504 { 504 } else { rem }
    let groups = (take + 7) / 8
    let header = ((groups.reinterpret_as_uint()) << 1) | 1U
    write_uleb128(out, header)

    let padded = groups * 8
    let mut bit_buf = 0UL
    let mut bit_cnt = 0
    for k = 0; k < padded; k = k + 1 {
      let v = if idx + k < full_limit {
        vals[idx + k].to_uint64()
      } else {
        0UL
      }
      bit_buf = bit_buf | (v << bit_cnt)
      bit_cnt = bit_cnt + bit_width
      while bit_cnt >= 8 {
        out.push((bit_buf & 0xFFUL).to_byte())
        bit_buf = bit_buf >> 8
        bit_cnt = bit_cnt - 8
      }
    }
    if bit_cnt > 0 {
      out.push((bit_buf & 0xFFUL).to_byte())
    }
    idx = idx + take
  }
  // Emit any non-multiple-of-8 tail mid-stream as exact RLE runs
  while idx < vals.length() {
    let v = vals[idx]
    let mut r = 1
    while idx + r < vals.length() && vals[idx + r] == v {
      r = r + 1
    }
    emit_rle_run(out, v, r, bit_width)
    idx = idx + r
  }
  vals.clear()
}

fn emit_rle_run(
  out : Array[Byte],
  val : Int,
  run_len : Int,
  bit_width : Int,
) -> Unit {
  let header = (run_len.reinterpret_as_uint()) << 1
  write_uleb128(out, header)
  let byte_width = (bit_width + 7) / 8
  let mut v = val.reinterpret_as_uint()
  for _b = 0; _b < byte_width; _b = _b + 1 {
    out.push((v & 0xFFU).to_byte())
    v = v >> 8
  }
}

pub fn encode_rle_bitpack_hybrid(ids : Array[Int], bit_width : Int) -> Array[Byte] {
  let out : Array[Byte] = []
  out.push(bit_width.to_byte())
  if ids.length() == 0 || bit_width == 0 {
    return out
  }

  let bp_buf : Array[Int] = []
  let mut i = 0
  let n = ids.length()

  while i < n {
    let cur = ids[i]
    let mut run_len = 1
    while i + run_len < n && ids[i + run_len] == cur {
      run_len = run_len + 1
    }

    if run_len >= 8 {
      // Flush accumulated bit-packed values without inserting mid-stream padding
      flush_bitpack_run(out, bp_buf, bit_width, false)
      emit_rle_run(out, cur, run_len, bit_width)
      i = i + run_len
    } else {
      for _k = 0; _k < run_len; _k = _k + 1 {
        bp_buf.push(cur)
      }
      i = i + run_len
    }
  }
  flush_bitpack_run(out, bp_buf, bit_width, true)
  out
}

pub fn decode_rle_bitpack_hybrid(
  encoded : Array[Byte],
  expected_count : Int,
) -> Array[Int] {
  let out : Array[Int] = []
  if expected_count == 0 {
    return out
  }
  let bit_width = encoded[0].to_int()
  if bit_width == 0 {
    for _i = 0; _i < expected_count; _i = _i + 1 {
      out.push(0)
    }
    return out
  }

  let pos_ref = FixedArray::make(1, 1)
  let byte_width = (bit_width + 7) / 8
  let mask = if bit_width >= 32 {
    0xFFFFFFFFUL
  } else {
    (1UL << bit_width) - 1UL
  }

  while out.length() < expected_count && pos_ref[0] < encoded.length() {
    let header = read_uleb128(encoded, pos_ref)
    if (header & 1U) == 0U {
      // RLE run
      let run_len = (header >> 1).reinterpret_as_int()
      let mut val = 0U
      for b = 0; b < byte_width; b = b + 1 {
        let byte_v = encoded[pos_ref[0]].to_uint()
        pos_ref[0] = pos_ref[0] + 1
        val = val | (byte_v << (b * 8))
      }
      let id = val.reinterpret_as_int()
      for _k = 0; _k < run_len; _k = _k + 1 {
        if out.length() < expected_count {
          out.push(id)
        }
      }
    } else {
      // Bit-packed run
      let groups = (header >> 1).reinterpret_as_int()
      let total_vals = groups * 8
      let total_bytes = groups * bit_width
      let start_pos = pos_ref[0]
      pos_ref[0] = start_pos + total_bytes

      let mut bit_buf = 0UL
      let mut bit_cnt = 0
      let mut byte_idx = 0
      for _k = 0; _k < total_vals; _k = _k + 1 {
        while bit_cnt < bit_width && byte_idx < total_bytes {
          let b = encoded[start_pos + byte_idx].to_uint64()
          bit_buf = bit_buf | (b << bit_cnt)
          bit_cnt = bit_cnt + 8
          byte_idx = byte_idx + 1
        }
        let id = (bit_buf & mask).to_int()
        bit_buf = bit_buf >> bit_width
        bit_cnt = bit_cnt - bit_width
        if out.length() < expected_count {
          out.push(id)
        }
      }
    }
  }
  out
}

pub fn serialize_dict_page(entries : Array[Bytes]) -> Array[Byte] {
  let out : Array[Byte] = []
  write_uleb128(out, entries.length().reinterpret_as_uint())
  for i = 0; i < entries.length(); i = i + 1 {
    let e = entries[i]
    write_uleb128(out, e.length().reinterpret_as_uint())
    for j = 0; j < e.length(); j = j + 1 {
      out.push(e[j])
    }
  }
  out
}

pub fn deserialize_dict_page(buf : Array[Byte]) -> Array[Bytes] {
  let pos_ref = FixedArray::make(1, 0)
  let count = read_uleb128(buf, pos_ref).reinterpret_as_int()
  let out : Array[Bytes] = []
  for _i = 0; _i < count; _i = _i + 1 {
    let len = read_uleb128(buf, pos_ref).reinterpret_as_int()
    let arr = FixedArray::make(len, b'\x00')
    for j = 0; j < len; j = j + 1 {
      arr[j] = buf[pos_ref[0]]
      pos_ref[0] = pos_ref[0] + 1
    }
    out.push(Bytes::from_array(arr))
  }
  out
}
