pub const KMER_K : Int = 15
pub const MINIMIZER_W : Int = 8

pub struct MinimizerHit {
  hash : UInt64
  rid : Int
  pos : Int
  strand : Int // 0 = fwd, 1 = rev
}

pub struct Anchor {
  rid : Int
  is_rev : Int // 0 = same strand, 1 = reverse strand
  ref_pos : Int
  query_pos : Int
  span : Int
}

/// Thomas Wang invertible 64-bit hash used in minimap2
fn hash64(key_in : UInt64, mask : UInt64) -> UInt64 {
  let mut key = ((key_in ^ 0xFFFFFFFFFFFFFFFFUL) + (key_in << 21)) & mask
  key = key ^ (key >> 24)
  key = ((key + (key << 3)) + (key << 8)) & mask
  key = key ^ (key >> 14)
  key = ((key + (key << 2)) + (key << 4)) & mask
  key = key ^ (key >> 28)
  key = (key + (key << 31)) & mask
  key
}

/// Extract (w, k)-minimizers using monotonic sliding window minimum
pub fn extract_minimizers(seq : FixedArray[Byte], len : Int, rid : Int) -> Array[MinimizerHit] {
  let out : Array[MinimizerHit] = []
  let mask = (1UL << (KMER_K * 2)) - 1UL
  let shift = (KMER_K - 1) * 2

  let buf_hash = FixedArray::make(MINIMIZER_W, 0xFFFFFFFFFFFFFFFFUL)
  let buf_pos = FixedArray::make(MINIMIZER_W, 0)
  let buf_strand = FixedArray::make(MINIMIZER_W, 0)

  let mut fwd = 0UL
  let mut rev = 0UL
  let mut buf_idx = 0
  let mut min_idx = 0
  let mut min_hash = 0xFFFFFFFFFFFFFFFFUL
  let mut valid_kmers = 0

  for i = 0; i < len; i = i + 1 {
    let b = (seq[i].to_int() & 3).to_uint64()
    fwd = ((fwd << 2) | b) & mask
    rev = (rev >> 2) | ((b ^ 3UL) << shift)

    if i >= KMER_K - 1 {
      let mut h = 0xFFFFFFFFFFFFFFFFUL
      let mut strand = 0
      if fwd != rev {
        let canon = if fwd < rev {
          strand = 0
          fwd
        } else {
          strand = 1
          rev
        }
        h = hash64(canon, mask)
      }

      buf_hash[buf_idx] = h
      buf_pos[buf_idx] = i
      buf_strand[buf_idx] = strand

      valid_kmers = valid_kmers + 1
      if h <= min_hash {
        if valid_kmers >= MINIMIZER_W && h < min_hash {
          // Emit previous window minimum if distinct
          if min_hash != 0xFFFFFFFFFFFFFFFFUL {
            ()
          }
        }
        min_hash = h
        min_idx = buf_idx
        if valid_kmers >= MINIMIZER_W && min_hash != 0xFFFFFFFFFFFFFFFFUL {
          out.push({
            hash: min_hash,
            rid,
            pos: buf_pos[min_idx],
            strand: buf_strand[min_idx],
          })
        }
      } else if buf_idx == min_idx {
        // Previous minimum just fell out of the window; rescan window
        min_hash = 0xFFFFFFFFFFFFFFFFUL
        for j = 0; j < MINIMIZER_W; j = j + 1 {
          if buf_hash[j] <= min_hash {
            min_hash = buf_hash[j]
            min_idx = j
          }
        }
        if valid_kmers >= MINIMIZER_W && min_hash != 0xFFFFFFFFFFFFFFFFUL {
          out.push({
            hash: min_hash,
            rid,
            pos: buf_pos[min_idx],
            strand: buf_strand[min_idx],
          })
        }
      } else if valid_kmers == MINIMIZER_W && min_hash != 0xFFFFFFFFFFFFFFFFUL {
        out.push({
          hash: min_hash,
          rid,
          pos: buf_pos[min_idx],
          strand: buf_strand[min_idx],
        })
      }

      buf_idx = (buf_idx + 1) % MINIMIZER_W
    }
  }
  out
}

pub fn sort_minimizer_hits(arr : Array[MinimizerHit]) -> Unit {
  arr.sort_by(fn(a, b) {
    if a.hash < b.hash {
      -1
    } else if a.hash > b.hash {
      1
    } else if a.rid != b.rid {
      a.rid - b.rid
    } else {
      a.pos - b.pos
    }
  })
}

/// Binary-search sorted reference minimizer index and collect collinear anchor candidates
pub fn collect_anchors(
  ref_idx : Array[MinimizerHit],
  query_hits : Array[MinimizerHit],
  query_len : Int,
) -> Array[Anchor] {
  let anchors : Array[Anchor] = []
  let n = ref_idx.length()
  if n == 0 {
    return anchors
  }

  for qi = 0; qi < query_hits.length(); qi = qi + 1 {
    let q = query_hits[qi]
    // Lower bound binary search for q.hash
    let mut lo = 0
    let mut hi = n
    while lo < hi {
      let mid = lo + ((hi - lo) >> 1)
      if ref_idx[mid].hash < q.hash {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo >= n || ref_idx[lo].hash != q.hash {
      continue
    }
    // Count occurrences to filter hyper-repetitive minimizers (occ > 12)
    let mut end = lo
    while end < n && ref_idx[end].hash == q.hash {
      end = end + 1
    }
    if end - lo > 12 {
      continue
    }
    for ri = lo; ri < end; ri = ri + 1 {
      let r = ref_idx[ri]
      let is_rev = if r.strand != q.strand { 1 } else { 0 }
      // For reverse-strand alignments, flip query coordinate so collinearity holds monotonically!
      let q_pos = if is_rev == 1 { query_len - 1 - q.pos } else { q.pos }
      anchors.push({
        rid: r.rid,
        is_rev,
        ref_pos: r.pos,
        query_pos: q_pos,
        span: KMER_K,
      })
    }
  }

  anchors.sort_by(fn(a, b) {
    if a.rid != b.rid {
      a.rid - b.rid
    } else if a.is_rev != b.is_rev {
      a.is_rev - b.is_rev
    } else if a.ref_pos != b.ref_pos {
      a.ref_pos - b.ref_pos
    } else {
      a.query_pos - b.query_pos
    }
  })
  anchors
}
