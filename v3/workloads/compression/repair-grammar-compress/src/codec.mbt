// ============================================================================
// Re-Pair Grammar Serialization, Iterative Expansion & Lossless Verification
// ============================================================================

fn write_uleb(buf : @buffer.Buffer, val : Int) -> Unit {
  let mut v = val.reinterpret_as_uint()
  while true {
    let byte = (v & 0x7fU).to_byte()
    v = v >> 7
    if v == 0U {
      buf.write_byte(byte)
      break
    } else {
      buf.write_byte((byte.to_int() | 0x80).to_byte())
    }
  }
}

fn read_uleb(data : Bytes, pos : Int) -> (Int, Int) {
  let mut res = 0U
  let mut shift = 0
  let mut idx = pos
  while idx < data.length() {
    let b = data[idx].to_int()
    idx = idx + 1
    res = res | ((b & 0x7f).reinterpret_as_uint() << shift)
    if (b & 0x80) == 0 {
      break
    }
    shift = shift + 7
  }
  (res.reinterpret_as_int(), idx)
}

fn encode_grammar(g : RepairGrammar) -> Bytes {
  let buf = @buffer.Buffer(capacity=g.rules.length() * 4 + g.top.length() * 2 + 16)
  // Magic header "RP30"
  buf.write_byte(b'R')
  buf.write_byte(b'P')
  buf.write_byte(b'3')
  buf.write_byte(b'0')
  write_uleb(buf, g.rules.length())
  write_uleb(buf, g.top.length())
  for i = 0; i < g.rules.length(); i = i + 1 {
    let r = g.rules[i]
    write_uleb(buf, r.left)
    write_uleb(buf, r.right)
  }
  for i = 0; i < g.top.length(); i = i + 1 {
    write_uleb(buf, g.top[i])
  }
  buf.to_bytes()
}

fn decode_and_expand(encoded : Bytes) -> Bytes {
  if encoded.length() < 4 || encoded[0] != b'R' || encoded[1] != b'P' {
    return b""
  }
  let (num_rules, p1) = read_uleb(encoded, 4)
  let (top_len, p2) = read_uleb(encoded, p1)
  let mut pos = p2
  let rules : Array[Rule] = Array::make(num_rules, { left: 0, right: 0 })
  for i = 0; i < num_rules; i = i + 1 {
    let (l, q1) = read_uleb(encoded, pos)
    let (r, q2) = read_uleb(encoded, q1)
    rules[i] = { left: l, right: r }
    pos = q2
  }
  let top : Array[Int] = Array::make(top_len, 0)
  for i = 0; i < top_len; i = i + 1 {
    let (s, q) = read_uleb(encoded, pos)
    top[i] = s
    pos = q
  }

  // Iterative stack expansion
  let out = @buffer.Buffer(capacity=top_len * 4)
  let stack : Array[Int] = []
  for i = top.length() - 1; i >= 0; i = i - 1 {
    stack.push(top[i])
  }
  while stack.length() > 0 {
    let sym = stack.pop().unwrap()
    if sym < 256 {
      out.write_byte(sym.to_byte())
    } else {
      let r = rules[sym - 256]
      stack.push(r.right)
      stack.push(r.left)
    }
  }
  out.to_bytes()
}

fn fnv1a_bytes(h_in : UInt64, data : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < data.length(); i = i + 1 {
    h = h ^ data[i].to_int().to_uint64()
    h = h * 1099511628211UL
  }
  h
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}
