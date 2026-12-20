// Core data structures for Cuppen Divide-and-Conquer Tridiagonal Eigensolver

priv struct SymTridiag {
  n : Int
  diag : Array[Double]    // length n
  offdiag : Array[Double] // length n - 1
}

priv enum DeflationState {
  Active
  DeflatedSmallZ
  DeflatedMerged
}

priv struct MergeTreeNode {
  size : Int
  split_idx : Int
  rho : Double
  active_count : Int
  deflated_count : Int
  secular_iters : Int
  deflation_mask : Array[DeflationState]
  secular_roots : Array[Double]
  left : MergeTreeNode?
  right : MergeTreeNode?
}

priv struct EigResult {
  evals : Array[Double] // ascending eigenvalues, length n
  q : Array[Double]     // row-major n x n orthogonal matrix Q
  tree : MergeTreeNode
}

priv struct DeflationPrep {
  d_sorted : Array[Double]
  q_perm : Array[Double] // n x n sorted columns
  active_d : Array[Double]
  active_z : Array[Double]
  active_cols : Array[Int]   // original column indices in [0..n)
  deflated_cols : Array[Int] // deflated column indices in [0..n)
  mask : Array[DeflationState]
  deflated_count : Int
}

fn hypot2(a : Double, b : Double) -> Double {
  let aa = a.abs()
  let bb = b.abs()
  if aa > bb {
    let r = bb / aa
    aa * (1.0 + r * r).sqrt()
  } else if bb > 0.0 {
    let r = aa / bb
    bb * (1.0 + r * r).sqrt()
  } else {
    0.0
  }
}

fn sign_as(a : Double, b : Double) -> Double {
  if b >= 0.0 { a.abs() } else { -a.abs() }
}
