/// Chimp128 IEEE-754 double-precision XOR time-series codec with 128-slot
/// 14-bit LSB-indexed history ring buffer and separated flag-bit stream.

const RING_SIZE : Int = 128
const RING_MASK : Int = 127
const INDEX_SLOTS : Int = 16384
const INDEX_MASK : UInt64 = 0x3FFFUL
const THRESHOLD_TRAILING : Int = 6

let leading_round : FixedArray[Int] = [0, 8, 12, 16, 18, 20, 22, 24]

fn clz64(x : UInt64) -> Int {
  if x == 0UL {
    return 64
  }
  let mut n = 0
  let mut v = x
  if (v & 0xFFFFFFFF00000000UL) == 0UL {
    n = n + 32
    v = v << 32
  }
  if (v & 0xFFFF000000000000UL) == 0UL {
    n = n + 16
    v = v << 16
  }
  if (v & 0xFF00000000000000UL) == 0UL {
    n = n + 8
    v = v << 8
  }
  if (v & 0xF000000000000000UL) == 0UL {
    n = n + 4
    v = v << 4
  }
  if (v & 0xC000000000000000UL) == 0UL {
    n = n + 2
    v = v << 2
  }
  if (v & 0x8000000000000000UL) == 0UL {
    n = n + 1
  }
  n
}

fn ctz64(x : UInt64) -> Int {
  if x == 0UL {
    return 64
  }
  let mut n = 0
  let mut v = x
  if (v & 0x00000000FFFFFFFFUL) == 0UL {
    n = n + 32
    v = v >> 32
  }
  if (v & 0x000000000000FFFFUL) == 0UL {
    n = n + 16
    v = v >> 16
  }
  if (v & 0x00000000000000FFUL) == 0UL {
    n = n + 8
    v = v >> 8
  }
  if (v & 0x000000000000000FUL) == 0UL {
    n = n + 4
    v = v >> 4
  }
  if (v & 0x0000000000000003UL) == 0UL {
    n = n + 2
    v = v >> 2
  }
  if (v & 0x0000000000000001UL) == 0UL {
    n = n + 1
  }
  n
}

fn leading_bucket(lz : Int) -> Int {
  if lz >= 24 {
    7
  } else if lz >= 22 {
    6
  } else if lz >= 20 {
    5
  } else if lz >= 18 {
    4
  } else if lz >= 16 {
    3
  } else if lz >= 12 {
    2
  } else if lz >= 8 {
    1
  } else {
    0
  }
}

pub struct Chimp128Encoded {
  count : Int
  flag_bytes : Array[Byte]
  flag_bits : Int
  data_bytes : Array[Byte]
  data_bits : Int
  case_counts : FixedArray[Int]
}

