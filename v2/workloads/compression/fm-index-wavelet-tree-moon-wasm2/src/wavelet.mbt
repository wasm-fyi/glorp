// Pointer-based recursive WasmGC Wavelet Tree over RRR compressed bitvectors

pub enum WTNode {
  Empty
  Leaf(Int)
  Internal(RRRBitvec, Int, Int, Int, WTNode, WTNode) // bv, lo, mid, hi, left, right
}

pub fn wt_build(tbl : RRRTable, seq : Array[Int], lo : Int, hi : Int) -> WTNode {
  if seq.length() == 0 {
    return Empty
  }
  if lo == hi {
    return Leaf(lo)
  }
  let mid = (lo + hi) >> 1
  let bits = Array::make(seq.length(), 0)
  let left_seq : Array[Int] = Array(capacity=seq.length() / 2 + 1)
  let right_seq : Array[Int] = Array(capacity=seq.length() / 2 + 1)

  for i = 0; i < seq.length(); i = i + 1 {
    let c = seq[i]
    if c <= mid {
      bits[i] = 0
      left_seq.push(c)
    } else {
      bits[i] = 1
      right_seq.push(c)
    }
  }
  let bv = RRRBitvec::build(tbl, bits)
  let left = wt_build(tbl, left_seq, lo, mid)
  let right = wt_build(tbl, right_seq, mid + 1, hi)
  Internal(bv, lo, mid, hi, left, right)
}

/// Count occurrences of `sym` in `seq[0 .. pos)`
pub fn wt_rank(node : WTNode, sym : Int, pos : Int) -> Int {
  let mut cur = node
  let mut p = pos
  while p > 0 {
    match cur {
      Empty => return 0
      Leaf(c) => return if c == sym { p } else { 0 }
      Internal(bv, lo, mid, hi, left, right) => {
        if sym < lo || sym > hi {
          return 0
        }
        if sym <= mid {
          p = bv.rank0(p)
          cur = left
        } else {
          p = bv.rank1(p)
          cur = right
        }
      }
    }
  }
  0
}

/// Recover symbol at `seq[pos]`
pub fn wt_access(node : WTNode, pos : Int) -> Int {
  let mut cur = node
  let mut p = pos
  while true {
    match cur {
      Empty => return -1
      Leaf(c) => return c
      Internal(bv, _lo, _mid, _hi, left, right) => {
        let bit = bv.access(p)
        if bit == 0 {
          p = bv.rank0(p)
          cur = left
        } else {
          p = bv.rank1(p)
          cur = right
        }
      }
    }
  }
  -1
}

/// 2D Range Count & Visitor over [l .. r) x [sym_lo .. sym_hi], exercising typed-function-references
pub fn wt_range_count(
  node : WTNode,
  l : Int,
  r : Int,
  sym_lo : Int,
  sym_hi : Int,
  visitor : (Int, Int) -> Unit,
) -> Int {
  if l >= r {
    return 0
  }
  match node {
    Empty => 0
    Leaf(c) =>
      if c >= sym_lo && c <= sym_hi {
        let cnt = r - l
        visitor(c, cnt)
        cnt
      } else {
        0
      }
    Internal(bv, lo, mid, hi, left, right) => {
      if sym_hi < lo || sym_lo > hi {
        return 0
      }
      if lo >= sym_lo && hi <= sym_hi {
        let cnt = r - l
        visitor(lo, cnt)
        return cnt
      }
      let r1_l = bv.rank1(l)
      let r1_r = bv.rank1(r)
      let r0_l = l - r1_l
      let r0_r = r - r1_r
      let mut total = 0
      if sym_lo <= mid {
        total = total + wt_range_count(left, r0_l, r0_r, sym_lo, sym_hi, visitor)
      }
      if sym_hi > mid {
        total = total + wt_range_count(right, r1_l, r1_r, sym_lo, sym_hi, visitor)
      }
      total
    }
  }
}
