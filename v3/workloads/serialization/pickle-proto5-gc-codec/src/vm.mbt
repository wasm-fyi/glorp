///| Pickle Protocol 5 Stack & FRAME VM reconstructing cyclic WasmGC object graphs
pub fn pickle_decode_proto5(
  wire : Bytes,
  oob_queue : Array[OobDescriptor],
) -> PyObj? {
  let len = wire.length()
  let mut pos = 0
  let stack : Array[PyObj] = []
  let metastack : Array[Array[PyObj]] = []
  let memo : Map[Int, PyObj] = Map::new()
  let mut cur_stack = stack
  let mut next_id = 10000
  let mut oob_idx = 0
  let mut frame_end = len

  fn alloc_id() -> Int {
    let id = next_id
    next_id = next_id + 1
    id
  }

  fn read_u16_le(p : Int) -> Int {
    wire[p].to_int() | (wire[p + 1].to_int() << 8)
  }

  fn read_i32_le(p : Int) -> Int {
    wire[p].to_int() |
    (wire[p + 1].to_int() << 8) |
    (wire[p + 2].to_int() << 16) |
    (wire[p + 3].to_int() << 24)
  }

  fn read_u64_le(p : Int) -> UInt64 {
    let mut v = 0UL
    for i = 0; i < 8; i = i + 1 {
      v = v | (wire[p + i].to_uint64() << (i * 8))
    }
    v
  }

  fn read_u64_be(p : Int) -> UInt64 {
    let mut v = 0UL
    for i = 0; i < 8; i = i + 1 {
      v = (v << 8) | wire[p + i].to_uint64()
    }
    v
  }

  while pos < len {
    let op = wire[pos]
    pos = pos + 1
    if op == op_proto {
      if pos >= len || wire[pos] != b'\x05' {
        return None
      }
      pos = pos + 1
    } else if op == op_frame {
      if pos + 8 > len {
        return None
      }
      let flen = read_u64_le(pos).to_int()
      pos = pos + 8
      if pos + flen > len {
        return None
      }
      frame_end = pos + flen
    } else if op == op_stop {
      ignore(frame_end)
      if cur_stack.length() != 1 {
        return None
      }
      return Some(cur_stack[0])
    } else if op == op_none {
      cur_stack.push(mk_obj(alloc_id(), KNone))
    } else if op == op_newtrue {
      cur_stack.push(mk_obj(alloc_id(), KBool(true)))
    } else if op == op_newfalse {
      cur_stack.push(mk_obj(alloc_id(), KBool(false)))
    } else if op == op_binint1 {
      if pos >= len { return None }
      cur_stack.push(mk_obj(alloc_id(), KInt(wire[pos].to_int64())))
      pos = pos + 1
    } else if op == op_binint2 {
      if pos + 2 > len { return None }
      cur_stack.push(mk_obj(alloc_id(), KInt(read_u16_le(pos).to_int64())))
      pos = pos + 2
    } else if op == op_binint {
      if pos + 4 > len { return None }
      cur_stack.push(mk_obj(alloc_id(), KInt(read_i32_le(pos).to_int64())))
      pos = pos + 4
    } else if op == op_long1 {
      if pos >= len { return None }
      let n = wire[pos].to_int()
      pos = pos + 1
      if pos + n > len || n > 8 { return None }
      let mut v = 0L
      for i = 0; i < n; i = i + 1 {
        v = v | (wire[pos + i].to_int64() << (i * 8))
      }
      if n > 0 && (wire[pos + n - 1].to_int() & 0x80) != 0 && n < 8 {
        v = v | (-1L << (n * 8))
      }
      pos = pos + n
      cur_stack.push(mk_obj(alloc_id(), KInt(v)))
    } else if op == op_binfloat {
      if pos + 8 > len { return None }
      let bits = read_u64_be(pos)
      pos = pos + 8
      cur_stack.push(mk_obj(alloc_id(), KFloat(bits.reinterpret_as_double())))
    } else if op == op_short_binunicode {
      if pos >= len { return None }
      let n = wire[pos].to_int()
      pos = pos + 1
      if pos + n > len { return None }
      let s = wire[pos:pos + n].to_owned()
      pos = pos + n
      cur_stack.push(mk_obj(alloc_id(), KStr(s)))
    } else if op == op_binunicode8 {
      if pos + 8 > len { return None }
      let n = read_u64_le(pos).to_int()
      pos = pos + 8
      if pos + n > len { return None }
      let s = wire[pos:pos + n].to_owned()
      pos = pos + n
      cur_stack.push(mk_obj(alloc_id(), KStr(s)))
    } else if op == op_short_binbytes {
      if pos >= len { return None }
      let n = wire[pos].to_int()
      pos = pos + 1
      if pos + n > len { return None }
      let b = wire[pos:pos + n].to_owned()
      pos = pos + n
      cur_stack.push(mk_obj(alloc_id(), KBytes(b)))
    } else if op == op_binbytes8 {
      if pos + 8 > len { return None }
      let n = read_u64_le(pos).to_int()
      pos = pos + 8
      if pos + n > len { return None }
      let b = wire[pos:pos + n].to_owned()
      pos = pos + n
      cur_stack.push(mk_obj(alloc_id(), KBytes(b)))
    } else if op == op_next_buffer {
      if oob_idx >= oob_queue.length() { return None }
      let desc = oob_queue[oob_idx]
      oob_idx = oob_idx + 1
      cur_stack.push(
        mk_obj(
          alloc_id(),
          KBuffer({
            oob_off: desc.oob_off,
            oob_len: desc.oob_len,
            is_ro: false,
            tag: oob_idx,
          }),
        ),
      )
    } else if op == op_readonly_buffer {
      if cur_stack.length() == 0 { return None }
      let top = cur_stack[cur_stack.length() - 1]
      match top.kind {
        KBuffer(bref) =>
          top.kind = KBuffer({
            oob_off: bref.oob_off,
            oob_len: bref.oob_len,
            is_ro: true,
            tag: bref.tag,
          })
        _ => return None
      }
    } else if op == op_mark {
      metastack.push(cur_stack)
      cur_stack = []
    } else if op == op_empty_tuple {
      cur_stack.push(mk_obj(alloc_id(), KTuple([])))
    } else if op == op_tuple1 {
      match cur_stack.pop() {
        Some(a) => cur_stack.push(mk_obj(alloc_id(), KTuple([a])))
        None => return None
      }
    } else if op == op_tuple2 {
      match (cur_stack.pop(), cur_stack.pop()) {
        (Some(b), Some(a)) => cur_stack.push(mk_obj(alloc_id(), KTuple([a, b])))
        _ => return None
      }
    } else if op == op_tuple3 {
      match (cur_stack.pop(), cur_stack.pop(), cur_stack.pop()) {
        (Some(c), Some(b), Some(a)) =>
          cur_stack.push(mk_obj(alloc_id(), KTuple([a, b, c])))
        _ => return None
      }
    } else if op == op_tuple {
      match metastack.pop() {
        Some(prev) => {
          let items = cur_stack
          cur_stack = prev
          cur_stack.push(mk_obj(alloc_id(), KTuple(items)))
        }
        None => return None
      }
    } else if op == op_empty_list {
      cur_stack.push(mk_obj(alloc_id(), KList([])))
    } else if op == op_append {
      match (cur_stack.pop(), cur_stack.last()) {
        (Some(v), Some(lst)) =>
          match lst.kind {
            KList(arr) => arr.push(v)
            _ => return None
          }
        _ => return None
      }
    } else if op == op_appends {
      match metastack.pop() {
        Some(prev) => {
          let items = cur_stack
          cur_stack = prev
          match cur_stack.last() {
            Some(lst) =>
              match lst.kind {
                KList(arr) =>
                  for it in items {
                    arr.push(it)
                  }
                _ => return None
              }
            None => return None
          }
        }
        None => return None
      }
    } else if op == op_empty_dict {
      cur_stack.push(mk_obj(alloc_id(), KDict([])))
    } else if op == op_setitem {
      match (cur_stack.pop(), cur_stack.pop(), cur_stack.last()) {
        (Some(v), Some(k), Some(d)) =>
          match d.kind {
            KDict(arr) => arr.push((k, v))
            _ => return None
          }
        _ => return None
      }
    } else if op == op_setitems {
      match metastack.pop() {
        Some(prev) => {
          let items = cur_stack
          cur_stack = prev
          if (items.length() & 1) != 0 { return None }
          match cur_stack.last() {
            Some(d) =>
              match d.kind {
                KDict(arr) => {
                  let mut i = 0
                  while i + 1 < items.length() {
                    arr.push((items[i], items[i + 1]))
                    i = i + 2
                  }
                }
                _ => return None
              }
            None => return None
          }
        }
        None => return None
      }
    } else if op == op_memoize {
      match cur_stack.last() {
        Some(top) => {
          let idx = memo.length()
          memo[idx] = top
        }
        None => return None
      }
    } else if op == op_binget {
      if pos >= len { return None }
      let idx = wire[pos].to_int()
      pos = pos + 1
      match memo.get(idx) {
        Some(obj) => cur_stack.push(obj)
        None => return None
      }
    } else if op == op_long_binget {
      if pos + 4 > len { return None }
      let idx = read_i32_le(pos)
      pos = pos + 4
      match memo.get(idx) {
        Some(obj) => cur_stack.push(obj)
        None => return None
      }
    } else {
      return None
    }
  }
  None
}
