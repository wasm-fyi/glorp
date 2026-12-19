/// Table-driven Finite State Entropy (tANS / FSE) probability normalization,
/// power-of-two spread table builder, and branchless encode/decode state transitions.

const MAX_SYMBOLS : Int = 256

pub struct FseTables {
  table_log : Int
  table_size : Int
  max_sym : Int
  norm_counts : FixedArray[Int]
  spread_table : FixedArray[Int]
  enc_state_table : FixedArray[Int]
  delta_nb_bits : FixedArray[Int]
  delta_find_state : FixedArray[Int]
  dec_symbol : FixedArray[Int]
  dec_nb_bits : FixedArray[Int]
  dec_new_state_base : FixedArray[Int]
}

fn high_bit32(v : Int) -> Int {
  let mut x = v
  let mut r = 0
  if (x >> 16) != 0 {
    x = x >> 16
    r = r + 16
  }
  if (x >> 8) != 0 {
    x = x >> 8
    r = r + 8
  }
  if (x >> 4) != 0 {
    x = x >> 4
    r = r + 4
  }
  if (x >> 2) != 0 {
    x = x >> 2
    r = r + 2
  }
  if (x >> 1) != 0 {
    r = r + 1
  }
  r
}

/// Normalize symbol frequencies into integer counts summing to `1 << table_log`,
/// guaranteeing every non-zero symbol receives at least weight 1.
/// Returns (norm_counts, max_sym, active_symbols).
pub fn normalize_frequencies(
  data : FixedArray[Int],
  len : Int,
  table_log : Int,
) -> (FixedArray[Int], Int, Int) {
  let table_size = 1 << table_log
  let freqs = FixedArray::make(MAX_SYMBOLS, 0)
  let norm = FixedArray::make(MAX_SYMBOLS, 0)
  let mut max_sym = 0
  let mut active = 0
  for i = 0; i < len; i = i + 1 {
    let s = data[i] & 0xFF
    if freqs[s] == 0 {
      active = active + 1
    }
    freqs[s] = freqs[s] + 1
    if s > max_sym {
      max_sym = s
    }
  }

  if len == 0 || active == 0 {
    norm[0] = table_size
    return (norm, 0, 1)
  }

  // Initial proportional scaling with minimum floor 1 for active symbols
  let mut sum = 0
  let mut largest_sym = 0
  let mut largest_freq = -1
  for s = 0; s <= max_sym; s = s + 1 {
    let f = freqs[s]
    if f > 0 {
      if f > largest_freq {
        largest_freq = f
        largest_sym = s
      }
      let scaled = (f * table_size) / len
      let w = if scaled < 1 { 1 } else { scaled }
      norm[s] = w
      sum = sum + w
    }
  }

  // Adjust largest symbol or distribute deficit/surplus while preserving >= 1
  let diff = table_size - sum
  if diff > 0 {
    norm[largest_sym] = norm[largest_sym] + diff
  } else if diff < 0 {
    let mut need = -diff
    if norm[largest_sym] - need >= 1 {
      norm[largest_sym] = norm[largest_sym] - need
    } else {
      let take = norm[largest_sym] - 1
      norm[largest_sym] = 1
      need = need - take
      while need > 0 {
        for s = 0; s <= max_sym; s = s + 1 {
          if need > 0 && norm[s] > 1 {
            norm[s] = norm[s] - 1
            need = need - 1
          }
        }
      }
    }
  }

  (norm, max_sym, active)
}

pub fn build_fse_tables(
  norm : FixedArray[Int],
  max_sym : Int,
  table_log : Int,
) -> FseTables {
  let table_size = 1 << table_log
  let mask = table_size - 1
  let step = (table_size >> 1) + (table_size >> 3) + 3

  let spread = FixedArray::make(table_size, 0)
  let cumul = FixedArray::make(MAX_SYMBOLS + 1, 0)
  let symbol_next = FixedArray::make(MAX_SYMBOLS, 0)

  // 1. Spread symbols across power-of-two table using coprime FSE stride
  let mut pos = 0
  for s = 0; s <= max_sym; s = s + 1 {
    cumul[s + 1] = cumul[s] + norm[s]
    symbol_next[s] = norm[s]
    for _k = 0; _k < norm[s]; _k = _k + 1 {
      spread[pos] = s
      pos = (pos + step) & mask
    }
  }

  // 2. Build encoding transition tables and decoding transition tables
  let enc_state_table = FixedArray::make(table_size, 0)
  let delta_nb_bits = FixedArray::make(MAX_SYMBOLS, 0)
  let delta_find_state = FixedArray::make(MAX_SYMBOLS, 0)
  let dec_symbol = FixedArray::make(table_size, 0)
  let dec_nb_bits = FixedArray::make(table_size, 0)
  let dec_new_state_base = FixedArray::make(table_size, 0)

  for s = 0; s <= max_sym; s = s + 1 {
    let n_s = norm[s]
    if n_s > 0 {
      let max_bits_out = table_log - high_bit32(n_s)
      let min_state_plus = n_s << max_bits_out
      delta_nb_bits[s] = (max_bits_out << 16) - min_state_plus
      delta_find_state[s] = cumul[s] - n_s
    }
  }

  for u = 0; u < table_size; u = u + 1 {
    let s = spread[u]
    let sub_state = symbol_next[s]
    symbol_next[s] = sub_state + 1

    enc_state_table[cumul[s] + sub_state - norm[s]] = table_size + u

    dec_symbol[u] = s
    let nb = table_log - high_bit32(sub_state)
    dec_nb_bits[u] = nb
    dec_new_state_base[u] = (sub_state << nb) - table_size
  }

  {
    table_log,
    table_size,
    max_sym,
    norm_counts: norm,
    spread_table: spread,
    enc_state_table,
    delta_nb_bits,
    delta_find_state,
    dec_symbol,
    dec_nb_bits,
    dec_new_state_base,
  }
}

