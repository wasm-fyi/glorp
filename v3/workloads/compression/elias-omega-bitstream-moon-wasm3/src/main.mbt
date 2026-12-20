fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

pub fn benchmark() -> UInt64 {
  let pos_inputs : Array[UInt64] = []

  // 1. Small canonical integers 1..64
  for i = 1; i <= 64; i = i + 1 {
    pos_inputs.push(i.to_uint64())
  }

  // 2. Powers of 2 boundaries up to 2^58
  for k = 2; k <= 58; k = k + 1 {
    let p = 1UL << k
    pos_inputs.push(p - 1UL)
    pos_inputs.push(p)
    pos_inputs.push(p + 1UL)
  }

  // 3. Fibonacci sequence up to F_78
  let mut fa = 1UL
  let mut fb = 1UL
  for _f = 0; _f < 76; _f = _f + 1 {
    let fc = fa + fb
    pos_inputs.push(fc)
    fa = fb
    fb = fc
  }

  // 4. Skewed Zipfian positive stream (1024 entries)
  let mut rng = 0x7369676E65787431UL
  for _i = 0; _i < 1024; _i = _i + 1 {
    rng = xorshift64(rng)
    let bucket = (rng & 7UL).to_int()
    let val = if bucket == 0 {
      1UL + (rng >> 8) % 0xFFFFFFFFUL
    } else if bucket <= 2 {
      1UL + ((rng >> 12) & 0xFFFFUL)
    } else {
      1UL + ((rng >> 16) & 0x3FUL)
    }
    pos_inputs.push(val)
  }

  let writer = OmegaWriter::new()
  for i = 0; i < pos_inputs.length(); i = i + 1 {
    writer.write_omega(pos_inputs[i])
  }
  let (bytes, total_bits) = writer.finish()

  let reader = OmegaReader::new(bytes)
  let mut hash = 14695981039346656037UL
  hash = fnv1a_u64(hash, total_bits.to_uint64())
  hash = fnv1a_u64(hash, bytes.length().to_uint64())

  let mut read_bits = 0
  for i = 0; i < pos_inputs.length(); i = i + 1 {
    let (decoded, consumed) = reader.read_omega()
    read_bits = read_bits + consumed
    if decoded != pos_inputs[i] {
      return 0xDEAD0000UL | i.to_uint64()
    }
    hash = fnv1a_u64(hash, decoded)
    hash = fnv1a_u64(hash, consumed.to_uint64())
  }
  if read_bits != total_bits {
    return 0xDEAD9999UL
  }

  // 5. Signed delta stream via sign-extended 20-bit chunks + ZigZag + Elias Omega
  let signed_deltas : Array[Int64] = []
  let s_writer = OmegaWriter::new()
  for i = 0; i < 512; i = i + 1 {
    rng = xorshift64(rng)
    let raw20 = (rng >> 4) & 0xFFFFFUL
    let d = sign_extend_i64(raw20, if (i & 3) == 0 { 20 } else { 9 })
    signed_deltas.push(d)
    s_writer.write_omega(zigzag_pos_encode(d))
  }
  let (s_bytes, s_bits) = s_writer.finish()
  let s_reader = OmegaReader::new(s_bytes)
  hash = fnv1a_u64(hash, s_bits.to_uint64())

  for i = 0; i < signed_deltas.length(); i = i + 1 {
    let (p, _) = s_reader.read_omega()
    let d = zigzag_pos_decode(p)
    if d != signed_deltas[i] {
      return 0xDEAD5000UL | i.to_uint64()
    }
    hash = fnv1a_u64(hash, d.reinterpret_as_uint64())
  }

  hash
}
