pub fn mask_for_k(k : Int) -> UInt64 {
  if k >= 32 {
    0xFFFFFFFFFFFFFFFFUL
  } else {
    (1UL << (k * 2)) - 1UL
  }
}

pub fn last_base(kmer : UInt64) -> Byte {
  (kmer & 3UL).to_byte()
}

pub fn prefix_kmer(kmer : UInt64) -> UInt64 {
  kmer >> 2
}

pub fn suffix_kmer(kmer : UInt64, node_mask : UInt64) -> UInt64 {
  kmer & node_mask
}

pub fn decode_node_bases(node_kmer : UInt64, node_len : Int, buf : @buffer.Buffer) -> Unit {
  let mut i = node_len - 1
  while i >= 0 {
    let b = ((node_kmer >> (i * 2)) & 3UL).to_byte()
    buf.write_byte(b)
    i = i - 1
  }
}
