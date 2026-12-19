// Deterministic corpus generators for Suffix Tree benchmarking

pub fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

pub fn build_dna_corpus(len : Int, seed : UInt64) -> Array[Int] {
  let rng : Ref[UInt64] = { val: seed }
  let bases = [65, 67, 71, 84] // A, C, G, T
  let motifs : Array[Array[Int]] = [
    [65, 67, 71, 84, 65, 67, 71, 84],
    [71, 71, 67, 65, 84, 65, 65, 67],
    [84, 65, 84, 65, 65, 65, 71, 67],
    [67, 67, 71, 71, 65, 84, 84, 65],
  ]
  let out : Array[Int] = Array(capacity=len + 1)
  while out.length() < len {
    let r = splitmix64(rng)
    if (r & 7UL) == 0UL && out.length() + 8 <= len {
      let m = motifs[(r >> 3).to_int() & 3]
      for j = 0; j < m.length(); j = j + 1 {
        out.push(m[j])
      }
    } else {
      out.push(bases[(r >> 4).to_int() & 3])
    }
  }
  out.push(36) // '$' unique sentinel < 'A'
  out
}

pub fn build_multi_doc_corpus(
  num_docs : Int,
  doc_len : Int,
  seed : UInt64,
) -> (Array[Int], Array[Int]) {
  let rng : Ref[UInt64] = { val: seed }
  let shared_motif = [65, 71, 67, 84, 65, 65, 84, 71, 67, 67, 84, 65, 71, 84]
  let text : Array[Int] = Array(capacity=num_docs * (doc_len + 1))
  let doc_ends : Array[Int] = Array(capacity=num_docs)

  for d = 0; d < num_docs; d = d + 1 {
    let insert_at = (doc_len / 3) + d * 17
    for i = 0; i < doc_len; i = i + 1 {
      if i >= insert_at && i < insert_at + shared_motif.length() {
        text.push(shared_motif[i - insert_at])
      } else {
        let r = splitmix64(rng)
        let ch = 65 + (r % 12UL).to_int()
        text.push(ch)
      }
    }
    text.push(256 + d) // unique sentinel per document
    doc_ends.push(text.length() - 1)
  }
  (text, doc_ends)
}
