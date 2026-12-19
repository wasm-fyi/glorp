pub struct CsrMatrix {
  n : Int
  nnz : Int
  row_ptr : FixedArray[Int]
  col_idx : FixedArray[Int]
  values : FixedArray[Double]
  diag : FixedArray[Double]
}

pub fn abs_f64(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

pub fn dot_vec(a : FixedArray[Double], b : FixedArray[Double], n : Int) -> Double {
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    sum = sum + a[i] * b[i]
  }
  sum
}

pub fn norm2_vec(a : FixedArray[Double], n : Int) -> Double {
  dot_vec(a, a, n).sqrt()
}

pub fn axpy_vec(alpha : Double, x : FixedArray[Double], y : FixedArray[Double], n : Int) -> Unit {
  for i = 0; i < n; i = i + 1 {
    y[i] = y[i] + alpha * x[i]
  }
}

pub fn copy_vec(src : FixedArray[Double], dst : FixedArray[Double], n : Int) -> Unit {
  for i = 0; i < n; i = i + 1 {
    dst[i] = src[i]
  }
}

pub fn scale_copy_vec(alpha : Double, src : FixedArray[Double], dst : FixedArray[Double], n : Int) -> Unit {
  for i = 0; i < n; i = i + 1 {
    dst[i] = alpha * src[i]
  }
}

pub fn zero_vec(x : FixedArray[Double], n : Int) -> Unit {
  for i = 0; i < n; i = i + 1 {
    x[i] = 0.0
  }
}

pub fn spmv(a : CsrMatrix, x : FixedArray[Double], y : FixedArray[Double]) -> Unit {
  let n = a.n
  for i = 0; i < n; i = i + 1 {
    let start = a.row_ptr[i]
    let end = a.row_ptr[i + 1]
    let mut sum = 0.0
    for k = start; k < end; k = k + 1 {
      sum = sum + a.values[k] * x[a.col_idx[k]]
    }
    y[i] = sum
  }
}

/// Projects vector `v` onto the orthogonal complement of `basis[0 ..< k]`
/// using two passes of Modified Gram-Schmidt for machine-precision orthogonality.
pub fn orthogonalize_against(
  v : FixedArray[Double],
  basis : FixedArray[FixedArray[Double]],
  k : Int,
  n : Int
) -> Unit {
  for _pass = 0; _pass < 2; _pass = _pass + 1 {
    for j = 0; j < k; j = j + 1 {
      let c = dot_vec(v, basis[j], n)
      axpy_vec(-c, basis[j], v, n)
    }
  }
}

/// Builds a 2D discrete Schrodinger operator (-Delta + V(x,y)) on an nx * ny grid.
pub fn build_schrodinger_2d(nx : Int, ny : Int, kx : Double, ky : Double, v_scale : Double) -> CsrMatrix {
  let n = nx * ny
  let max_nnz = 5 * n
  let row_ptr = FixedArray::make(n + 1, 0)
  let col_idx = FixedArray::make(max_nnz, 0)
  let values = FixedArray::make(max_nnz, 0.0)
  let diag = FixedArray::make(n, 0.0)

  let mut ptr = 0
  for j = 0; j < ny; j = j + 1 {
    for i = 0; i < nx; i = i + 1 {
      let row = j * nx + i
      row_ptr[row] = ptr

      let fx = (i + 1).to_double() / (nx + 1).to_double()
      let fy = (j + 1).to_double() / (ny + 1).to_double()
      let pot = v_scale * (fx * fx + 1.3 * fy * fy + 0.25 * fx * fy)
      let d = 2.0 * kx + 2.0 * ky + pot

      if j > 0 {
        col_idx[ptr] = row - nx
        values[ptr] = -ky
        ptr = ptr + 1
      }
      if i > 0 {
        col_idx[ptr] = row - 1
        values[ptr] = -kx
        ptr = ptr + 1
      }
      col_idx[ptr] = row
      values[ptr] = d
      diag[row] = d
      ptr = ptr + 1
      if i + 1 < nx {
        col_idx[ptr] = row + 1
        values[ptr] = -kx
        ptr = ptr + 1
      }
      if j + 1 < ny {
        col_idx[ptr] = row + nx
        values[ptr] = -ky
        ptr = ptr + 1
      }
    }
  }
  row_ptr[n] = ptr
  { n, nnz: ptr, row_ptr, col_idx, values, diag }
}

/// Builds a 9-point coupled stiffness + graded potential operator on an nx * ny grid.
pub fn build_nine_point_2d(nx : Int, ny : Int, diag_shift : Double) -> CsrMatrix {
  let n = nx * ny
  let max_nnz = 9 * n
  let row_ptr = FixedArray::make(n + 1, 0)
  let col_idx = FixedArray::make(max_nnz, 0)
  let values = FixedArray::make(max_nnz, 0.0)
  let diag = FixedArray::make(n, 0.0)

  let mut ptr = 0
  for j = 0; j < ny; j = j + 1 {
    for i = 0; i < nx; i = i + 1 {
      let row = j * nx + i
      row_ptr[row] = ptr

      let fx = i.to_double() / nx.to_double()
      let fy = j.to_double() / ny.to_double()
      let d = diag_shift + 2.8 * fx + 1.9 * fy + 0.35 * ((i * 3 + j * 5) % 7).to_double() / 7.0

      for dj = -1; dj <= 1; dj = dj + 1 {
        let nj = j + dj
        if nj < 0 || nj >= ny {
          continue
        }
        for di = -1; di <= 1; di = di + 1 {
          let ni = i + di
          if ni < 0 || ni >= nx {
            continue
          }
          let col = nj * nx + ni
          if di == 0 && dj == 0 {
            col_idx[ptr] = col
            values[ptr] = d
            diag[row] = d
            ptr = ptr + 1
          } else if di == 0 || dj == 0 {
            col_idx[ptr] = col
            values[ptr] = -0.65
            ptr = ptr + 1
          } else {
            col_idx[ptr] = col
            values[ptr] = -0.18
            ptr = ptr + 1
          }
        }
      }
    }
  }
  row_ptr[n] = ptr
  { n, nnz: ptr, row_ptr, col_idx, values, diag }
}
