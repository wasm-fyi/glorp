///|
/// Recursive WasmGC EBML element tree encoder/decoder with unknown-size streaming,
/// Matroska SimpleBlock lacing (Xiph, Fixed, EBML), and CRC-32 validation.
pub enum EbmlValue {
  Master(Array[EbmlElement], Bool) // children, unknown_size
  UIntVal(UInt64)
  FloatVal(Double)
  Utf8Val(String)
  BinaryVal(Bytes)
}

///|
pub struct EbmlElement {
  id : UInt
  val : EbmlValue
}

///|
pub fn EbmlElement::master(id : UInt, children : Array[EbmlElement], unknown_size? : Bool = false) -> EbmlElement {
  { id, val: Master(children, unknown_size) }
}

///|
pub fn EbmlElement::uint(id : UInt, v : UInt64) -> EbmlElement {
  { id, val: UIntVal(v) }
}

///|
pub fn EbmlElement::float(id : UInt, v : Double) -> EbmlElement {
  { id, val: FloatVal(v) }
}

///|
pub fn EbmlElement::utf8(id : UInt, s : String) -> EbmlElement {
  { id, val: Utf8Val(s) }
}

///|
pub fn EbmlElement::bin(id : UInt, b : Bytes) -> EbmlElement {
  { id, val: BinaryVal(b) }
}

///|
pub fn encode_ebml_element(elem : EbmlElement, include_crc? : Bool = false) -> Bytes {
  let out = @buffer.Buffer(capacity=128)
  write_ebml_id(out, elem.id)
  match elem.val {
    Master(children, unknown_size) => {
      let body = @buffer.Buffer(capacity=128)
      for i = 0; i < children.length(); i = i + 1 {
        let ch_bytes = encode_ebml_element(children[i])
        body.write_bytesview(ch_bytes)
      }
      let payload = body.to_bytes()
      if include_crc && !unknown_size {
        let crc = ebml_crc32(payload, 0, payload.length())
        let crc_buf = @buffer.Buffer(capacity=8)
        write_ebml_id(crc_buf, ID_CRC32)
        write_vint_size(crc_buf, 4UL)
        crc_buf.write_byte((crc & 0xffU).to_byte())
        crc_buf.write_byte(((crc >> 8) & 0xffU).to_byte())
        crc_buf.write_byte(((crc >> 16) & 0xffU).to_byte())
        crc_buf.write_byte(((crc >> 24) & 0xffU).to_byte())
        let crc_bytes = crc_buf.to_bytes()
        write_vint_size(out, (crc_bytes.length() + payload.length()).to_uint64())
        out.write_bytesview(crc_bytes)
        out.write_bytesview(payload)
      } else if unknown_size {
        write_vint_size(out, EBML_UNKNOWN_SIZE)
        out.write_bytesview(payload)
      } else {
        write_vint_size(out, payload.length().to_uint64())
        out.write_bytesview(payload)
      }
    }
    UIntVal(v) => {
      let tmp = @buffer.Buffer(capacity=8)
      write_be_uint(tmp, v)
      let b = tmp.to_bytes()
      write_vint_size(out, b.length().to_uint64())
      out.write_bytesview(b)
    }
    FloatVal(d) => {
      write_vint_size(out, 8UL)
      write_be_float64(out, d)
    }
    Utf8Val(s) => {
      let b = ascii_bytes(s)
      write_vint_size(out, b.length().to_uint64())
      out.write_bytesview(b)
    }
    BinaryVal(b) => {
      write_vint_size(out, b.length().to_uint64())
      out.write_bytesview(b)
    }
  }
  out.to_bytes()
}

