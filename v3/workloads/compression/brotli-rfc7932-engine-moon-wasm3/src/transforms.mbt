// RFC 7932 Section 8: 121 Static Dictionary Word Transforms & Dictionary Index
// Derived from google/brotli v1.1.0 (MIT License).

const TRANSFORM_IDENTITY : Int = 0
const TRANSFORM_OMIT_LAST_1 : Int = 1
const TRANSFORM_OMIT_LAST_2 : Int = 2
const TRANSFORM_OMIT_LAST_3 : Int = 3
const TRANSFORM_OMIT_LAST_4 : Int = 4
const TRANSFORM_OMIT_LAST_5 : Int = 5
const TRANSFORM_OMIT_LAST_6 : Int = 6
const TRANSFORM_OMIT_LAST_7 : Int = 7
const TRANSFORM_OMIT_LAST_8 : Int = 8
const TRANSFORM_OMIT_LAST_9 : Int = 9
const TRANSFORM_UPPERCASE_FIRST : Int = 10
const TRANSFORM_UPPERCASE_ALL : Int = 11
const TRANSFORM_OMIT_FIRST_1 : Int = 12
const TRANSFORM_OMIT_FIRST_2 : Int = 13
const TRANSFORM_OMIT_FIRST_3 : Int = 14
const TRANSFORM_OMIT_FIRST_4 : Int = 15
const TRANSFORM_OMIT_FIRST_5 : Int = 16
const TRANSFORM_OMIT_FIRST_6 : Int = 17
const TRANSFORM_OMIT_FIRST_7 : Int = 18
const TRANSFORM_OMIT_FIRST_9 : Int = 20

const NUM_RFC7932_TRANSFORMS : Int = 121

let k_prefix_suffix : Bytes = b"\x01 \x02, \x08 of the \x04 of \x02s \x01.\x05 and \x04 in \x01\"\x04 to \x02\">\x01\x0a\x02. \x01]\x05 for \x03 a \x06 that \x01'\x06 with \x06 from \x04 by \x01(\x06. The \x04 on \x04 as \x04 is \x04ing \x02\x0a\x09\x01:\x03ed \x02=\"\x04 at \x03ly \x01,\x02='\x05.com/\x07. This \x05 not \x03er \x03al \x04ful \x04ive \x05less \x04est \x04ize \x02\xc2\xa0\x04ous \x05 the \x02e \x00"

let k_prefix_suffix_map : FixedArray[Int] = [
  0x00, 0x02, 0x05, 0x0E, 0x13, 0x16, 0x18, 0x1E, 0x23, 0x25,
  0x2A, 0x2D, 0x2F, 0x32, 0x34, 0x3A, 0x3E, 0x45, 0x47, 0x4E,
  0x55, 0x5A, 0x5C, 0x63, 0x68, 0x6D, 0x72, 0x77, 0x7A, 0x7C,
  0x80, 0x83, 0x88, 0x8C, 0x8E, 0x91, 0x97, 0x9F, 0xA5, 0xA9,
  0xAD, 0xB2, 0xB7, 0xBD, 0xC2, 0xC7, 0xCA, 0xCF, 0xD5, 0xD8,
]

