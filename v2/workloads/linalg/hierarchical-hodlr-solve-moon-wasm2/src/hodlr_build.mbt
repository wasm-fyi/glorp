// Recursive HODLR binary cluster tree construction & O(n log n) matrix-vector multiplication

pub fn build_hodlr(
  pts : Array[Point2D],
  row_start : Int,
  size : Int,
  leaf_size : Int,
  eps : Double,
  max_rank : Int,
  kernel : (Point2D, Point2D, Int, Int) -> Double,
) -> HodlrNode {
  if size <= leaf_size {
    let dense = DenseMat::zeros(size, size)
    for i = 0; i < size; i = i + 1 {
      let gi = row_start + i
      let pi = pts[gi]
      for j = 0; j < size; j = j + 1 {
        let gj = row_start + j
        dense.set(i, j, kernel(pi, pts[gj], gi, gj))
      }
    }
    return Leaf({ row_start, size, dense, lu: LuFactor::empty() })
  }

  let mid = size / 2
  let n1 = mid
  let n2 = size - mid

  let left = build_hodlr(pts, row_start, n1, leaf_size, eps, max_rank, kernel)
  let right = build_hodlr(
    pts,
    row_start + n1,
    n2,
    leaf_size,
    eps,
    max_rank,
    kernel,
  )

  let (off12, _frob12) = aca_plus_compress(
    pts,
    row_start,
    n1,
    row_start + n1,
    n2,
    eps,
    max_rank,
    kernel,
  )
  let (off21, _frob21) = aca_plus_compress(
    pts,
    row_start + n1,
    n2,
    row_start,
    n1,
    eps,
    max_rank,
    kernel,
  )

  Internal({
    row_start,
    size,
    mid,
    left,
    right,
    off12,
    off21,
    w12: DenseMat::zeros(0, 0),
    w21: DenseMat::zeros(0, 0),
    cap_lu: LuFactor::empty(),
  })
}

/// Low-rank matvec y += U * (V^T * x)
fn lowrank_matvec_add(
  lr : LowRank,
  x : Array[Double],
  x_off : Int,
  y : Array[Double],
  y_off : Int,
) -> Unit {
  let r = lr.rank
  if r == 0 {
    return
  }
  let tmp = Array::make(r, 0.0)
  for j = 0; j < lr.cols; j = j + 1 {
    let xj = x[x_off + j]
    let base = j * r
    for k = 0; k < r; k = k + 1 {
      tmp[k] = tmp[k] + lr.v[base + k] * xj
    }
  }
  for i = 0; i < lr.rows; i = i + 1 {
    let mut sum = 0.0
    let base = i * r
    for k = 0; k < r; k = k + 1 {
      sum = sum + lr.u[base + k] * tmp[k]
    }
    y[y_off + i] = y[y_off + i] + sum
  }
}

fn hodlr_matvec_into(
  node : HodlrNode,
  x : Array[Double],
  y : Array[Double],
  offset : Int,
) -> Unit {
  match node {
    Leaf(leaf) => {
      let n = leaf.size
      for i = 0; i < n; i = i + 1 {
        let mut s = 0.0
        let row_base = i * n
        for j = 0; j < n; j = j + 1 {
          s = s + leaf.dense.data[row_base + j] * x[offset + j]
        }
        y[offset + i] = y[offset + i] + s
      }
    }
    Internal(blk) => {
      let n1 = blk.mid
      hodlr_matvec_into(blk.left, x, y, offset)
      hodlr_matvec_into(blk.right, x, y, offset + n1)
      lowrank_matvec_add(blk.off12, x, offset + n1, y, offset)
      lowrank_matvec_add(blk.off21, x, offset, y, offset + n1)
    }
  }
}

/// O(n log n) HODLR matrix-vector product y = H * x
pub fn hodlr_matvec(node : HodlrNode, x : Array[Double]) -> Array[Double] {
  let n = x.length()
  let y = Array::make(n, 0.0)
  hodlr_matvec_into(node, x, y, 0)
  y
}

/// Multi-value recursive statistics: (leaves, internals, total_rank, compressed_entries)
pub fn hodlr_stats(node : HodlrNode) -> (Int, Int, Int, Int) {
  match node {
    Leaf(leaf) => (1, 0, 0, leaf.size * leaf.size)
    Internal(blk) => {
      let (l1, i1, r1, e1) = hodlr_stats(blk.left)
      let (l2, i2, r2, e2) = hodlr_stats(blk.right)
      let my_r = blk.off12.rank + blk.off21.rank
      let my_e = (blk.off12.rows + blk.off12.cols) * blk.off12.rank +
        (blk.off21.rows + blk.off21.cols) * blk.off21.rank
      (l1 + l2, i1 + i2 + 1, r1 + r2 + my_r, e1 + e2 + my_e)
    }
  }
}
