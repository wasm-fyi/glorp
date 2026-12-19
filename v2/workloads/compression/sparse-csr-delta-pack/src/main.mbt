fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn build_stencil_csr(grid : Int) -> CsrMatrix {
  let n = grid * grid
  let row_ptr = FixedArray::make(n + 1, 0)
  let cols_buf : Array[Int] = []
  let vals_buf : Array[Int64] = []

  for gy = 0; gy < grid; gy = gy + 1 {
    for gx = 0; gx < grid; gx = gx + 1 {
      let r = gy * grid + gx
      row_ptr[r] = cols_buf.length()
      // Sorted column insertions for 9-point stencil
      for dy = -1; dy <= 1; dy = dy + 1 {
        let ny = gy + dy
        if ny < 0 || ny >= grid {
          continue
        }
        for dx = -1; dx <= 1; dx = dx + 1 {
          let nx = gx + dx
          if nx < 0 || nx >= grid {
            continue
          }
          let c = ny * grid + nx
          cols_buf.push(c)
          let w : Int64 = if dx == 0 && dy == 0 {
            16L
          } else if dx == 0 || dy == 0 {
            -3L
          } else {
            -1L
          }
          vals_buf.push(w)
        }
      }
    }
  }
  row_ptr[n] = cols_buf.length()

  let col_idx = FixedArray::make(cols_buf.length(), 0)
  let vals = FixedArray::make(vals_buf.length(), 0L)
  for i = 0; i < cols_buf.length(); i = i + 1 {
    col_idx[i] = cols_buf[i]
    vals[i] = vals_buf[i]
  }
  { rows: n, cols: n, row_ptr, col_idx, vals }
}

fn build_block_graph_csr(n : Int) -> CsrMatrix {
  let row_ptr = FixedArray::make(n + 1, 0)
  let cols_buf : Array[Int] = []
  let vals_buf : Array[Int64] = []

  for r = 0; r < n; r = r + 1 {
    row_ptr[r] = cols_buf.length()
    let block_base = (r / 16) * 16
    // Local community edges + deterministic long-range shortcut
    let shortcut = (r * 37 + 13) % n
    let mut added_shortcut = false
    for c = block_base; c < block_base + 16 && c < n; c = c + 1 {
      if ((r ^ c) & 1) == 0 || c == r {
        if !added_shortcut && shortcut < c {
          cols_buf.push(shortcut)
          vals_buf.push(2L)
          added_shortcut = true
        }
        if c == shortcut {
          added_shortcut = true
        }
        cols_buf.push(c)
        vals_buf.push(((r + c) % 7 + 1).to_int64())
      }
    }
    if !added_shortcut {
      // Append only if strictly larger than last column in row
      let start = row_ptr[r]
      if cols_buf.length() == start || shortcut > cols_buf[cols_buf.length() - 1] {
        cols_buf.push(shortcut)
        vals_buf.push(2L)
      }
    }
  }
  row_ptr[n] = cols_buf.length()

  let col_idx = FixedArray::make(cols_buf.length(), 0)
  let vals = FixedArray::make(vals_buf.length(), 0L)
  for i = 0; i < cols_buf.length(); i = i + 1 {
    col_idx[i] = cols_buf[i]
    vals[i] = vals_buf[i]
  }
  { rows: n, cols: n, row_ptr, col_idx, vals }
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let mats : Array[CsrMatrix] = [
    build_stencil_csr(24),
    build_block_graph_csr(512),
  ]

  for m = 0; m < mats.length(); m = m + 1 {
    let mat = mats[m]
    let packed = pack_csr_deltas(mat)
    h = fnv1a_u64(h, packed.word_len.to_uint64())
    for i = 0; i < packed.word_len; i = i + 1 {
      h = fnv1a_u64(h, packed.bitstream[i])
    }

    let unpacked = unpack_csr_deltas(packed)
    let nnz = mat.row_ptr[mat.rows]
    for r = 0; r <= mat.rows; r = r + 1 {
      if mat.row_ptr[r] != unpacked.row_ptr[r] {
        return 0xDEAD0001UL
      }
    }
    for k = 0; k < nnz; k = k + 1 {
      if mat.col_idx[k] != unpacked.col_idx[k] {
        return 0xDEAD0002UL
      }
    }

    let x = FixedArray::make(mat.cols, 0L)
    for i = 0; i < mat.cols; i = i + 1 {
      x[i] = ((i * 13 + 7) % 97 - 48).to_int64()
    }
    let y1 = csr_spmv(mat, x)
    let y2 = csr_spmv(unpacked, x)
    for r = 0; r < mat.rows; r = r + 1 {
      if y1[r] != y2[r] {
        return 0xDEAD0003UL
      }
      h = fnv1a_u64(h, y2[r].reinterpret_as_uint64())
    }
  }

  h
}
