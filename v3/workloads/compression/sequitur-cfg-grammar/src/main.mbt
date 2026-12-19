// ============================================================================
// Benchmark Suite: Sequitur Online CFG Grammar Compressor on WasmGC
// ============================================================================

fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn gen_nested_xml(items : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=items * 64)
  let rng : Ref[UInt64] = { val: 0x0123456789abcdefUL }
  let tags = ["span", "item", "node", "leaf"]
  for i = 0; i < items; i = i + 1 {
    let r = splitmix(rng)
    let t = tags[(r & 3UL).to_int()]
    buf.write_string_utf8("<")
    buf.write_string_utf8(t)
    buf.write_string_utf8(" id=\"")
    buf.write_string_utf8((i & 15).to_string())
    buf.write_string_utf8("\"><v>")
    buf.write_string_utf8((((r >> 4) & 7UL) + 10UL).to_string())
    buf.write_string_utf8("</v></")
    buf.write_string_utf8(t)
    buf.write_string_utf8(">")
  }
  buf.to_bytes()
}

fn gen_bytecode_trace(steps : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=steps * 12)
  let rng : Ref[UInt64] = { val: 0xcafebabe12345678UL }
  let blocks : Array[Bytes] = [
    b"\x10\x01\x10\x02\x20\x01\x30",
    b"\x10\x04\x41\x00\x21\x02\x30",
    b"\x50\x01\x51\x02\x52\x03\x30",
    b"\x10\x01\x10\x01\x20\x00\x30",
  ]
  for _i = 0; _i < steps; _i = _i + 1 {
    let r = splitmix(rng)
    buf.write_bytesview(blocks[(r & 3UL).to_int()][:])
  }
  buf.to_bytes()
}

fn gen_repetitive_runs() -> Bytes {
  let buf = @buffer.Buffer(capacity=2048)
  for k = 0; k < 60; k = k + 1 {
    for _j = 0; _j < 8; _j = _j + 1 {
      buf.write_byte(b'A')
    }
    buf.write_string_utf8("BCBCBC")
    if (k & 3) == 0 {
      buf.write_string_utf8("XYZXYZ")
    }
  }
  buf.to_bytes()
}

pub fn benchmark() -> UInt64 {
  let corpora : Array[Bytes] = [
    gen_nested_xml(90),
    gen_bytecode_trace(420),
    gen_repetitive_runs(),
  ]

  let mut h = 14695981039346656037UL
  for i = 0; i < corpora.length(); i = i + 1 {
    let raw = corpora[i]
    let seq = Sequitur::new()
    for j = 0; j < raw.length(); j = j + 1 {
      seq.append_byte(raw[j].to_int())
    }

    if !seq.verify_invariants() {
      return 0xBAD00000UL | i.to_uint64()
    }

    let restored = seq.expand_to_bytes()
    if restored.length() != raw.length() {
      return 0xBAD10000UL | i.to_uint64()
    }
    for j = 0; j < raw.length(); j = j + 1 {
      if restored[j] != raw[j] {
        return 0xBAD20000UL | j.to_uint64()
      }
    }

    let mut live_rules = 0
    let mut total_syms = 0
    for r = 0; r < seq.rules.length(); r = r + 1 {
      let rule = seq.rules[r]
      if rule.alive {
        live_rules = live_rules + 1
        let g = rule.guard_node.unwrap()
        let mut cur = g.next.unwrap()
        while !cur.is_guard {
          total_syms = total_syms + 1
          h = fnv1a_u64(h, cur.sym_code().to_uint64())
          cur = cur.next.unwrap()
        }
      }
    }
    h = fnv1a_u64(h, live_rules.to_uint64())
    h = fnv1a_u64(h, total_syms.to_uint64())
    h = fnv1a_u64(h, seq.rules_created.to_uint64())
    h = fnv1a_u64(h, seq.rules_expanded.to_uint64())
  }
  h
}
