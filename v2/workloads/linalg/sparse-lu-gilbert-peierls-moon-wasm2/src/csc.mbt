// ============================================================================
// Compressed Sparse Column (CSC) Matrix & Ruiz Equilibration on WasmGC
// ============================================================================

pub struct CscMatrix {
  nrows : Int
  ncols : Int
  col_ptr : Array[Int]
  row_idx : Array[Int]
  values : Array[Double]
}

pub struct TripletBuilder {
  nrows : Int
  ncols : Int
  rows : Array[Int]
  cols : Array[Int]
  vals : Array[Double]
}

pub fn abs_f64(x : Double) -> Double {
  if x < 0.0 {
    -x
  } else {
    x
  }
}

pub fn max_f64(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

pub fn min_f64(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

pub fn TripletBuilder::new(nrows : Int, ncols : Int) -> TripletBuilder {
  { nrows, ncols, rows: [], cols: [], vals: [] }
}

pub fn TripletBuilder::add(
  self : TripletBuilder,
  row : Int,
  col : Int,
  val : Double,
) -> Unit {
  if row >= 0 && row < self.nrows && col >= 0 && col < self.ncols && val != 0.0 {
    self.rows.push(row)
    self.cols.push(col)
    self.vals.push(val)
  }
}

/// Converts accumulated triplets into a canonical sorted CSC matrix,
/// summing duplicate (row, col) entries and dropping exact numerical zeros.
pub fn TripletBuilder::to_csc(self : TripletBuilder) -> CscMatrix {
  let m = self.nrows
  let n = self.ncols
  let nnz_raw = self.rows.length()

  // Count entries per column
  let counts = Array::make(n, 0)
  for k = 0; k < nnz_raw; k = k + 1 {
    let c = self.cols[k]
    counts[c] = counts[c] + 1
  }

  let raw_ptr = Array::make(n + 1, 0)
  for j = 0; j < n; j = j + 1 {
    raw_ptr[j + 1] = raw_ptr[j] + counts[j]
  }

  let raw_rows = Array::make(nnz_raw, 0)
  let raw_vals = Array::make(nnz_raw, 0.0)
  let cursor = Array::make(n, 0)
  for j = 0; j < n; j = j + 1 {
    cursor[j] = raw_ptr[j]
  }
  for k = 0; k < nnz_raw; k = k + 1 {
    let c = self.cols[k]
    let pos = cursor[c]
    raw_rows[pos] = self.rows[k]
    raw_vals[pos] = self.vals[k]
    cursor[c] = pos + 1
  }

  // Sort each column by row index (insertion/shell sort) and sum duplicates
  let col_ptr = Array::make(n + 1, 0)
  let row_idx : Array[Int] = []
  let values : Array[Double] = []

  for j = 0; j < n; j = j + 1 {
    let lo = raw_ptr[j]
    let hi = raw_ptr[j + 1]
    let len = hi - lo
    // Shell sort on slice [lo, hi)
    let mut gap = len / 2
    while gap > 0 {
      for i = lo + gap; i < hi; i = i + 1 {
        let kr = raw_rows[i]
        let kv = raw_vals[i]
        let mut p = i
        while p >= lo + gap && raw_rows[p - gap] > kr {
          raw_rows[p] = raw_rows[p - gap]
          raw_vals[p] = raw_vals[p - gap]
          p = p - gap
        }
        raw_rows[p] = kr
        raw_vals[p] = kv
      }
      gap = gap / 2
    }

    col_ptr[j] = row_idx.length()
    let mut i = lo
    while i < hi {
      let r = raw_rows[i]
      let mut sum = raw_vals[i]
      i = i + 1
      while i < hi && raw_rows[i] == r {
        sum = sum + raw_vals[i]
        i = i + 1
      }
      if abs_f64(sum) > 1.0e-18 {
        row_idx.push(r)
        values.push(sum)
      }
    }
  }
  col_ptr[n] = row_idx.length()
  { nrows: m, ncols: n, col_ptr, row_idx, values }
}

pub fn CscMatrix::nnz(self : CscMatrix) -> Int {
  self.row_idx.length()
}

/// Computes exact sparse transpose A^T in CSC format with sorted row indices.
pub fn CscMatrix::transpose(self : CscMatrix) -> CscMatrix {
  let m = self.nrows
  let n = self.ncols
  let nnz = self.row_idx.length()
  let counts = Array::make(m, 0)
  for k = 0; k < nnz; k = k + 1 {
    counts[self.row_idx[k]] = counts[self.row_idx[k]] + 1
  }
  let col_ptr = Array::make(m + 1, 0)
  for i = 0; i < m; i = i + 1 {
    col_ptr[i + 1] = col_ptr[i] + counts[i]
  }
  let cursor = Array::make(m, 0)
  for i = 0; i < m; i = i + 1 {
    cursor[i] = col_ptr[i]
  }
  let row_idx = Array::make(nnz, 0)
  let values = Array::make(nnz, 0.0)
  // Iterating j in increasing order keeps row indices sorted automatically!
  for j = 0; j < n; j = j + 1 {
    for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
      let r = self.row_idx[p]
      let dst = cursor[r]
      row_idx[dst] = j
      values[dst] = self.values[p]
      cursor[r] = dst + 1
    }
  }
  { nrows: n, ncols: m, col_ptr, row_idx, values }
}

/// Builds the undirected structural adjacency graph of (A + A^T) with no self-loops
/// and no duplicate edges, used as the quotient-graph input for AMD column ordering.
pub fn CscMatrix::symmetrize_pattern(self : CscMatrix) -> Array[Array[Int]] {
  let n = self.ncols
  let at = self.transpose()
  let adj : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  let mark = Array::make(n, -1)

  for j = 0; j < n; j = j + 1 {
    let list = adj[j]
    mark[j] = j
    for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
      let r = self.row_idx[p]
      if mark[r] != j {
        mark[r] = j
        list.push(r)
      }
    }
    for p = at.col_ptr[j]; p < at.col_ptr[j + 1]; p = p + 1 {
      let r = at.row_idx[p]
      if mark[r] != j {
        mark[r] = j
        list.push(r)
      }
    }
  }
  adj
}

