// Exact O(n log^2 n) HODLR direct factorization and O(n log n) hierarchical Woodbury solve

fn lowrank_u_to_dense(lr : LowRank) -> DenseMat {
  let d = DenseMat::zeros(lr.rows, lr.rank)
  for i = 0; i < lr.rows * lr.rank; i = i + 1 {
    d.data[i] = lr.u[i]
  }
  d
}

/// Bottom-up recursive HODLR direct factorization via block Sherman-Morrison-Woodbury
pub fn hodlr_factorize(node : HodlrNode) -> Unit {
  match node {
    Leaf(leaf) => leaf.lu = lu_factorize(leaf.dense)
    Internal(blk) => {
      hodlr_factorize(blk.left)
      hodlr_factorize(blk.right)

      let k1 = blk.off12.rank
      let k2 = blk.off21.rank

      // Solve W_12 = A_11^{-1} U_12  (n1 x k1) and W_21 = A_22^{-1} U_21  (n2 x k2)
      let u12_mat = lowrank_u_to_dense(blk.off12)
      let u21_mat = lowrank_u_to_dense(blk.off21)
      let w12 = hodlr_solve_mat(blk.left, u12_mat)
      let w21 = hodlr_solve_mat(blk.right, u21_mat)
      blk.w12 = w12
      blk.w21 = w21

      // Form (k1 + k2) x (k1 + k2) Woodbury capacitance matrix:
      //   C = [[ I_{k1},          V_12^T * W_21 ],
      //        [ V_21^T * W_12,   I_{k2}        ]]
      let kt = k1 + k2
      let cap = DenseMat::zeros(kt, kt)
      for i = 0; i < kt; i = i + 1 {
        cap.set(i, i, 1.0)
      }

      // Top-right block (k1 x k2): V_12^T (k1 x n2) * W_21 (n2 x k2)
      let n2 = blk.off12.cols
      for a = 0; a < k1; a = a + 1 {
        for b = 0; b < k2; b = b + 1 {
          let mut sum = 0.0
          for j = 0; j < n2; j = j + 1 {
            sum = sum + blk.off12.v[j * k1 + a] * w21.data[j * k2 + b]
          }
          cap.set(a, k1 + b, sum)
        }
      }

      // Bottom-left block (k2 x k1): V_21^T (k2 x n1) * W_12 (n1 x k1)
      let n1 = blk.off21.cols
      for a = 0; a < k2; a = a + 1 {
        for b = 0; b < k1; b = b + 1 {
          let mut sum = 0.0
          for j = 0; j < n1; j = j + 1 {
            sum = sum + blk.off21.v[j * k2 + a] * w12.data[j * k1 + b]
          }
          cap.set(k1 + a, b, sum)
        }
      }

      blk.cap_lu = lu_factorize(cap)
    }
  }
}

/// Multi-RHS solve A * X = B using factored HODLR tree
pub fn hodlr_solve_mat(node : HodlrNode, rhs : DenseMat) -> DenseMat {
  let nrhs = rhs.cols
  if nrhs == 0 {
    return DenseMat::zeros(rhs.rows, 0)
  }
  match node {
    Leaf(leaf) => lu_solve_mat(leaf.lu, rhs)
    Internal(blk) => {
      let n1 = blk.mid
      let n2 = blk.size - n1
      let k1 = blk.off12.rank
      let k2 = blk.off21.rank
      let kt = k1 + k2

      // Split B = [B_1; B_2]
      let b1 = DenseMat::zeros(n1, nrhs)
      for i = 0; i < n1 * nrhs; i = i + 1 {
        b1.data[i] = rhs.data[i]
      }
      let b2 = DenseMat::zeros(n2, nrhs)
      let off2 = n1 * nrhs
      for i = 0; i < n2 * nrhs; i = i + 1 {
        b2.data[i] = rhs.data[off2 + i]
      }

      // 1. Recursive subtree solves Z_1 = A_11^{-1} B_1, Z_2 = A_22^{-1} B_2
      let z1 = hodlr_solve_mat(blk.left, b1)
      let z2 = hodlr_solve_mat(blk.right, b2)

      if kt == 0 {
        let out = DenseMat::zeros(blk.size, nrhs)
        for i = 0; i < n1 * nrhs; i = i + 1 {
          out.data[i] = z1.data[i]
        }
        for i = 0; i < n2 * nrhs; i = i + 1 {
          out.data[off2 + i] = z2.data[i]
        }
        return out
      }

      // 2. Form R = [V_12^T * Z_2; V_21^T * Z_1]  (kt x nrhs)
      let r_mat = DenseMat::zeros(kt, nrhs)
      for a = 0; a < k1; a = a + 1 {
        for c = 0; c < nrhs; c = c + 1 {
          let mut sum = 0.0
          for j = 0; j < n2; j = j + 1 {
            sum = sum + blk.off12.v[j * k1 + a] * z2.data[j * nrhs + c]
          }
          r_mat.data[a * nrhs + c] = sum
        }
      }
      for a = 0; a < k2; a = a + 1 {
        for c = 0; c < nrhs; c = c + 1 {
          let mut sum = 0.0
          for j = 0; j < n1; j = j + 1 {
            sum = sum + blk.off21.v[j * k2 + a] * z1.data[j * nrhs + c]
          }
          r_mat.data[(k1 + a) * nrhs + c] = sum
        }
      }

      // 3. Solve capacitance system C * Y = R
      let y_mat = lu_solve_mat(blk.cap_lu, r_mat)

      // 4. Woodbury update: X_1 = Z_1 - W_12 * Y_1, X_2 = Z_2 - W_21 * Y_2
      let out = DenseMat::zeros(blk.size, nrhs)
      for i = 0; i < n1; i = i + 1 {
        for c = 0; c < nrhs; c = c + 1 {
          let mut s = z1.data[i * nrhs + c]
          let wbase = i * k1
          for a = 0; a < k1; a = a + 1 {
            s = s - blk.w12.data[wbase + a] * y_mat.data[a * nrhs + c]
          }
          out.data[i * nrhs + c] = s
        }
      }
      for i = 0; i < n2; i = i + 1 {
        for c = 0; c < nrhs; c = c + 1 {
          let mut s = z2.data[i * nrhs + c]
          let wbase = i * k2
          for a = 0; a < k2; a = a + 1 {
            s = s - blk.w21.data[wbase + a] * y_mat.data[(k1 + a) * nrhs + c]
          }
          out.data[off2 + i * nrhs + c] = s
        }
      }
      out
    }
  }
}