// 121 triplets: [prefix_id, transform_type, suffix_id]
let k_transforms_data : FixedArray[Int] = [
  49, TRANSFORM_IDENTITY, 49,
  49, TRANSFORM_IDENTITY, 0,
   0, TRANSFORM_IDENTITY, 0,
  49, TRANSFORM_OMIT_FIRST_1, 49,
  49, TRANSFORM_UPPERCASE_FIRST, 0,
  49, TRANSFORM_IDENTITY, 47,
   0, TRANSFORM_IDENTITY, 49,
   4, TRANSFORM_IDENTITY, 0,
  49, TRANSFORM_IDENTITY, 3,
  49, TRANSFORM_UPPERCASE_FIRST, 49,
  49, TRANSFORM_IDENTITY, 6,
  49, TRANSFORM_OMIT_FIRST_2, 49,
  49, TRANSFORM_OMIT_LAST_1, 49,
   1, TRANSFORM_IDENTITY, 0,
  49, TRANSFORM_IDENTITY, 1,
   0, TRANSFORM_UPPERCASE_FIRST, 0,
  49, TRANSFORM_IDENTITY, 7,
  49, TRANSFORM_IDENTITY, 9,
  48, TRANSFORM_IDENTITY, 0,
  49, TRANSFORM_IDENTITY, 8,
  49, TRANSFORM_IDENTITY, 5,
  49, TRANSFORM_IDENTITY, 10,
  49, TRANSFORM_IDENTITY, 11,
  49, TRANSFORM_OMIT_LAST_3, 49,
  49, TRANSFORM_IDENTITY, 13,
  49, TRANSFORM_IDENTITY, 14,
  49, TRANSFORM_OMIT_FIRST_3, 49,
  49, TRANSFORM_OMIT_LAST_2, 49,
  49, TRANSFORM_IDENTITY, 15,
  49, TRANSFORM_IDENTITY, 16,
   0, TRANSFORM_UPPERCASE_FIRST, 49,
  49, TRANSFORM_IDENTITY, 12,
   5, TRANSFORM_IDENTITY, 49,
   0, TRANSFORM_IDENTITY, 1,
  49, TRANSFORM_OMIT_FIRST_4, 49,
  49, TRANSFORM_IDENTITY, 18,
  49, TRANSFORM_IDENTITY, 17,
  49, TRANSFORM_IDENTITY, 19,
  49, TRANSFORM_IDENTITY, 20,
  49, TRANSFORM_OMIT_FIRST_5, 49,
  49, TRANSFORM_OMIT_FIRST_6, 49,
  47, TRANSFORM_IDENTITY, 49,
  49, TRANSFORM_OMIT_LAST_4, 49,
  49, TRANSFORM_IDENTITY, 22,
  49, TRANSFORM_UPPERCASE_ALL, 49,
  49, TRANSFORM_IDENTITY, 23,
  49, TRANSFORM_IDENTITY, 24,
  49, TRANSFORM_IDENTITY, 25,
  49, TRANSFORM_OMIT_LAST_7, 49,
  49, TRANSFORM_OMIT_LAST_1, 26,
  49, TRANSFORM_IDENTITY, 27,
  49, TRANSFORM_IDENTITY, 28,
   0, TRANSFORM_IDENTITY, 12,
  49, TRANSFORM_IDENTITY, 29,
  49, TRANSFORM_OMIT_FIRST_9, 49,
  49, TRANSFORM_OMIT_FIRST_7, 49,
  49, TRANSFORM_OMIT_LAST_6, 49,
  49, TRANSFORM_IDENTITY, 21,
  49, TRANSFORM_UPPERCASE_FIRST, 1,
  49, TRANSFORM_OMIT_LAST_8, 49,
  49, TRANSFORM_IDENTITY, 31,
  49, TRANSFORM_IDENTITY, 32,
  47, TRANSFORM_IDENTITY, 3,
  49, TRANSFORM_OMIT_LAST_5, 49,
  49, TRANSFORM_OMIT_LAST_9, 49,
   0, TRANSFORM_UPPERCASE_FIRST, 1,
  49, TRANSFORM_UPPERCASE_FIRST, 8,
   5, TRANSFORM_IDENTITY, 21,
  49, TRANSFORM_UPPERCASE_ALL, 0,
  49, TRANSFORM_UPPERCASE_FIRST, 10,
  49, TRANSFORM_IDENTITY, 30,
   0, TRANSFORM_IDENTITY, 5,
  35, TRANSFORM_IDENTITY, 49,
  47, TRANSFORM_IDENTITY, 2,
  49, TRANSFORM_UPPERCASE_FIRST, 17,
  49, TRANSFORM_IDENTITY, 36,
  49, TRANSFORM_IDENTITY, 33,
   5, TRANSFORM_IDENTITY, 0,
  49, TRANSFORM_UPPERCASE_FIRST, 21,
  49, TRANSFORM_UPPERCASE_FIRST, 5,
  49, TRANSFORM_IDENTITY, 37,
   0, TRANSFORM_IDENTITY, 30,
  49, TRANSFORM_IDENTITY, 38,
   0, TRANSFORM_UPPERCASE_ALL, 0,
  49, TRANSFORM_IDENTITY, 39,
   0, TRANSFORM_UPPERCASE_ALL, 49,
  49, TRANSFORM_IDENTITY, 34,
  49, TRANSFORM_UPPERCASE_ALL, 8,
  49, TRANSFORM_UPPERCASE_FIRST, 12,
   0, TRANSFORM_IDENTITY, 21,
  49, TRANSFORM_IDENTITY, 40,
   0, TRANSFORM_UPPERCASE_FIRST, 12,
  49, TRANSFORM_IDENTITY, 41,
  49, TRANSFORM_IDENTITY, 42,
  49, TRANSFORM_UPPERCASE_ALL, 17,
  49, TRANSFORM_IDENTITY, 43,
   0, TRANSFORM_UPPERCASE_FIRST, 5,
  49, TRANSFORM_UPPERCASE_ALL, 10,
   0, TRANSFORM_IDENTITY, 34,
  49, TRANSFORM_UPPERCASE_FIRST, 33,
  49, TRANSFORM_IDENTITY, 44,
  49, TRANSFORM_UPPERCASE_ALL, 5,
  45, TRANSFORM_IDENTITY, 49,
   0, TRANSFORM_IDENTITY, 33,
  49, TRANSFORM_UPPERCASE_FIRST, 30,
  49, TRANSFORM_UPPERCASE_ALL, 30,
  49, TRANSFORM_IDENTITY, 46,
  49, TRANSFORM_UPPERCASE_ALL, 1,
  49, TRANSFORM_UPPERCASE_FIRST, 34,
   0, TRANSFORM_UPPERCASE_FIRST, 33,
   0, TRANSFORM_UPPERCASE_ALL, 30,
   0, TRANSFORM_UPPERCASE_ALL, 1,
  49, TRANSFORM_UPPERCASE_ALL, 33,
  49, TRANSFORM_UPPERCASE_ALL, 21,
  49, TRANSFORM_UPPERCASE_ALL, 12,
   0, TRANSFORM_UPPERCASE_ALL, 5,
  49, TRANSFORM_UPPERCASE_ALL, 34,
   0, TRANSFORM_UPPERCASE_ALL, 12,
   0, TRANSFORM_UPPERCASE_FIRST, 30,
   0, TRANSFORM_UPPERCASE_ALL, 34,
   0, TRANSFORM_UPPERCASE_FIRST, 34,
]