/// Returns column-permuted matrix A * Q where column k of result is column q[k] of A.
pub fn CscMatrix::permute_cols(self : CscMatrix, q : Array[Int]) -> CscMatrix {
  let n = self.ncols
  let col_ptr = Array::make(n + 1, 0)
  let row_idx : Array[Int] = []
  let values : Array[Double] = []
  for k = 0; k < n; k = k + 1 {
    col_ptr[k] = row_idx.length()
    let orig_col = q[k]
    for p = self.col_ptr[orig_col]; p < self.col_ptr[orig_col + 1]; p = p + 1 {
      row_idx.push(self.row_idx[p])
      values.push(self.values[p])
    }
  }
  col_ptr[n] = row_idx.length()
  { nrows: self.nrows, ncols: n, col_ptr, row_idx, values }
}

/// Sparse matrix-vector multiply y = A * x.
pub fn CscMatrix::spmv(self : CscMatrix, x : Array[Double]) -> Array[Double] {
  let y = Array::make(self.nrows, 0.0)
  for j = 0; j < self.ncols; j = j + 1 {
    let xj = x[j]
    if xj != 0.0 {
      for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
        let r = self.row_idx[p]
        y[r] = y[r] + self.values[p] * xj
      }
    }
  }
  y
}

/// Computes infinity norm ||A||_inf = max_i sum_j |A_{ij}|.
pub fn CscMatrix::inf_norm(self : CscMatrix) -> Double {
  let row_sums = Array::make(self.nrows, 0.0)
  for j = 0; j < self.ncols; j = j + 1 {
    for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
      let r = self.row_idx[p]
      row_sums[r] = row_sums[r] + abs_f64(self.values[p])
    }
  }
  let mut best = 0.0
  for i = 0; i < self.nrows; i = i + 1 {
    if row_sums[i] > best {
      best = row_sums[i]
    }
  }
  best
}

/// Computes 1-norm ||A||_1 = max_j sum_i |A_{ij}|.
pub fn CscMatrix::one_norm(self : CscMatrix) -> Double {
  let mut best = 0.0
  for j = 0; j < self.ncols; j = j + 1 {
    let mut s = 0.0
    for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
      s = s + abs_f64(self.values[p])
    }
    if s > best {
      best = s
    }
  }
  best
}

pub struct EquilibratedSystem {
  scaled_a : CscMatrix
  dr : Array[Double]
  dc : Array[Double]
}

/// Iterative Ruiz infinity-norm row/column equilibration: A_scaled = Dr * A * Dc.
/// Improves numerical conditioning before sparse LU without changing sparsity pattern.
pub fn CscMatrix::ruiz_equilibrate(
  self : CscMatrix,
  iters : Int,
) -> EquilibratedSystem {
  let m = self.nrows
  let n = self.ncols
  let dr = Array::make(m, 1.0)
  let dc = Array::make(n, 1.0)
  let vals = self.values.copy()

  for _step = 0; _step < iters; _step = _step + 1 {
    let rmax = Array::make(m, 0.0)
    let cmax = Array::make(n, 0.0)
    for j = 0; j < n; j = j + 1 {
      let mut cm = 0.0
      for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
        let av = abs_f64(vals[p])
        if av > cm {
          cm = av
        }
        let r = self.row_idx[p]
        if av > rmax[r] {
          rmax[r] = av
        }
      }
      cmax[j] = cm
    }

    let rscale = Array::make(m, 1.0)
    for i = 0; i < m; i = i + 1 {
      if rmax[i] > 1.0e-14 {
        let s = 1.0 / rmax[i].sqrt()
        rscale[i] = s
        dr[i] = dr[i] * s
      }
    }
    let cscale = Array::make(n, 1.0)
    for j = 0; j < n; j = j + 1 {
      if cmax[j] > 1.0e-14 {
        let s = 1.0 / cmax[j].sqrt()
        cscale[j] = s
        dc[j] = dc[j] * s
      }
    }

    for j = 0; j < n; j = j + 1 {
      let cs = cscale[j]
      for p = self.col_ptr[j]; p < self.col_ptr[j + 1]; p = p + 1 {
        let r = self.row_idx[p]
        vals[p] = vals[p] * rscale[r] * cs
      }
    }
  }

  let scaled_a : CscMatrix = {
    nrows: m,
    ncols: n,
    col_ptr: self.col_ptr.copy(),
    row_idx: self.row_idx.copy(),
    values: vals,
  }
  { scaled_a, dr, dc }
}
