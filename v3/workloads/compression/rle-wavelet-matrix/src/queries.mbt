// ============================================================================
// Top-K Range Heavy Hitters via PriorityQueue + Consistency Verifier
// ============================================================================

priv struct WmNode {
  count : Int
  lvl : Int
  l : Int
  r : Int
  prefix : Int
} derive(Eq)

impl Compare for WmNode with compare(self : WmNode, other : WmNode) -> Int {
  if self.count != other.count {
    self.count - other.count
  } else if other.prefix != self.prefix {
    other.prefix - self.prefix
  } else {
    self.lvl - other.lvl
  }
}

fn WaveletMatrix::top_k(self : WaveletMatrix, l_in : Int, r_in : Int, k : Int) -> Array[(Int, Int)] {
  let out : Array[(Int, Int)] = []
  if l_in >= r_in || k <= 0 {
    return out
  }
  let pq : @priority_queue.PriorityQueue[WmNode] = @priority_queue.PriorityQueue([])
  pq.push({ count: r_in - l_in, lvl: 0, l: l_in, r: r_in, prefix: 0 })

  while out.length() < k {
    match pq.pop() {
      None => break
      Some(nd) => {
        if nd.lvl == self.sigma {
          out.push((nd.prefix, nd.count))
        } else {
          let bv = self.levels[nd.lvl]
          let z_l = bv.rank0(nd.l)
          let z_r = bv.rank0(nd.r)
          let c0 = z_r - z_l
          if c0 > 0 {
            pq.push({
              count: c0,
              lvl: nd.lvl + 1,
              l: z_l,
              r: z_r,
              prefix: nd.prefix << 1,
            })
          }
          let c1 = (nd.r - nd.l) - c0
          if c1 > 0 {
            let z_off = self.zeros[nd.lvl]
            pq.push({
              count: c1,
              lvl: nd.lvl + 1,
              l: z_off + (nd.l - z_l),
              r: z_off + (nd.r - z_r),
              prefix: (nd.prefix << 1) | 1,
            })
          }
        }
      }
    }
  }
  out
}