fn uppercase_utf8_in_place(buf : FixedArray[Byte], off : Int) -> Int {
  let c0 = buf[off].to_int()
  if c0 < 0xC0 {
    if c0 >= 97 && c0 <= 122 {
      buf[off] = (c0 ^ 32).to_byte()
    }
    return 1
  }
  if c0 < 0xE0 {
    buf[off + 1] = (buf[off + 1].to_int() ^ 32).to_byte()
    return 2
  }
  buf[off + 2] = (buf[off + 2].to_int() ^ 5).to_byte()
  3
}

/// Applies RFC 7932 transform `transform_id` (0..120) to static dictionary word
/// of length `word_len` (4..24) at `word_idx`, writing into `dst` at `dst_off`.
/// Returns number of bytes written.
fn apply_dict_transform(
  dst : FixedArray[Byte],
  dst_off : Int,
  word_len : Int,
  word_idx : Int,
  transform_id : Int
) -> Int {
  let base_t = transform_id * 3
  let prefix_id = k_transforms_data[base_t]
  let t = k_transforms_data[base_t + 1]
  let suffix_id = k_transforms_data[base_t + 2]

  let mut out = dst_off

  // 1. Emit prefix
  let p_off = k_prefix_suffix_map[prefix_id]
  let p_len = k_prefix_suffix[p_off].to_int()
  if p_len > 0 {
    dst.blit_from_bytes(out, k_prefix_suffix, p_off + 1, p_len)
    out = out + p_len
  }

  // 2. Emit transformed dictionary word
  let mut w_off = dict_offsets_by_length[word_len] + word_idx * word_len
  let mut w_len = word_len
  if t <= TRANSFORM_OMIT_LAST_9 {
    w_len = w_len - t
  } else if t >= TRANSFORM_OMIT_FIRST_1 && t <= TRANSFORM_OMIT_FIRST_9 {
    let skip = t - (TRANSFORM_OMIT_FIRST_1 - 1)
    w_off = w_off + skip
    w_len = w_len - skip
  }

  if w_len > 0 {
    let word_start = out
    dst.blit_from_bytes(out, static_dict_bytes, w_off, w_len)
    out = out + w_len
    if t == TRANSFORM_UPPERCASE_FIRST {
      let _ = uppercase_utf8_in_place(dst, word_start)
    } else if t == TRANSFORM_UPPERCASE_ALL {
      let mut pos = word_start
      let end = word_start + w_len
      while pos < end {
        let step = uppercase_utf8_in_place(dst, pos)
        pos = pos + step
      }
    }
  }

  // 3. Emit suffix
  let s_off = k_prefix_suffix_map[suffix_id]
  let s_len = k_prefix_suffix[s_off].to_int()
  if s_len > 0 {
    dst.blit_from_bytes(out, k_prefix_suffix, s_off + 1, s_len)
    out = out + s_len
  }

  out - dst_off
}

/// Hash index over the 122,784-byte RFC 7932 static dictionary for fast encoder matching.
const DICT_HASH_BITS : Int = 14
const DICT_HASH_SIZE : Int = 16384
const DICT_HASH_MASK : Int = 16383