///|
pub fn decode_ebml_children(
  reg : EbmlSchemaRegistry,
  data : Bytes,
  pos_ref : Ref[Int],
  end_pos : Int,
  parent_id : UInt,
  unknown_size : Bool,
  crc_checks : Ref[Int],
) -> Array[EbmlElement]? {
  let children : Array[EbmlElement] = []
  while pos_ref.val < end_pos {
    let saved_pos = pos_ref.val
    let id = match read_ebml_id(data, pos_ref) {
      Some(v) => v
      None => return None
    }
    // In unknown-size streaming mode, any element that does not belong to `parent_id`
    // terminates this container without consuming the sibling/ancestor ID!
    if unknown_size && parent_id != 0U && !reg.is_child_of(id, parent_id) {
      pos_ref.val = saved_pos
      break
    }
    let sz = match read_vint_size(data, pos_ref) {
      Some(v) => v
      None => return None
    }
    let is_unk = sz == EBML_UNKNOWN_SIZE
    let kind = reg.kind_of(id)
    match kind {
      Master => {
        let sub_end = if is_unk { end_pos } else { pos_ref.val + sz.to_int() }
        if sub_end > end_pos {
          return None
        }
        let sub_children = match decode_ebml_children(reg, data, pos_ref, sub_end, id, is_unk, crc_checks) {
          Some(c) => c
          None => return None
        }
        // Verify CRC-32 element if present as first child of definite-size Master
        if !is_unk && sub_children.length() > 0 && sub_children[0].id == ID_CRC32 {
          match sub_children[0].val {
            BinaryVal(cb) => {
              if cb.length() == 4 {
                let stored = cb[0].to_int().reinterpret_as_uint() |
                  (cb[1].to_int().reinterpret_as_uint() << 8) |
                  (cb[2].to_int().reinterpret_as_uint() << 16) |
                  (cb[3].to_int().reinterpret_as_uint() << 24)
                // CRC-32 covers everything inside Master AFTER the 6-byte CRC-32 element
                let content_start = (sub_end - sz.to_int()) + 6
                let content_len = sub_end - content_start
                let actual = ebml_crc32(data, content_start, content_len)
                if actual != stored {
                  return None
                }
                crc_checks.val = crc_checks.val + 1
              }
            }
            _ => ()
          }
        }
        children.push(EbmlElement::master(id, sub_children, unknown_size=is_unk))
      }
      _ => {
        if is_unk {
          return None
        }
        let len = sz.to_int()
        let start = pos_ref.val
        if start + len > end_pos {
          return None
        }
        pos_ref.val = start + len
        let val = match kind {
          UInt => UIntVal(read_be_uint(data, start, len))
          Int => UIntVal(read_be_uint(data, start, len))
          Float => FloatVal(read_be_float64(data, start, len))
          Utf8 => Utf8Val(bytes_ascii(data[start:start + len].to_owned()))
          Binary => BinaryVal(data[start:start + len].to_owned())
          Master => BinaryVal(b"")
        }
        children.push({ id, val })
      }
    }
  }
  Some(children)
}

///|
/// Matroska SimpleBlock lacing encoder/decoder (0=none, 1=Xiph, 2=Fixed, 3=EBML signed delta).
pub fn encode_simple_block(
  track_num : Int,
  rel_ts : Int,
  keyframe : Bool,
  lacing_mode : Int,
  frames : Array[Bytes],
) -> Bytes {
  let buf = @buffer.Buffer(capacity=128)
  // Track number VINT (1..126)
  buf.write_byte((0x80 | (track_num & 0x7f)).to_byte())
  // Relative timestamp (2-byte BE int16)
  buf.write_byte(((rel_ts >> 8) & 0xff).to_byte())
  buf.write_byte((rel_ts & 0xff).to_byte())
  // Flags: bit7=keyframe, bits2..1=lacing_mode
  let kf_bit = if keyframe { 0x80 } else { 0x00 }
  let flags = kf_bit | ((lacing_mode & 3) << 1)
  buf.write_byte(flags.to_byte())

  if lacing_mode != 0 && frames.length() > 1 {
    buf.write_byte((frames.length() - 1).to_byte())
    if lacing_mode == 1 {
      // Xiph lacing: 255-run encoded lengths for first N-1 frames
      for i = 0; i < frames.length() - 1; i = i + 1 {
        let mut rem = frames[i].length()
        while rem >= 255 {
          buf.write_byte(b'\xff')
          rem = rem - 255
        }
        buf.write_byte(rem.to_byte())
      }
    } else if lacing_mode == 3 {
      // EBML lacing: first frame unsigned VINT, then signed delta VINTs
      let f0 = frames[0].length()
      write_vint_size(buf, f0.to_uint64())
      let mut prev = f0
      for i = 1; i < frames.length() - 1; i = i + 1 {
        let cur = frames[i].length()
        let delta = cur - prev
        prev = cur
        // 2-octet signed EBML delta VINT (bias = 2^13 - 1 = 8191)
        let biased = (delta + 8191) & 0x3fff
        buf.write_byte((0x40 | ((biased >> 8) & 0x3f)).to_byte())
        buf.write_byte((biased & 0xff).to_byte())
      }
    }
  }
  for i = 0; i < frames.length(); i = i + 1 {
    buf.write_bytesview(frames[i])
  }
  buf.to_bytes()
}

