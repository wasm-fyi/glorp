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

fn synthesize_corpus(regime : Int, buf : FixedArray[Int], len : Int) -> Unit {
  let mut rng = 0x517CC1B7U ^ (regime.reinterpret_as_uint() * 0x9E3779B9U)
  let mut prev = 65
  for i = 0; i < len; i = i + 1 {
    rng = xorshift32(rng)
    if regime == 0 {
      // Skewed ASCII telemetry/JSON-like distribution
      let p = (rng & 63U).reinterpret_as_int()
      if p < 14 {
        buf[i] = 32 // ' '
      } else if p < 24 {
        buf[i] = 101 // 'e'
      } else if p < 32 {
        buf[i] = 34 // '"'
      } else if p < 40 {
        buf[i] = 48 + (p & 7) // '0'..'7'
      } else if p < 52 {
        buf[i] = 97 + ((rng >> 8) & 15U).reinterpret_as_int()
      } else {
        buf[i] = 65 + ((rng >> 12) & 7U).reinterpret_as_int()
      }
    } else if regime == 1 {
      // Markov random-walk residuals (centered around zero, wrapped in byte 0..255)
      let step = ((rng & 15U).reinterpret_as_int()) - 7
      let next = (prev + step) & 255
      buf[i] = next
      prev = next
    } else {
      // Multi-modal quantized symbols across 128 alphabet entries
      let bucket = (rng & 7U).reinterpret_as_int()
      if bucket < 4 {
        buf[i] = ((rng >> 8) & 7U).reinterpret_as_int()
      } else if bucket < 7 {
        buf[i] = 64 + ((rng >> 12) & 31U).reinterpret_as_int()
      } else {
        buf[i] = 128 + ((rng >> 16) & 127U).reinterpret_as_int()
      }
    }
  }
}

fn verify_kat() -> Bool {
  // Known-answer test on a 16-symbol skewed sequence with tableLog=6 (64 states)
  let kat_len = 32
  let src = FixedArray::make(kat_len, 0)
  let pattern = [0, 0, 1, 0, 2, 0, 0, 3, 0, 1, 0, 0, 4, 2, 0, 1]
  for i = 0; i < kat_len; i = i + 1 {
    src[i] = pattern[i & 15]
  }
  let (norm, max_sym, active) = normalize_frequencies(src, kat_len, 6)
  if active != 5 || max_sym != 4 {
    return false
  }
  let tables = build_fse_tables(norm, max_sym, 6)
  let comp = FixedArray::make(128, 0)
  let dec = FixedArray::make(kat_len, 0)
  let (comp_len, _enc_state, enc_ok) = fse_encode_block(tables, src, kat_len, comp)
  if !enc_ok || comp_len <= 0 {
    return false
  }
  let (dec_len, _dec_slot, dec_ok) = fse_decode_block(tables, comp, comp_len, kat_len, dec)
  if !dec_ok || dec_len != kat_len {
    return false
  }
  for i = 0; i < kat_len; i = i + 1 {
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

  let block_len = 4096
  let src = FixedArray::make(block_len, 0)
  let comp = FixedArray::make(block_len * 2 + 64, 0)
  let dec = FixedArray::make(block_len, 0)

  let mut hash = 2166136261U
  let table_logs = [9, 10, 11]

  for regime = 0; regime < 3; regime = regime + 1 {
    synthesize_corpus(regime, src, block_len)
    for t_idx = 0; t_idx < 3; t_idx = t_idx + 1 {
      let t_log = table_logs[t_idx]
      let (norm, max_sym, active) = normalize_frequencies(src, block_len, t_log)
      let tables = build_fse_tables(norm, max_sym, t_log)

      let (comp_len, enc_state, enc_ok) = fse_encode_block(tables, src, block_len, comp)
      if !enc_ok || comp_len <= 0 {
        return 0xDEAD0010U + regime.reinterpret_as_uint()
      }

      let (dec_len, dec_slot, dec_ok) = fse_decode_block(tables, comp, comp_len, block_len, dec)
      if !dec_ok || dec_len != block_len {
        return 0xDEAD0020U + regime.reinterpret_as_uint()
      }

      for i = 0; i < block_len; i = i + 1 {
        if dec[i] != src[i] {
          return 0xDEAD0030U + regime.reinterpret_as_uint()
        }
      }

      hash = fnv1a_u32(hash, comp_len.reinterpret_as_uint())
      hash = fnv1a_u32(hash, enc_state.reinterpret_as_uint())
      hash = fnv1a_u32(hash, dec_slot.reinterpret_as_uint())
      hash = fnv1a_u32(hash, active.reinterpret_as_uint())
      for i = 0; i < comp_len; i = i + 7 {
        hash = fnv1a_u32(hash, comp[i].reinterpret_as_uint())
      }
    }
  }

  hash
}
