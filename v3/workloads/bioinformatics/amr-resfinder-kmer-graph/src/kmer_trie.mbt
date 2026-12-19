///|
/// WasmGC 4-way DNA k-mer trie for AMR allele indexing and canonical k-mer lookup.
pub struct TrieNode {
  children : FixedArray[TrieNode?]
  mut allele_mask : UInt
  mut hit_count : Int
  mut family_mask : UInt
}

///|
pub fn TrieNode::new() -> TrieNode {
  {
    children: FixedArray::make(4, None),
    allele_mask: 0U,
    hit_count: 0,
    family_mask: 0U,
  }
}

///|
pub fn base_to_idx(b : Byte) -> Int {
  match b {
    b'A' => 0
    b'C' => 1
    b'G' => 2
    b'T' => 3
    _ => 0
  }
}

///|
pub fn comp_idx(idx : Int) -> Int {
  3 - idx
}

///|
pub fn idx_to_base(idx : Int) -> Byte {
  match idx & 3 {
    0 => b'A'
    1 => b'C'
    2 => b'G'
    _ => b'T'
  }
}

///|
pub struct KmerTrie {
  root : TrieNode
  k : Int
  mut node_count : Int
}

///|
pub fn KmerTrie::new(k : Int) -> KmerTrie {
  { root: TrieNode::new(), k, node_count: 1 }
}

///|
/// Insert a k-mer starting at `offset` in `seq` using canonical direction
/// (lexicographically smaller of forward and reverse complement).
pub fn KmerTrie::insert_canonical(
  self : KmerTrie,
  seq : FixedArray[Byte],
  offset : Int,
  allele_id : Int,
  family_id : Int,
) -> Unit {
  let k = self.k
  // Determine whether forward or reverse-complement is lexicographically smaller
  let mut use_rc = false
  for i = 0; i < k; i = i + 1 {
    let f = base_to_idx(seq[offset + i])
    let r = comp_idx(base_to_idx(seq[offset + k - 1 - i]))
    if f != r {
      if r < f {
        use_rc = true
      }
      break
    }
  }
  let mut cur = self.root
  let allele_bit = 1U << allele_id
  let fam_bit = 1U << family_id
  for i = 0; i < k; i = i + 1 {
    let idx = if use_rc {
      comp_idx(base_to_idx(seq[offset + k - 1 - i]))
    } else {
      base_to_idx(seq[offset + i])
    }
    let next = match cur.children[idx] {
      Some(child) => child
      None => {
        let child = TrieNode::new()
        cur.children[idx] = Some(child)
        self.node_count = self.node_count + 1
        child
      }
    }
    cur = next
  }
  cur.allele_mask = cur.allele_mask | allele_bit
  cur.family_mask = cur.family_mask | fam_bit
  cur.hit_count = cur.hit_count + 1
}

///|
/// Query a k-mer at `offset` in `read` and return (allele_mask, family_mask, is_unique_allele).
pub fn KmerTrie::query_canonical(
  self : KmerTrie,
  read : FixedArray[Byte],
  offset : Int,
) -> (UInt, UInt, Bool) {
  let k = self.k
  let mut use_rc = false
  for i = 0; i < k; i = i + 1 {
    let f = base_to_idx(read[offset + i])
    let r = comp_idx(base_to_idx(read[offset + k - 1 - i]))
    if f != r {
      if r < f {
        use_rc = true
      }
      break
    }
  }
  let mut cur = self.root
  for i = 0; i < k; i = i + 1 {
    let idx = if use_rc {
      comp_idx(base_to_idx(read[offset + k - 1 - i]))
    } else {
      base_to_idx(read[offset + i])
    }
    match cur.children[idx] {
      Some(child) => cur = child
      None => return (0U, 0U, false)
    }
  }
  let m = cur.allele_mask
  let unique = m != 0U && (m & (m - 1U)) == 0U
  (m, cur.family_mask, unique)
}
