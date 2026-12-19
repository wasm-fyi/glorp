// ============================================================================
// Deterministic Multi-Domain Corpora & Exported Benchmark Entrypoint
// ============================================================================

fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn gen_json_logs(records : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=records * 96)
  let rng : Ref[UInt64] = { val: 0x123456789abcdef0UL }
  let services = ["auth-gw", "kv-shard", "ingest-q", "planner"]
  let statuses = ["200", "200", "200", "204", "404", "503"]
  let regions = ["us-east", "us-west", "eu-central", "ap-south"]
  for i = 0; i < records; i = i + 1 {
    let r = splitmix(rng)
    let svc = services[(r & 3UL).to_int()]
    let st = statuses[((r >> 4) % 6UL).to_int()]
    let reg = regions[((r >> 8) & 3UL).to_int()]
    let lat = ((r >> 12) % 97UL).to_int() + 3
    buf.write_string_utf8("{\"ts\":170000")
    buf.write_string_utf8((i / 4).to_string())
    buf.write_string_utf8(",\"svc\":\"")
    buf.write_string_utf8(svc)
    buf.write_string_utf8("\",\"region\":\"")
    buf.write_string_utf8(reg)
    buf.write_string_utf8("\",\"status\":")
    buf.write_string_utf8(st)
    buf.write_string_utf8(",\"lat_ms\":")
    buf.write_string_utf8(lat.to_string())
    buf.write_string_utf8("}\n")
  }
  buf.to_bytes()
}

fn gen_dna_repeats(length : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=length)
  let rng : Ref[UInt64] = { val: 0xdeadbeefcafebabeUL }
  let motifs = ["ACGTACGT", "TTAGGGTTAGGG", "CCGGCCGG", "GATTACA"]
  let bases = [b'A', b'C', b'G', b'T']
  let mut written = 0
  while written < length {
    let r = splitmix(rng)
    if (r & 7UL) < 5UL {
      let m = motifs[((r >> 3) & 3UL).to_int()]
      buf.write_string_utf8(m)
      written = written + m.length()
    } else {
      buf.write_byte(bases[((r >> 6) & 3UL).to_int()])
      written = written + 1
    }
  }
  buf.to_bytes()
}

fn gen_ast_stream(count : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=count * 24)
  let rng : Ref[UInt64] = { val: 0x9e3779b97f4a7c15UL }
  let templates = [
    "(let (x (+ a b)) (* x c))",
    "(if (< idx len) (load mem idx) 0)",
    "(seq (push r0) (call fn_eval) (pop r0))",
    "(node Expr (op Add) (lhs x) (rhs y))",
  ]
  for i = 0; i < count; i = i + 1 {
    let r = splitmix(rng)
    buf.write_string_utf8(templates[(r & 3UL).to_int()])
    if (i & 3) == 0 {
      buf.write_string_utf8(";")
    }
  }
  buf.to_bytes()
}

fn gen_fibonacci_run(steps : Int) -> Bytes {
  let mut a = "ABA"
  let mut b = "AB"
  for _i = 0; _i < steps; _i = _i + 1 {
    let next = a + b
    b = a
    a = next
    if a.length() > 3500 {
      break
    }
  }
  let buf = @buffer.Buffer(capacity=a.length())
  buf.write_string_utf8(a)
  buf.to_bytes()
}

pub fn benchmark() -> UInt64 {
  let corpora : Array[Bytes] = [
    gen_json_logs(95),
    gen_dna_repeats(4500),
    gen_ast_stream(220),
    gen_fibonacci_run(16),
  ]

  let mut h = 14695981039346656037UL
  for i = 0; i < corpora.length(); i = i + 1 {
    let raw = corpora[i]
    let grammar = repair_compress(raw)
    let encoded = encode_grammar(grammar)
    let restored = decode_and_expand(encoded)

    // Verify lossless round-trip
    if restored.length() != raw.length() {
      return 0xBAD00000UL | i.to_uint64()
    }
    for j = 0; j < raw.length(); j = j + 1 {
      if restored[j] != raw[j] {
        return 0xBAD10000UL | j.to_uint64()
      }
    }

    h = fnv1a_u64(h, raw.length().to_uint64())
    h = fnv1a_u64(h, grammar.rules.length().to_uint64())
    h = fnv1a_u64(h, grammar.top.length().to_uint64())
    h = fnv1a_u64(h, grammar.replacements.to_uint64())
    h = fnv1a_u64(h, encoded.length().to_uint64())
    h = fnv1a_bytes(h, encoded)
  }
  h
}