/// Single-RHS O(n log n) direct solve via factored HODLR tree
pub fn hodlr_solve_vec(node : HodlrNode, b : Array[Double]) -> Array[Double] {
  match node {
    Leaf(leaf) => lu_solve_vec(leaf.lu, b)
    Internal(blk) => {
      let n1 = blk.mid
      let n2 = blk.size - n1
      let k1 = blk.off12.rank
      let k2 = blk.off21.rank
      let kt = k1 + k2

      let b1 = Array::make(n1, 0.0)
      for i = 0; i < n1; i = i + 1 {
        b1[i] = b[i]
      }
      let b2 = Array::make(n2, 0.0)
      for i = 0; i < n2; i = i + 1 {
        b2[i] = b[n1 + i]
      }

      let z1 = hodlr_solve_vec(blk.left, b1)
      let z2 = hodlr_solve_vec(blk.right, b2)

      let x = Array::make(blk.size, 0.0)
      if kt == 0 {
        for i = 0; i < n1; i = i + 1 {
          x[i] = z1[i]
        }
        for i = 0; i < n2; i = i + 1 {
          x[n1 + i] = z2[i]
        }
        return x
      }

      let r_vec = Array::make(kt, 0.0)
      for a = 0; a < k1; a = a + 1 {
        let mut s = 0.0
        for j = 0; j < n2; j = j + 1 {
          s = s + blk.off12.v[j * k1 + a] * z2[j]
        }
        r_vec[a] = s
      }
      for a = 0; a < k2; a = a + 1 {
        let mut s = 0.0
        for j = 0; j < n1; j = j + 1 {
          s = s + blk.off21.v[j * k2 + a] * z1[j]
        }
        r_vec[k1 + a] = s
      }

      let y_vec = lu_solve_vec(blk.cap_lu, r_vec)

      for i = 0; i < n1; i = i + 1 {
        let mut s = z1[i]
        let wbase = i * k1
        for a = 0; a < k1; a = a + 1 {
          s = s - blk.w12.data[wbase + a] * y_vec[a]
        }
        x[i] = s
      }
      for i = 0; i < n2; i = i + 1 {
        let mut s = z2[i]
        let wbase = i * k2
        for a = 0; a < k2; a = a + 1 {
          s = s - blk.w21.data[wbase + a] * y_vec[k1 + a]
        }
        x[n1 + i] = s
      }
      x
    }
  }
}

/// Direct solve + iterative refinement against hodlr_matvec
pub fn hodlr_solve_refined(
  node : HodlrNode,
  b : Array[Double],
  steps : Int,
) -> Array[Double] {
  let x = hodlr_solve_vec(node, b)
  let n = b.length()
  for _s = 0; _s < steps; _s = _s + 1 {
    let hx = hodlr_matvec(node, x)
    let res = Array::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      res[i] = b[i] - hx[i]
    }
    let dx = hodlr_solve_vec(node, res)
    for i = 0; i < n; i = i + 1 {
      x[i] = x[i] + dx[i]
    }
  }
  x
}
