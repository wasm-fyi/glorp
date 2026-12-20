// Exported Benchmark Entrypoint: KZIP Optimal Deflate Huffman Block-Splitting DP

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv_u32(h : UInt, v : UInt) -> UInt {
  (h ^ v) * 16777619U
}

fn push_ascii(out : Array[Int], s : String) -> Unit {
  for i = 0; i < s.length(); i = i + 1 {
    out.push(s[i].to_int())
  }
}

/// Synthesize a multi-regime payload with distinct statistical phases (JSON -> binary telemetry -> DNA -> HTML)
fn build_multi_regime_corpus(seed : UInt64) -> Array[Int] {
  let rng : Ref[UInt64] = { val: seed }
  let out : Array[Int] = Array(capacity=6000)

  // Regime 1: Structured JSON telemetry (~1500 bytes)
  for i = 0; i < 28; i = i + 1 {
    let r = splitmix64(rng)
    let id = (r & 255UL).to_int()
    push_ascii(out, "{\"host\":\"edge-\{i % 7}\",\"cpu\":\{id % 100},\"ok\":true}\n")
  }

  // Regime 2: Dense binary 8-bit quantized delta telemetry (~1400 bytes)
  for _i = 0; _i < 1400; _i = _i + 1 {
    let r = splitmix64(rng)
    let v = (128 + ((r & 31UL).to_int() - 16)) & 255
    out.push(v)
  }

  // Regime 3: Repetitive DNA FASTA (~1400 bytes, 4-char alphabet)
  let bases : Array[Int] = [65, 67, 71, 84]
  for i = 0; i < 1400; i = i + 1 {
    let r = splitmix64(rng)
    if (i & 15) == 0 {
      out.push(10) // '\n'
    } else {
      out.push(bases[(r & 3UL).to_int()])
    }
  }

  // Regime 4: Markup / CSS-like key-value pairs (~1400 bytes)
  for i = 0; i < 36; i = i + 1 {
    let r = splitmix64(rng)
    let px = (r & 63UL).to_int()
    push_ascii(out, "<div class=\"row-\{i % 4}\" style=\"pad:\{px}px\">ok</div>\n")
  }
  out
}

pub fn benchmark() -> UInt {
  let mut h = 2166136261U

  for run = 0; run < 2; run = run + 1 {
    let seed = 0x7A1D_2026_0000_0001UL + run.to_uint64() * 0x12345UL
    let data = build_multi_regime_corpus(seed)
    let tokens = lz77_tokenize(data)

    // Solve optimal DP block splitting (granularity = 48 tokens -> ~30-50 segments)
    let plan = solve_optimal_splits(tokens, 48)
    if plan.total_bits > plan.single_block_bits {
      return 0xDEAD0001U
    }

    // Encode optimal split blocks into RFC 1951 Deflate bitstream
    let compressed = deflate_encode_split_blocks(tokens, plan.cuts)

    // Independent RFC 1951 Inflate decode & bit-exact verification
    let decoded = inflate_decode(compressed)
    if decoded.length() != data.length() {
      return 0xDEAD0002U
    }
    for i = 0; i < data.length(); i = i + 1 {
      if decoded[i] != data[i] {
        return 0xDEAD0003U ^ i.reinterpret_as_uint()
      }
    }

    h = fnv_u32(h, plan.cuts.length().reinterpret_as_uint())
    h = fnv_u32(h, plan.total_bits.reinterpret_as_uint())
    h = fnv_u32(h, plan.single_block_bits.reinterpret_as_uint())
    h = fnv_u32(h, compressed.length().reinterpret_as_uint())
    for i = 0; i < compressed.length(); i = i + 1 {
      h = fnv_u32(h, compressed[i].reinterpret_as_uint())
    }
  }
  h
}
