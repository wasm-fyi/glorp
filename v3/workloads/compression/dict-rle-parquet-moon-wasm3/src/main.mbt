fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn xorshift32(s : UInt) -> UInt {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  x
}

fn make_tag_bytes(prefix : Byte, code : Int) -> Bytes {
  let d0 = (48 + (code / 100) % 10).to_byte()
  let d1 = (48 + (code / 10) % 10).to_byte()
  let d2 = (48 + code % 10).to_byte()
  Bytes::from_array([prefix, b'_', d0, d1, d2])
}

fn build_column_pages() -> Array[Array[Bytes]] {
  let pages : Array[Array[Bytes]] = []
  let mut rng = 0xA5A5F00DU

  // Page 1: HTTP status / route tags with RLE streaks and interleaved transitions
  let p1 : Array[Bytes] = []
  let mut i = 0
  while i < 1200 {
    rng = xorshift32(rng)
    if (rng & 7U) == 0U {
      let tag = make_tag_bytes(b'R', (rng % 12U).reinterpret_as_int())
      let run = 10 + (rng % 18U).reinterpret_as_int()
      for _k = 0; _k < run && i < 1200; _k = _k + 1 {
        p1.push(tag)
        i = i + 1
      }
    } else {
      p1.push(make_tag_bytes(b'R', (rng % 12U).reinterpret_as_int()))
      i = i + 1
    }
  }
  pages.push(p1)

  // Page 2: Medium-cardinality (~260 keys, bit_width=9) tenant IDs with clustered hotspots
  let p2 : Array[Bytes] = []
  let mut j = 0
  while j < 1500 {
    rng = xorshift32(rng)
    if (rng & 31U) == 0U {
      let key = make_tag_bytes(b'T', (rng % 260U).reinterpret_as_int())
      let run = 12 + (rng % 16U).reinterpret_as_int()
      for _k = 0; _k < run && j < 1500; _k = _k + 1 {
        p2.push(key)
        j = j + 1
      }
    } else {
      let hot = if (rng & 3U) != 0U {
        (rng % 16U).reinterpret_as_int()
      } else {
        (rng % 260U).reinterpret_as_int()
      }
      p2.push(make_tag_bytes(b'T', hot))
      j = j + 1
    }
  }
  pages.push(p2)

  // Page 3: Single-value constant page (cardinality=1, bit_width=0)
  let p3 : Array[Bytes] = []
  let const_val = make_tag_bytes(b'C', 42)
  for _k = 0; _k < 512; _k = _k + 1 {
    p3.push(const_val)
  }
  pages.push(p3)

  // Page 4: Alternating bursty RLE and bit-packed regions (28 keys, bit_width=5)
  let p4 : Array[Bytes] = []
  let mut m = 0
  while m < 1031 {
    rng = xorshift32(rng)
    if (m & 127) < 40 {
      let v = make_tag_bytes(b'E', (m / 128) % 28)
      p4.push(v)
    } else {
      p4.push(make_tag_bytes(b'E', (rng % 28U).reinterpret_as_int()))
    }
    m = m + 1
  }
  pages.push(p4)

  pages
}

pub fn benchmark() -> UInt64 {
  let pages = build_column_pages()
  let mut hash = 14695981039346656037UL

  for p = 0; p < pages.length(); p = p + 1 {
    let col = pages[p]
    let dict = OpenAddrDict::new(32)
    let ids : Array[Int] = Array::make(col.length(), 0)
    for i = 0; i < col.length(); i = i + 1 {
      ids[i] = dict.intern(col[i])
    }

    let bw = bit_width_for_cardinality(dict.entries.length())
    let dict_page = serialize_dict_page(dict.entries)
    let data_page = encode_rle_bitpack_hybrid(ids, bw)

    let dec_dict = deserialize_dict_page(dict_page)
    let dec_ids = decode_rle_bitpack_hybrid(data_page, col.length())

    if dec_ids.length() != col.length() || dec_dict.length() != dict.entries.length() {
      return 0xDEAD0000UL | p.to_uint64()
    }

    hash = fnv1a_u64(hash, dict.entries.length().to_uint64())
    hash = fnv1a_u64(hash, bw.to_uint64())
    hash = fnv1a_u64(hash, dict_page.length().to_uint64())
    hash = fnv1a_u64(hash, data_page.length().to_uint64())

    for k = 0; k < data_page.length(); k = k + 1 {
      hash = fnv1a_u64(hash, data_page[k].to_uint64())
    }

    for i = 0; i < col.length(); i = i + 1 {
      let decoded_val = dec_dict[dec_ids[i]]
      if decoded_val != col[i] {
        return 0xDEAD1000UL | i.to_uint64()
      }
      for b = 0; b < decoded_val.length(); b = b + 1 {
        hash = fnv1a_u64(hash, decoded_val[b].to_uint64())
      }
    }
  }

  hash
}