/// Encode `len` symbols backwards into `bitstream_bytes` (LSB-first bit accumulator
/// with sentinel bit for exact length recovery).
/// Returns multi-value status tuple: (compressed_byte_len, final_state, ok).
pub fn fse_encode_block(
  tables : FseTables,
  src : FixedArray[Int],
  len : Int,
  out_bytes : FixedArray[Int],
) -> (Int, Int, Bool) {
  if len <= 0 {
    return (0, tables.table_size, true)
  }

  let mut bit_container : UInt = 0U
  let mut bit_count = 0
  let mut byte_pos = 0

  // Initialize state directly from the last symbol in reverse order
  let last_sym = src[len - 1] & 0xFF
  if tables.norm_counts[last_sym] <= 0 {
    return (0, 0, false)
  }
  let mut state = tables.enc_state_table[tables.norm_counts[last_sym] + tables.delta_find_state[last_sym]]

  let mut i = len - 2
  while i >= 0 {
    let s = src[i] & 0xFF
    if tables.norm_counts[s] <= 0 {
      return (0, 0, false)
    }

    // Branchless FSE bit-width and state transition
    let nb_bits = (state + tables.delta_nb_bits[s]) >> 16
    let low_mask = (1 << nb_bits) - 1
    let bits = (state & low_mask).reinterpret_as_uint()

    bit_container = bit_container | (bits << bit_count)
    bit_count = bit_count + nb_bits
    while bit_count >= 8 {
      out_bytes[byte_pos] = (bit_container & 0xFFU).reinterpret_as_int()
      byte_pos = byte_pos + 1
      bit_container = bit_container >> 8
      bit_count = bit_count - 8
    }

    let sub = state >> nb_bits
    state = tables.enc_state_table[sub + tables.delta_find_state[s]]
    i = i - 1
  }

  // Emit final state slot (table_log bits) + sentinel 1-bit
  let slot_bits = (state - tables.table_size).reinterpret_as_uint()
  bit_container = bit_container | (slot_bits << bit_count)
  bit_count = bit_count + tables.table_log
  bit_container = bit_container | (1U << bit_count)
  bit_count = bit_count + 1

  while bit_count > 0 {
    out_bytes[byte_pos] = (bit_container & 0xFFU).reinterpret_as_int()
    byte_pos = byte_pos + 1
    bit_container = bit_container >> 8
    bit_count = bit_count - 8
  }

  (byte_pos, state, true)
}

/// Decode `expected_len` symbols forward from `in_bytes` using the FSE decode table.
/// Returns multi-value status tuple: (decoded_len, final_slot, ok).
pub fn fse_decode_block(
  tables : FseTables,
  in_bytes : FixedArray[Int],
  comp_len : Int,
  expected_len : Int,
  dst : FixedArray[Int],
) -> (Int, Int, Bool) {
  if expected_len <= 0 {
    return (0, 0, true)
  }
  if comp_len <= 0 {
    return (0, 0, false)
  }

  // Reverse bit reader starting from the highest byte of `in_bytes`
  let top = in_bytes[comp_len - 1] & 0xFF
  if top == 0 {
    return (0, 0, false)
  }
  let sentinel_pos = high_bit32(top)
  let mut bit_container : UInt = (top & ((1 << sentinel_pos) - 1)).reinterpret_as_uint()
  let mut bit_count = sentinel_pos
  let mut byte_idx = comp_len - 2

  // Helper refill inline: ensure at least tables.table_log bits when available
  while bit_count <= 24 && byte_idx >= 0 {
    bit_container = (bit_container << 8) | in_bytes[byte_idx].reinterpret_as_uint()
    byte_idx = byte_idx - 1
    bit_count = bit_count + 8
  }

  if bit_count < tables.table_log {
    return (0, 0, false)
  }

  // Read initial state slot
  let shift_init = bit_count - tables.table_log
  let mut slot = ((bit_container >> shift_init) & (tables.table_size - 1).reinterpret_as_uint()).reinterpret_as_int()
  bit_container = bit_container & ((1U << shift_init) - 1U)
  bit_count = shift_init

  for out_i = 0; out_i < expected_len; out_i = out_i + 1 {
    dst[out_i] = tables.dec_symbol[slot]
    if out_i == expected_len - 1 {
      break
    }

    let nb = tables.dec_nb_bits[slot]
    while bit_count < nb && byte_idx >= 0 {
      bit_container = (bit_container << 8) | in_bytes[byte_idx].reinterpret_as_uint()
      byte_idx = byte_idx - 1
      bit_count = bit_count + 8
    }
    if bit_count < nb {
      return (out_i, slot, false)
    }

    let shift = bit_count - nb
    let low = ((bit_container >> shift) & ((1 << nb) - 1).reinterpret_as_uint()).reinterpret_as_int()
    bit_container = bit_container & ((1U << shift) - 1U)
    bit_count = shift

    slot = tables.dec_new_state_base[slot] + low
  }

  (expected_len, slot, true)
}