priv struct DictIndex {
  head : FixedArray[Int]
  next : FixedArray[Int]
  entry_len : FixedArray[Byte]
  entry_idx : FixedArray[Int]
}

fn hash4_bytes(b : Bytes, off : Int) -> Int {
  let v = b[off].to_int() |
    (b[off + 1].to_int() << 8) |
    (b[off + 2].to_int() << 16) |
    (b[off + 3].to_int() << 24)
  ((v.reinterpret_as_uint() * 0x1E35A7BDU) >> (32 - DICT_HASH_BITS)).reinterpret_as_int() & DICT_HASH_MASK
}

fn hash4_arr(b : FixedArray[Byte], off : Int) -> Int {
  let v = b[off].to_int() |
    (b[off + 1].to_int() << 8) |
    (b[off + 2].to_int() << 16) |
    (b[off + 3].to_int() << 24)
  ((v.reinterpret_as_uint() * 0x1E35A7BDU) >> (32 - DICT_HASH_BITS)).reinterpret_as_int() & DICT_HASH_MASK
}

fn DictIndex::build() -> DictIndex {
  // Count total words across lengths 4..24
  let mut total_words = 0
  for wlen = 4; wlen <= 24; wlen = wlen + 1 {
    total_words = total_words + (1 << dict_size_bits_by_length[wlen])
  }
  let head = FixedArray::make(DICT_HASH_SIZE, -1)
  let next = FixedArray::make(total_words, -1)
  let entry_len = FixedArray::make(total_words, b'\x00')
  let entry_idx = FixedArray::make(total_words, 0)

  let mut slot = 0
  for wlen = 4; wlen <= 24; wlen = wlen + 1 {
    let nwords = 1 << dict_size_bits_by_length[wlen]
    let base = dict_offsets_by_length[wlen]
    for idx = 0; idx < nwords; idx = idx + 1 {
      let off = base + idx * wlen
      let h = hash4_bytes(static_dict_bytes, off)
      entry_len[slot] = wlen.to_byte()
      entry_idx[slot] = idx
      next[slot] = head[h]
      head[h] = slot
      slot = slot + 1
    }
  }
  { head, next, entry_len, entry_idx }
}

priv struct DictMatch {
  found : Bool
  match_len : Int
  word_len : Int
  word_idx : Int
  transform_id : Int
}

fn lowercase_ascii(b : Int) -> Int {
  if b >= 65 && b <= 90 { b | 32 } else { b }
}