pub fn chimp128_encode(values : Array[Double]) -> Chimp128Encoded {
  let n = values.length()
  let flag_writer = BitWriter::new()
  let data_writer = BitWriter::new()
  let case_counts = FixedArray::make(4, 0)

  if n == 0 {
    let (fb, fbits) = flag_writer.finish()
    let (db, dbits) = data_writer.finish()
    return {
      count: 0,
      flag_bytes: fb,
      flag_bits: fbits,
      data_bytes: db,
      data_bits: dbits,
      case_counts,
    }
  }

  let stored_values = FixedArray::make(RING_SIZE, 0UL)
  let indices = FixedArray::make(INDEX_SLOTS, -1)

  let first_bits = values[0].reinterpret_as_uint64()
  data_writer.write_bits(first_bits, 64)
  stored_values[0] = first_bits
  indices[(first_bits & INDEX_MASK).to_int()] = 0

  let mut current = 1
  let mut stored_lz = 65

  for i = 1; i < n; i = i + 1 {
    let val = values[i].reinterpret_as_uint64()
    let key = (val & INDEX_MASK).to_int()
    let cand = indices[key]

    let mut xor_val = 0UL
    let mut best_ring_idx = 0
    let mut trailing = 0
    let mut use_ring_match = false

    if cand >= 0 && current - cand < RING_SIZE {
      let ring_idx = cand & RING_MASK
      let cand_xor = val ^ stored_values[ring_idx]
      let cand_tz = ctz64(cand_xor)
      if cand_tz > THRESHOLD_TRAILING {
        use_ring_match = true
        xor_val = cand_xor
        best_ring_idx = ring_idx
        trailing = cand_tz
      }
    }

    if use_ring_match {
      if xor_val == 0UL {
        // Case 0: exact match in 128-slot history
        flag_writer.write_bits(0UL, 2)
        data_writer.write_bits(best_ring_idx.to_uint64(), 7)
        stored_lz = 65
        case_counts[0] = case_counts[0] + 1
      } else {
        // Case 1: 128-slot match with trailing zeros > 6
        flag_writer.write_bits(1UL, 2)
        let lz_code = leading_bucket(clz64(xor_val))
        let lz = leading_round[lz_code]
        let sig_bits = 64 - lz - trailing
        data_writer.write_bits(best_ring_idx.to_uint64(), 7)
        data_writer.write_bits(lz_code.to_uint64(), 3)
        data_writer.write_bits(sig_bits.to_uint64(), 6)
        data_writer.write_bits(xor_val >> trailing, sig_bits)
        stored_lz = 65
        case_counts[1] = case_counts[1] + 1
      }
    } else {
      let prev_idx = (current - 1) & RING_MASK
      let prev_xor = val ^ stored_values[prev_idx]
      if prev_xor == 0UL {
        // Direct predecessor exact match via Case 0
        flag_writer.write_bits(0UL, 2)
        data_writer.write_bits(prev_idx.to_uint64(), 7)
        stored_lz = 65
        case_counts[0] = case_counts[0] + 1
      } else {
        let lz_code = leading_bucket(clz64(prev_xor))
        let lz = leading_round[lz_code]
        if lz == stored_lz {
          // Case 2: reuse previous leading-zero window
          flag_writer.write_bits(2UL, 2)
          let sig_bits = 64 - lz
          data_writer.write_bits(prev_xor, sig_bits)
          case_counts[2] = case_counts[2] + 1
        } else {
          // Case 3: new leading-zero window against predecessor
          flag_writer.write_bits(3UL, 2)
          stored_lz = lz
          let sig_bits = 64 - lz
          data_writer.write_bits(lz_code.to_uint64(), 3)
          data_writer.write_bits(prev_xor, sig_bits)
          case_counts[3] = case_counts[3] + 1
        }
      }
    }

    stored_values[current & RING_MASK] = val
    indices[key] = current
    current = current + 1
  }

  let (fb, fbits) = flag_writer.finish()
  let (db, dbits) = data_writer.finish()
  {
    count: n,
    flag_bytes: fb,
    flag_bits: fbits,
    data_bytes: db,
    data_bits: dbits,
    case_counts,
  }
}

pub fn chimp128_decode(enc : Chimp128Encoded) -> Array[Double] {
  let n = enc.count
  let out : Array[Double] = Array::make(n, 0.0)
  if n == 0 {
    return out
  }

  let flag_reader = BitReader::new(enc.flag_bytes)
  let data_reader = BitReader::new(enc.data_bytes)
  let stored_values = FixedArray::make(RING_SIZE, 0UL)

  let first_bits = data_reader.read_bits(64)
  stored_values[0] = first_bits
  out[0] = first_bits.reinterpret_as_double()

  let mut current = 1
  let mut stored_lz = 65

  for i = 1; i < n; i = i + 1 {
    let flag = flag_reader.read_bits(2).to_int()
    let val = match flag {
      0 => {
        let ring_idx = data_reader.read_bits(7).to_int()
        stored_lz = 65
        stored_values[ring_idx]
      }
      1 => {
        let ring_idx = data_reader.read_bits(7).to_int()
        let lz_code = data_reader.read_bits(3).to_int()
        let sig_bits = data_reader.read_bits(6).to_int()
        let lz = leading_round[lz_code]
        let trailing = 64 - lz - sig_bits
        let center = data_reader.read_bits(sig_bits)
        let xor_val = center << trailing
        stored_lz = 65
        stored_values[ring_idx] ^ xor_val
      }
      2 => {
        let prev_idx = (current - 1) & RING_MASK
        let sig_bits = 64 - stored_lz
        let xor_val = data_reader.read_bits(sig_bits)
        stored_values[prev_idx] ^ xor_val
      }
      _ => {
        let prev_idx = (current - 1) & RING_MASK
        let lz_code = data_reader.read_bits(3).to_int()
        let lz = leading_round[lz_code]
        stored_lz = lz
        let sig_bits = 64 - lz
        let xor_val = data_reader.read_bits(sig_bits)
        stored_values[prev_idx] ^ xor_val
      }
    }

    stored_values[current & RING_MASK] = val
    out[i] = val.reinterpret_as_double()
    current = current + 1
  }

  out
}
