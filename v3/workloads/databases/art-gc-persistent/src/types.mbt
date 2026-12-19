// ============================================================================
// Persistent CoW Adaptive Radix Tree (ART) Types on WasmGC Heap
// ============================================================================

priv struct ArtLeaf {
  key : FixedArray[Byte]
  val : UInt64
  epoch : Int
}

priv struct InnerHeader {
  prefix : FixedArray[Byte]
  exact : ArtLeaf?
}

priv enum ArtNode {
  Empty
  Leaf(ArtLeaf)
  // Node4: sorted keys[0..len), children[0..len)
  N4(InnerHeader, FixedArray[Byte], FixedArray[ArtNode], Int)
  // Node16: sorted keys[0..len), children[0..len)
  N16(InnerHeader, FixedArray[Byte], FixedArray[ArtNode], Int)
  // Node48: index[256] -> slot (0..47) or -1; children[48]
  N48(InnerHeader, FixedArray[Int], FixedArray[ArtNode], Int)
  // Node256: direct 256-way dispatch
  N256(InnerHeader, FixedArray[ArtNode], Int)
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = h ^ v
  x * 1099511628211UL
}

fn hash_bytes(bs : FixedArray[Byte]) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < bs.length(); i = i + 1 {
    h = fnv_mix(h, bs[i].to_int().to_uint64())
  }
  h
}

fn bytes_eq(a : FixedArray[Byte], b : FixedArray[Byte]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

fn bytes_cmp(a : FixedArray[Byte], b : FixedArray[Byte]) -> Int {
  let min_len = if a.length() < b.length() { a.length() } else { b.length() }
  for i = 0; i < min_len; i = i + 1 {
    let ai = a[i].to_int()
    let bi = b[i].to_int()
    if ai < bi {
      return -1
    } else if ai > bi {
      return 1
    }
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

fn slice_bytes(src : FixedArray[Byte], start : Int, end_idx : Int) -> FixedArray[Byte] {
  let len = if end_idx > start { end_idx - start } else { 0 }
  let out = FixedArray::make(len, b'\x00')
  for i = 0; i < len; i = i + 1 {
    out[i] = src[start + i]
  }
  out
}

fn concat_prefix_byte(
  p1 : FixedArray[Byte],
  mid : Byte,
  p2 : FixedArray[Byte],
) -> FixedArray[Byte] {
  let n1 = p1.length()
  let n2 = p2.length()
  let out = FixedArray::make(n1 + 1 + n2, b'\x00')
  for i = 0; i < n1; i = i + 1 {
    out[i] = p1[i]
  }
  out[n1] = mid
  for i = 0; i < n2; i = i + 1 {
    out[n1 + 1 + i] = p2[i]
  }
  out
}

fn lcp_from(a : FixedArray[Byte], b : FixedArray[Byte], depth : Int) -> Int {
  let rem_a = a.length() - depth
  let rem_b = b.length() - depth
  let lim = if rem_a < rem_b { rem_a } else { rem_b }
  let mut i = 0
  while i < lim && a[depth + i] == b[depth + i] {
    i = i + 1
  }
  i
}

fn prefix_match_len(
  prefix : FixedArray[Byte],
  key : FixedArray[Byte],
  depth : Int,
) -> Int {
  let rem = key.length() - depth
  let lim = if prefix.length() < rem { prefix.length() } else { rem }
  let mut i = 0
  while i < lim && prefix[i] == key[depth + i] {
    i = i + 1
  }
  i
}

fn make_be_u64_key(prefix_tag : Byte, hi : UInt64, lo : UInt64) -> FixedArray[Byte] {
  let k = FixedArray::make(17, b'\x00')
  k[0] = prefix_tag
  for i = 0; i < 8; i = i + 1 {
    let shift = (7 - i) * 8
    k[1 + i] = ((hi >> shift) & 0xFFUL).to_byte()
    k[9 + i] = ((lo >> shift) & 0xFFUL).to_byte()
  }
  k
}

fn make_ascii_key(s : String) -> FixedArray[Byte] {
  let len = s.length()
  let out = FixedArray::make(len, b'\x00')
  for i = 0; i < len; i = i + 1 {
    out[i] = (s[i].to_int() & 0xFF).to_byte()
  }
  out
}

fn copy_node_arr(src : FixedArray[ArtNode], cap : Int) -> FixedArray[ArtNode] {
  let out = FixedArray::make(cap, Empty)
  let lim = if src.length() < cap { src.length() } else { cap }
  for i = 0; i < lim; i = i + 1 {
    out[i] = src[i]
  }
  out
}

fn copy_int_arr(src : FixedArray[Int], cap : Int, fill : Int) -> FixedArray[Int] {
  let out = FixedArray::make(cap, fill)
  let lim = if src.length() < cap { src.length() } else { cap }
  for i = 0; i < lim; i = i + 1 {
    out[i] = src[i]
  }
  out
}