///|
pub fn decode_simple_block_frames(block : Bytes) -> (Int, Int, Bool, Array[Bytes])? {
  if block.length() < 4 {
    return None
  }
  let track = block[0].to_int() & 0x7f
  let raw_ts = (block[1].to_int() << 8) | block[2].to_int()
  let rel_ts = if (raw_ts & 0x8000) != 0 { raw_ts - 65536 } else { raw_ts }
  let flags = block[3].to_int()
  let keyframe = (flags & 0x80) != 0
  let lacing = (flags >> 1) & 3

  let pos_ref : Ref[Int] = { val: 4 }
  let out_frames : Array[Bytes] = []
  if lacing == 0 {
    out_frames.push(block[4:block.length()].to_owned())
    return Some((track, rel_ts, keyframe, out_frames))
  }
  if pos_ref.val >= block.length() {
    return None
  }
  let n_frames = block[pos_ref.val].to_int() + 1
  pos_ref.val = pos_ref.val + 1
  let sizes : Array[Int] = []

  if lacing == 1 {
    // Xiph
    let mut sum_sizes = 0
    for _i = 0; _i < n_frames - 1; _i = _i + 1 {
      let mut s = 0
      while pos_ref.val < block.length() {
        let b = block[pos_ref.val].to_int()
        pos_ref.val = pos_ref.val + 1
        s = s + b
        if b < 255 { break }
      }
      sizes.push(s)
      sum_sizes = sum_sizes + s
    }
    let last_sz = block.length() - pos_ref.val - sum_sizes
    if last_sz < 0 { return None }
    sizes.push(last_sz)
  } else if lacing == 2 {
    // Fixed-size
    let rem = block.length() - pos_ref.val
    if rem % n_frames != 0 { return None }
    let each = rem / n_frames
    for _i = 0; _i < n_frames; _i = _i + 1 {
      sizes.push(each)
    }
  } else {
    // EBML signed delta
    let first = match read_vint_size(block, pos_ref) {
      Some(v) => v.to_int()
      None => return None
    }
    sizes.push(first)
    let mut prev = first
    let mut sum_sizes = first
    for _i = 1; _i < n_frames - 1; _i = _i + 1 {
      if pos_ref.val + 2 > block.length() { return None }
      let b0 = block[pos_ref.val].to_int()
      let b1 = block[pos_ref.val + 1].to_int()
      pos_ref.val = pos_ref.val + 2
      let biased = ((b0 & 0x3f) << 8) | b1
      let delta = biased - 8191
      let cur = prev + delta
      prev = cur
      sizes.push(cur)
      sum_sizes = sum_sizes + cur
    }
    let last_sz = block.length() - pos_ref.val - sum_sizes
    if last_sz < 0 { return None }
    sizes.push(last_sz)
  }

  for i = 0; i < sizes.length(); i = i + 1 {
    let sz = sizes[i]
    if pos_ref.val + sz > block.length() { return None }
    out_frames.push(block[pos_ref.val:pos_ref.val + sz].to_owned())
    pos_ref.val = pos_ref.val + sz
  }
  Some((track, rel_ts, keyframe, out_frames))
}
