///| Pickle Protocol 5 Encoder with FRAME batching, MEMOIZE cycle handling, and NEXT_BUFFER routing
pub struct OobDescriptor {
  oob_off : Int
  oob_len : Int
  is_ro : Bool
}

pub struct PickleEncodeResult {
  wire : Bytes
  oob_queue : Array[OobDescriptor]
}

fn write_int64_min_twos_comp(buf : Buffer, v : Int64) -> Unit {
  if v == 0L {
    buf.write_byte(b'\x00')
    return
  }
  let bytes : Array[Byte] = []
  let mut cur = v
  while true {
    bytes.push((cur & 0xFFL).to_int().to_byte())
    let top = (cur & 0x80L) != 0L
    cur = cur >> 8
    if (cur == 0L && !top) || (cur == -1L && top) {
      break
    }
  }
  buf.write_byte(bytes.length().to_byte())
  for b in bytes {
    buf.write_byte(b)
  }
}

fn encode_obj(
  obj : PyObj,
  buf : Buffer,
  memo : Map[Int, Int],
  next_memo : Ref[Int],
  oob_queue : Array[OobDescriptor],
) -> Unit {
  match memo.get(obj.id) {
    Some(idx) => {
      if idx < 256 {
        buf.write_byte(op_binget)
        buf.write_byte(idx.to_byte())
      } else {
        buf.write_byte(op_long_binget)
        buf.write_int_le(idx)
      }
      return
    }
    None => ()
  }

  match obj.kind {
    KNone => buf.write_byte(op_none)
    KBool(b) => buf.write_byte(if b { op_newtrue } else { op_newfalse })
    KInt(v) =>
      if v >= 0L && v <= 255L {
        buf.write_byte(op_binint1)
        buf.write_byte(v.to_int().to_byte())
      } else if v >= 0L && v <= 65535L {
        buf.write_byte(op_binint2)
        buf.write_uint16_le(v.to_int().to_uint16())
      } else if v >= -2147483648L && v <= 2147483647L {
        buf.write_byte(op_binint)
        buf.write_int_le(v.to_int())
      } else {
        buf.write_byte(op_long1)
        write_int64_min_twos_comp(buf, v)
      }
    KFloat(d) => {
      buf.write_byte(op_binfloat)
      buf.write_uint64_be(d.reinterpret_as_uint64())
    }
    KStr(s) => {
      if s.length() < 256 {
        buf.write_byte(op_short_binunicode)
        buf.write_byte(s.length().to_byte())
      } else {
        buf.write_byte(op_binunicode8)
        buf.write_uint64_le(s.length().to_uint64())
      }
      buf.write_bytesview(s[:])
      let idx = next_memo.val
      next_memo.val = idx + 1
      memo[obj.id] = idx
      buf.write_byte(op_memoize)
    }
    KBytes(b) => {
      if b.length() < 256 {
        buf.write_byte(op_short_binbytes)
        buf.write_byte(b.length().to_byte())
      } else {
        buf.write_byte(op_binbytes8)
        buf.write_uint64_le(b.length().to_uint64())
      }
      buf.write_bytesview(b[:])
      let idx = next_memo.val
      next_memo.val = idx + 1
      memo[obj.id] = idx
      buf.write_byte(op_memoize)
    }
    KBuffer(bref) => {
      oob_queue.push({
        oob_off: bref.oob_off,
        oob_len: bref.oob_len,
        is_ro: bref.is_ro,
      })
      buf.write_byte(op_next_buffer)
      if bref.is_ro {
        buf.write_byte(op_readonly_buffer)
      }
      let idx = next_memo.val
      next_memo.val = idx + 1
      memo[obj.id] = idx
      buf.write_byte(op_memoize)
    }
    KTuple(items) => {
      if items.length() == 0 {
        buf.write_byte(op_empty_tuple)
      } else if items.length() == 1 {
        encode_obj(items[0], buf, memo, next_memo, oob_queue)
        buf.write_byte(op_tuple1)
      } else if items.length() == 2 {
        encode_obj(items[0], buf, memo, next_memo, oob_queue)
        encode_obj(items[1], buf, memo, next_memo, oob_queue)
        buf.write_byte(op_tuple2)
      } else if items.length() == 3 {
        encode_obj(items[0], buf, memo, next_memo, oob_queue)
        encode_obj(items[1], buf, memo, next_memo, oob_queue)
        encode_obj(items[2], buf, memo, next_memo, oob_queue)
        buf.write_byte(op_tuple3)
      } else {
        buf.write_byte(op_mark)
        for it in items {
          encode_obj(it, buf, memo, next_memo, oob_queue)
        }
        buf.write_byte(op_tuple)
      }
      let idx = next_memo.val
      next_memo.val = idx + 1
      memo[obj.id] = idx
      buf.write_byte(op_memoize)
    }
    KList(items) => {
      // Memoize BEFORE populating elements so self-referential list cycles emit BINGET!
      buf.write_byte(op_empty_list)
      let idx = next_memo.val
      next_memo.val = idx + 1
      memo[obj.id] = idx
      buf.write_byte(op_memoize)
      if items.length() > 0 {
        buf.write_byte(op_mark)
        for it in items {
          encode_obj(it, buf, memo, next_memo, oob_queue)
        }
        buf.write_byte(op_appends)
      }
    }
    KDict(entries) => {
      // Memoize BEFORE populating key/values so cyclic dicts resolve via BINGET!
      buf.write_byte(op_empty_dict)
      let idx = next_memo.val
      next_memo.val = idx + 1
      memo[obj.id] = idx
      buf.write_byte(op_memoize)
      if entries.length() > 0 {
        buf.write_byte(op_mark)
        for e in entries {
          encode_obj(e.0, buf, memo, next_memo, oob_queue)
          encode_obj(e.1, buf, memo, next_memo, oob_queue)
        }
        buf.write_byte(op_setitems)
      }
    }
  }
}

pub fn pickle_encode_proto5(root : PyObj) -> PickleEncodeResult {
  let body = Buffer(capacity=2048)
  let memo : Map[Int, Int] = Map::new()
  let next_memo : Ref[Int] = { val: 0 }
  let oob_queue : Array[OobDescriptor] = []

  encode_obj(root, body, memo, next_memo, oob_queue)
  body.write_byte(op_stop)

  let body_bytes = body.to_bytes()
  // Wrap in PROTO 5 + FRAME(len)
  let out = Buffer(capacity=11 + body_bytes.length())
  out.write_byte(op_proto)
  out.write_byte(b'\x05')
  out.write_byte(op_frame)
  out.write_uint64_le(body_bytes.length().to_uint64())
  out.write_bytesview(body_bytes[:])
  { wire: out.to_bytes(), oob_queue }
}
