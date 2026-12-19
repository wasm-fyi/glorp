// ============================================================================
// WasmGC Compressed Allele-Exon Radix Trie & K-mer Seed Index
// ============================================================================

struct ExonTrieNode {
  edge : Bytes
  children : Array[ExonTrieNode]
  allele_ids : Array[Int] // non-empty at allele leaves / suffix terminals
}

struct ExonTrieIndex {
  exon_id : Int
  root : ExonTrieNode
  kmer_seeds : @hashmap.HashMap[Int, Array[Int]]
  node_count : Int
  compressed_edges : Int
}

struct LocusTrieBundle {
  locus_id : Int
  tries : Array[ExonTrieIndex] // Exon 2, 3, 4
}

fn common_prefix_len(a : Bytes, a_off : Int, b : Bytes, b_off : Int) -> Int {
  let rem_a = a.length() - a_off
  let rem_b = b.length() - b_off
  let limit = if rem_a < rem_b { rem_a } else { rem_b }
  let mut k = 0
  while k < limit && a[a_off + k] == b[b_off + k] {
    k = k + 1
  }
  k
}

fn slice_bytes(src : Bytes, start : Int, end : Int) -> Bytes {
  let buf = @buffer.Buffer(capacity=end - start)
  for i = start; i < end; i = i + 1 {
    buf.write_byte(src[i])
  }
  buf.to_bytes()
}

fn insert_exon_seq(
  node : ExonTrieNode,
  seq : Bytes,
  off : Int,
  allele_id : Int,
) -> Unit {
  if off >= seq.length() {
    node.allele_ids.push(allele_id)
    return
  }

  let first = seq[off]
  for i = 0; i < node.children.length(); i = i + 1 {
    let ch = node.children[i]
    if ch.edge.length() > 0 && ch.edge[0] == first {
      let lcp = common_prefix_len(ch.edge, 0, seq, off)
      if lcp == ch.edge.length() {
        insert_exon_seq(ch, seq, off + lcp, allele_id)
        return
      }
      // Split compressed radix edge at lcp
      let prefix = slice_bytes(ch.edge, 0, lcp)
      let suffix_old = slice_bytes(ch.edge, lcp, ch.edge.length())
      let old_child : ExonTrieNode = {
        edge: suffix_old,
        children: ch.children,
        allele_ids: ch.allele_ids,
      }
      let new_children : Array[ExonTrieNode] = Array::new(capacity=2)
      new_children.push(old_child)

      let rem_new = seq.length() - (off + lcp)
      if rem_new > 0 {
        let leaf : ExonTrieNode = {
          edge: slice_bytes(seq, off + lcp, seq.length()),
          children: Array::new(capacity=1),
          allele_ids: [allele_id],
        }
        new_children.push(leaf)
        node.children[i] = {
          edge: prefix,
          children: new_children,
          allele_ids: Array::new(capacity=1),
        }
      } else {
        node.children[i] = {
          edge: prefix,
          children: new_children,
          allele_ids: [allele_id],
        }
      }
      return
    }
  }

  // No matching child edge: insert new leaf
  let leaf : ExonTrieNode = {
    edge: slice_bytes(seq, off, seq.length()),
    children: Array::new(capacity=1),
    allele_ids: [allele_id],
  }
  node.children.push(leaf)
}

fn encode_kmer9(seq : Bytes, off : Int) -> Int {
  let mut k = 0
  for i = 0; i < 9; i = i + 1 {
    k = (k << 2) | base_code(seq[off + i])
  }
  k
}

fn add_seed_allele(
  map : @hashmap.HashMap[Int, Array[Int]],
  kmer : Int,
  allele_id : Int,
) -> Unit {
  match map.get(kmer) {
    Some(arr) => {
      for i = 0; i < arr.length(); i = i + 1 {
        if arr[i] == allele_id {
          return
        }
      }
      arr.push(allele_id)
    }
    None => map.set(kmer, [allele_id])
  }
}

/// Typed-function-reference DFS walker over the WasmGC ExonTrieNode tree
fn walk_exon_trie(
  node : ExonTrieNode,
  depth : Int,
  visitor : (ExonTrieNode, Int) -> UInt64,
) -> UInt64 {
  let mut acc = visitor(node, depth)
  for i = 0; i < node.children.length(); i = i + 1 {
    acc = mix64(acc, walk_exon_trie(node.children[i], depth + 1, visitor))
  }
  acc
}

fn build_exon_trie_index(
  alleles : Array[HlaAllele],
  exon_id : Int,
) -> ExonTrieIndex {
  let root : ExonTrieNode = {
    edge: b"",
    children: Array::new(capacity=4),
    allele_ids: Array::new(capacity=1),
  }
  let kmer_seeds : @hashmap.HashMap[Int, Array[Int]] = @hashmap.new()

  for i = 0; i < alleles.length(); i = i + 1 {
    let al = alleles[i]
    let seq = if exon_id == 2 {
      al.exon2
    } else if exon_id == 3 {
      al.exon3
    } else {
      al.exon4
    }
    insert_exon_seq(root, seq, 0, al.id)
    for p = 0; p + 9 <= seq.length(); p = p + 3 {
      add_seed_allele(kmer_seeds, encode_kmer9(seq, p), al.id)
    }
  }

  let nodes : Ref[Int] = { val: 0 }
  let edges : Ref[Int] = { val: 0 }
  fn count_fn(nd : ExonTrieNode, _d : Int) -> UInt64 {
    nodes.val = nodes.val + 1
    edges.val = edges.val + nd.edge.length()
    (nd.edge.length().to_uint64() << 16) | nd.allele_ids.length().to_uint64()
  }

  let _ = walk_exon_trie(root, 0, count_fn)
  {
    exon_id,
    root,
    kmer_seeds,
    node_count: nodes.val,
    compressed_edges: edges.val,
  }
}

fn build_locus_trie_bundle(panel : HlaLocusPanel) -> LocusTrieBundle {
  let tries = [
    build_exon_trie_index(panel.alleles, 2),
    build_exon_trie_index(panel.alleles, 3),
    build_exon_trie_index(panel.alleles, 4),
  ]
  { locus_id: panel.locus_id, tries }
}
