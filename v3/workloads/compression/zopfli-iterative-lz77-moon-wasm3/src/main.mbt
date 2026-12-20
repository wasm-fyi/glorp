fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn xorshift32(state : UInt) -> UInt {
  let mut x = state
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  x
}

fn write_ascii(dst : FixedArray[Int], pos : Int, s : String) -> Int {
  let mut p = pos
  for i = 0; i < s.length(); i = i + 1 {
    dst[p] = s.code_unit_at(i).to_int() & 0xFF
    p = p + 1
  }
  p
}

fn synthesize_corpus(regime : Int, dst : FixedArray[Int], n : Int) -> Unit {
  let mut rng = 0x736F6D65U ^ (regime.reinterpret_as_uint() * 0x9E3779B9U)
  let mut pos = 0

  if regime == 0 {
    // Structured JSON telemetry records with repeating keys and varying numeric values
    let keys = [
      "{\"node\":\"worker-0", "\",\"cpu\":", ",\"mem_mb\":", ",\"status\":\"ok\",\"lat_us\":",
      ",\"region\":\"us-west-2\"}\n",
    ]
    let mut seq = 0
    while pos < n - 128 {
      rng = xorshift32(rng)
      pos = write_ascii(dst, pos, keys[0])
      dst[pos] = 48 + (seq & 7)
      pos = pos + 1
      pos = write_ascii(dst, pos, keys[1])
      dst[pos] = 48 + ((rng & 7U).reinterpret_as_int())
      dst[pos + 1] = 48 + (((rng >> 4) & 7U).reinterpret_as_int())
      pos = pos + 2
      pos = write_ascii(dst, pos, keys[2])
      dst[pos] = 49 + ((rng >> 8) & 3U).reinterpret_as_int()
      dst[pos + 1] = 48 + ((rng >> 10) & 7U).reinterpret_as_int()
      dst[pos + 2] = 48
      pos = pos + 3
      pos = write_ascii(dst, pos, keys[3])
      dst[pos] = 48 + ((rng >> 14) & 7U).reinterpret_as_int()
      dst[pos + 1] = 48 + ((rng >> 18) & 7U).reinterpret_as_int()
      pos = pos + 2
      pos = write_ascii(dst, pos, keys[4])
      seq = seq + 1
    }
    while pos < n {
      dst[pos] = 10
      pos = pos + 1
    }
  } else if regime == 1 {
    // Bytecode / IR stream with overlapping structural templates & local offsets
    while pos < n {
      rng = xorshift32(rng)
      let op = (rng & 7U).reinterpret_as_int()
      if op < 3 && pos + 8 <= n {
        dst[pos] = 0x20
        dst[pos + 1] = 0x41
        dst[pos + 2] = ((rng >> 8) & 3U).reinterpret_as_int()
        dst[pos + 3] = 0x6A
        dst[pos + 4] = 0x20
        dst[pos + 5] = 0x41
        dst[pos + 6] = 0x01
        dst[pos + 7] = 0x6B
        pos = pos + 8
      } else if op < 6 && pos + 4 <= n {
        dst[pos] = 0x10
        dst[pos + 1] = ((rng >> 12) & 15U).reinterpret_as_int()
        dst[pos + 2] = 0x0B
        dst[pos + 3] = 0x00
        pos = pos + 4
      } else {
        dst[pos] = ((rng >> 16) & 63U).reinterpret_as_int()
        pos = pos + 1
      }
    }
  } else {
    // Mixed binary protocol frames with RLE zero padding & repeated headers
    while pos < n {
      rng = xorshift32(rng)
      let kind = (rng & 3U).reinterpret_as_int()
      if kind == 0 && pos + 16 <= n {
        for k = 0; k < 16; k = k + 1 {
          dst[pos + k] = 0
        }
        pos = pos + 16
      } else if kind == 1 && pos + 12 <= n {
        dst[pos] = 0xAA
        dst[pos + 1] = 0x55
        dst[pos + 2] = 0x01
        dst[pos + 3] = 0x08
        for k = 4; k < 12; k = k + 1 {
          dst[pos + k] = 65 + (k & 3)
        }
        pos = pos + 12
      } else {
        dst[pos] = ((rng >> 8) & 127U).reinterpret_as_int()
        pos = pos + 1
      }
    }
  }
}

fn verify_kat() -> Bool {
  let msg = "ABRACADABRA_ABRACADABRA_ZOPFLI_TEST_ABRACADABRA!"
  let n = msg.length()
  let src = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    src[i] = msg.code_unit_at(i).to_int() & 0xFF
  }
  let comp = FixedArray::make(n * 2 + 128, 0)
  let (c_bytes, c_bits, _sig) = zopfli_compress_block(src, n, 4, comp)
  if c_bytes <= 0 || c_bits <= 0 {
    return false
  }
  let dec = FixedArray::make(n + 16, 0)
  let (dec_len, ok) = inflate_dynamic_block(comp, c_bytes, dec)
  if !ok || dec_len != n {
    return false
  }
  for i = 0; i < n; i = i + 1 {
    if dec[i] != src[i] {
      return false
    }
  }
  true
}

pub fn benchmark() -> UInt {
  if !verify_kat() {
    return 0xDEAD0001U
  }

  let block_len = 2048
  let src = FixedArray::make(block_len, 0)
  let comp = FixedArray::make(block_len * 2 + 256, 0)
  let dec = FixedArray::make(block_len + 64, 0)

  let mut hash = 2166136261U

  for regime = 0; regime < 3; regime = regime + 1 {
    synthesize_corpus(regime, src, block_len)
    let (c_bytes, c_bits, cost_sig) = zopfli_compress_block(src, block_len, 5, comp)
    if c_bytes <= 0 || c_bytes >= block_len {
      return 0xDEAD0010U + regime.reinterpret_as_uint()
    }

    let (dec_len, ok) = inflate_dynamic_block(comp, c_bytes, dec)
    if !ok || dec_len != block_len {
      return 0xDEAD0020U + regime.reinterpret_as_uint()
    }

    for i = 0; i < block_len; i = i + 1 {
      if dec[i] != src[i] {
        return 0xDEAD0030U + regime.reinterpret_as_uint()
      }
    }

    hash = fnv1a_u32(hash, c_bytes.reinterpret_as_uint())
    hash = fnv1a_u32(hash, c_bits.reinterpret_as_uint())
    hash = fnv1a_u32(hash, cost_sig.reinterpret_as_uint())
    for i = 0; i < c_bytes; i = i + 5 {
      hash = fnv1a_u32(hash, comp[i].reinterpret_as_uint())
    }
  }

  hash
}