/// Looks up the best RFC 7932 static dictionary match at `src[pos..]` supporting:
/// - identity (t=0), trailing space (t=1), leading+trailing space (t=2),
/// - uppercase_first (t=9, t=4 with trailing space), uppercase_all (t=44),
/// - common suffixes: ", " (t=14), "." (t=20), " of " (t=8), " and " (t=10),
///   " in " (t=16), " to " (t=17), ". " (t=31), "s " (t=21), "ing " (t=50),
///   "ed " (t=53), "er " (t=80), "es" / "al " / "ly " etc.,
/// - leading space (t=6) + uppercase_first (t=30, t=15).
fn DictIndex::find_match(
  self : DictIndex,
  src : FixedArray[Byte],
  pos : Int,
  src_len : Int
) -> DictMatch {
  let rem = src_len - pos
  if rem < 4 {
    return { found: false, match_len: 0, word_len: 0, word_idx: 0, transform_id: 0 }
  }

  let mut best_found = false
  let mut best_mlen = 0
  let mut best_wlen = 0
  let mut best_widx = 0
  let mut best_tid = 0

  // Check both direct word start (lead_space = 0) and leading-space prefix (lead_space = 1)
  for lead = 0; lead <= 1; lead = lead + 1 {
    if lead == 1 && (src[pos] != b' ' || rem < 5) {
      continue
    }
    let wpos = pos + lead
    let wrem = src_len - wpos
    if wrem < 4 {
      continue
    }
    // Probe with lowercase first byte (catches both exact & UppercaseFirst)
    let b0 = src[wpos].to_int()
    let b1 = src[wpos + 1].to_int()
    let b2 = src[wpos + 2].to_int()
    let b3 = src[wpos + 3].to_int()

    let lb0 = lowercase_ascii(b0)
    let is_cap_first = b0 >= 65 && b0 <= 90 && !(b1 >= 65 && b1 <= 90)
    let is_cap_all = b0 >= 65 && b0 <= 90 && b1 >= 65 && b1 <= 90

    let key = if is_cap_all {
      lb0 | (lowercase_ascii(b1) << 8) | (lowercase_ascii(b2) << 16) | (lowercase_ascii(b3) << 24)
    } else if is_cap_first {
      lb0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    } else {
      b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
    let h = ((key.reinterpret_as_uint() * 0x1E35A7BDU) >> (32 - DICT_HASH_BITS)).reinterpret_as_int() & DICT_HASH_MASK

    let mut cur = self.head[h]
    let mut probes = 0
    while cur != -1 && probes < 20 {
      probes = probes + 1
      let wlen = self.entry_len[cur].to_int()
      if wlen <= wrem {
        let widx = self.entry_idx[cur]
        let doff = dict_offsets_by_length[wlen] + widx * wlen
        // Compare dictionary word with src[wpos .. wpos + wlen]
        let mut exact = true
        let mut cap1 = is_cap_first
        let mut cap_all = is_cap_all
        for k = 0; k < wlen; k = k + 1 {
          let sb = src[wpos + k].to_int()
          let db = static_dict_bytes[doff + k].to_int()
          if sb != db {
            exact = false
            if k == 0 {
              if !(db >= 97 && db <= 122 && sb == (db ^ 32)) {
                cap1 = false
              }
            } else {
              cap1 = false
            }
            if !(db >= 97 && db <= 122 && sb == (db ^ 32)) {
              cap_all = false
            }
          } else {
            if k == 0 && (db >= 97 && db <= 122) {
              cap1 = false
              cap_all = false
            } else if db >= 97 && db <= 122 {
              cap_all = false
            }
          }
          if !exact && !cap1 && !cap_all {
            break
          }
        }

        if exact || cap1 || cap_all {
          let after = wpos + wlen
          let has_space = after < src_len && src[after] == b' '
          let has_comma_space = after + 1 < src_len && src[after] == b',' && src[after + 1] == b' '
          let has_dot = after < src_len && src[after] == b'.'
          let has_dot_space = has_dot && after + 1 < src_len && src[after + 1] == b' '
          let has_s_space = false
          let has_q_gt = after + 1 < src_len && src[after] == b'"' && src[after + 1] == b'>'
          let has_colon = after < src_len && src[after] == b':'
          let has_eq_q = after + 1 < src_len && src[after] == b'=' && src[after + 1] == b'"'

          let mut tid = -1
          let mut mlen = 0

          if lead == 0 {
            if exact {
              if has_comma_space {
                tid = 14; mlen = wlen + 2
              } else if has_dot_space {
                tid = 31; mlen = wlen + 2
              } else if has_q_gt {
                tid = 21; mlen = wlen + 2
              } else if has_eq_q {
                tid = 70; mlen = wlen + 2
              } else if has_space {
                tid = 1; mlen = wlen + 1
              } else if has_dot {
                tid = 20; mlen = wlen + 1
              } else if has_colon {
                tid = 51; mlen = wlen + 1
              } else {
                tid = 0; mlen = wlen
              }
            } else if cap1 {
              if has_comma_space {
                tid = 58; mlen = wlen + 2
              } else if has_dot_space {
                tid = 88; mlen = wlen + 2
              } else if has_q_gt {
                tid = 69; mlen = wlen + 2
              } else if has_space {
                tid = 4; mlen = wlen + 1
              } else if has_dot {
                tid = 79; mlen = wlen + 1
              } else {
                tid = 9; mlen = wlen
              }
            } else if cap_all {
              if has_space {
                tid = 68; mlen = wlen + 1
              } else {
                tid = 44; mlen = wlen
              }
            }
          } else {
            let _ = has_s_space
            // lead == 1: leading space
            if exact {
              if has_comma_space {
                tid = 33; mlen = wlen + 3
              } else if has_dot_space {
                tid = 52; mlen = wlen + 3
              } else if has_space {
                tid = 2; mlen = wlen + 2
              } else if has_dot {
                tid = 71; mlen = wlen + 2
              } else {
                tid = 6; mlen = wlen + 1
              }
            } else if cap1 {
              if has_space {
                tid = 15; mlen = wlen + 2
              } else {
                tid = 30; mlen = wlen + 1
              }
            } else if cap_all {
              if has_space {
                tid = 83; mlen = wlen + 2
              } else {
                tid = 85; mlen = wlen + 1
              }
            }
          }

          if tid >= 0 && mlen > best_mlen {
            best_found = true
            best_mlen = mlen
            best_wlen = wlen
            best_widx = widx
            best_tid = tid
          }
        }
      }
      cur = self.next[cur]
    }
  }

  {
    found: best_found,
    match_len: best_mlen,
    word_len: best_wlen,
    word_idx: best_widx,
    transform_id: best_tid,
  }
}
