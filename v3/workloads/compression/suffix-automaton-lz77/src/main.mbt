// ============================================================================
// Benchmark Suite: Online Suffix Automaton Exact-Factor LZ77 Compressor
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

fn fnv1a_bytes(h_in : UInt64, data : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < data.length(); i = i + 1 {
    h = (h ^ data[i].to_int().to_uint64()) * 1099511628211UL
  }
  h
}

fn gen_tar_source_corpus(blocks : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=blocks * 96)
  let rng : Ref[UInt64] = { val: 0x0badc0de12345678UL }
  let snippets = [
    "function parseNode(ctx, tok) { if (tok.kind === 0) return null; return ctx.emit(tok); }\n",
    "export const VERSION = \"3.0\"; export const FEATURES = [\"gc\", \"tail-call\"];\n",
    "for (let idx = 0; idx < items.length; idx += 1) { sum += items[idx].weight; }\n",
    "return { ok: true, checksum: hash64(buffer, offset, length), compressed: true };\n",
  ]
  for i = 0; i < blocks; i = i + 1 {
    let r = splitmix(rng)
    buf.write_string_utf8(snippets[(r & 3UL).to_int()])
    if (i & 7) == 0 {
      buf.write_string_utf8("// block ")
      buf.write_string_utf8((i >> 3).to_string())
      buf.write_string_utf8("\n")
    }
  }
  buf.to_bytes()
}

fn gen_structured_binary(length : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=length)
  let rng : Ref[UInt64] = { val: 0x9e3779b97f4a7c15UL }
  let mut written = 0
  while written < length {
    let r = splitmix(rng)
    let mode = (r & 3UL).to_int()
    if mode == 0 {
      // Zero/constant run (tests overlap RLE)
      let len = 8 + ((r >> 4) & 15UL).to_int()
      let val = ((r >> 10) & 3UL).to_byte()
      for _k = 0; _k < len; _k = _k + 1 {
        buf.write_byte(val)
      }
      written = written + len
    } else if mode == 1 {
      // 4-byte periodic pattern
      let p0 = ((r >> 8) & 255UL).to_byte()
      let p1 = ((r >> 16) & 255UL).to_byte()
      for _k = 0; _k < 6; _k = _k + 1 {
        buf.write_byte(p0)
        buf.write_byte(p1)
      }
      written = written + 12
    } else {
      // Structured record header
      buf.write_byte(b'\xaa')
      buf.write_byte(b'\x55')
      buf.write_byte(((r >> 24) & 7UL).to_byte())
      buf.write_byte(((r >> 28) & 15UL).to_byte())
      written = written + 4
    }
  }
  buf.to_bytes()
}

fn verify_corpus(raw : Bytes, lazy_mode : Bool, h_in : UInt64) -> UInt64 {
  let stats = sam_lz77_parse(raw, lazy_mode)
  let n = raw.length()

  // SAM fundamental size bounds: |V| <= 2n - 1 (for n >= 2), |E| <= 3n - 4
  if n >= 2 && (stats.sam_states > 2 * n || stats.sam_edges > 3 * n) {
    return 0xBAD00001UL
  }

  let encoded = encode_lz77(stats.tokens)
  let decoded = decode_lz77(encoded)
  if decoded.length() != n {
    return 0xBAD00002UL
  }
  for i = 0; i < n; i = i + 1 {
    if decoded[i] != raw[i] {
      return 0xBAD00003UL | i.to_uint64()
    }
  }

  let mut h = h_in
  h = fnv1a_u64(h, stats.sam_states.to_uint64())
  h = fnv1a_u64(h, stats.sam_edges.to_uint64())
  h = fnv1a_u64(h, stats.sam_clones.to_uint64())
  h = fnv1a_u64(h, stats.matches.to_uint64())
  h = fnv1a_u64(h, stats.literals.to_uint64())
  h = fnv1a_u64(h, stats.max_match_len.to_uint64())
  h = fnv1a_u64(h, encoded.length().to_uint64())
  fnv1a_bytes(h, encoded)
}

pub fn benchmark() -> UInt64 {
  let c1 = gen_tar_source_corpus(55)
  let c2 = gen_structured_binary(3200)

  let mut h = 14695981039346656037UL
  h = verify_corpus(c1, false, h)
  h = verify_corpus(c1, true, h)
  h = verify_corpus(c2, false, h)
  h = verify_corpus(c2, true, h)
  h
}
