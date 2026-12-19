pub struct CsrMatrix {
  rows : Int
  cols : Int
  row_ptr : FixedArray[Int]
  col_idx : FixedArray[Int]
  vals : FixedArray[Int64]
}

pub struct PackedCsr {
  rows : Int
  cols : Int
  row_nnz : FixedArray[Int]
  row_bits : FixedArray[Int]
  row_bit_off : FixedArray[Int]
  bitstream : FixedArray[UInt64]
  word_len : Int
  vals : FixedArray[Int64]
}

fn bit_width(v : Int) -> Int {
  let mut x = v
  let mut b = 0
  while x > 0 {
    b = b + 1
    x = x >> 1
  }
  b
}

pub fn pack_csr_deltas(mat : CsrMatrix) -> PackedCsr {
  let rows = mat.rows
  let row_nnz = FixedArray::make(rows, 0)
  let row_bits = FixedArray::make(rows, 0)
  let row_bit_off = FixedArray::make(rows, 0)

  let mut total_bits = 0
  for r = 0; r < rows; r = r + 1 {
    let start = mat.row_ptr[r]
    let end = mat.row_ptr[r + 1]
    let nnz = end - start
    row_nnz[r] = nnz
    row_bit_off[r] = total_bits

    if nnz > 0 {
      let mut max_d = mat.col_idx[start]
      for k = start + 1; k < end; k = k + 1 {
        let d = mat.col_idx[k] - mat.col_idx[k - 1] - 1
        if d > max_d {
          max_d = d
        }
      }
      let bw = bit_width(max_d)
      row_bits[r] = bw
      total_bits = total_bits + nnz * bw
    }
  }

  let word_len = (total_bits + 63) / 64 + 1
  let bitstream = FixedArray::make(word_len, 0UL)

  for r = 0; r < rows; r = r + 1 {
    let start = mat.row_ptr[r]
    let nnz = row_nnz[r]
    let bw = row_bits[r]
    if nnz == 0 || bw == 0 {
      continue
    }
    let mut bit_pos = row_bit_off[r]
    for k = 0; k < nnz; k = k + 1 {
      let idx = start + k
      let delta = if k == 0 {
        mat.col_idx[idx]
      } else {
        mat.col_idx[idx] - mat.col_idx[idx - 1] - 1
      }
      let w_idx = bit_pos >> 6
      let shift = bit_pos & 63
      let v = delta.to_uint64()
      bitstream[w_idx] = bitstream[w_idx] | (v << shift)
      if shift + bw > 64 {
        bitstream[w_idx + 1] = bitstream[w_idx + 1] | (v >> (64 - shift))
      }
      bit_pos = bit_pos + bw
    }
  }

  let total_nnz = mat.row_ptr[rows]
  let vals_copy = FixedArray::make(total_nnz, 0L)
  FixedArray::unsafe_blit(vals_copy, 0, mat.vals, 0, total_nnz)

  {
    rows,
    cols: mat.cols,
    row_nnz,
    row_bits,
    row_bit_off,
    bitstream,
    word_len,
    vals: vals_copy,
  }
}

pub fn unpack_csr_deltas(packed : PackedCsr) -> CsrMatrix {
  let rows = packed.rows
  let row_ptr = FixedArray::make(rows + 1, 0)
  let mut total_nnz = 0
  for r = 0; r < rows; r = r + 1 {
    row_ptr[r] = total_nnz
    total_nnz = total_nnz + packed.row_nnz[r]
  }
  row_ptr[rows] = total_nnz

  let col_idx = FixedArray::make(total_nnz, 0)
  for r = 0; r < rows; r = r + 1 {
    let start = row_ptr[r]
    let nnz = packed.row_nnz[r]
    let bw = packed.row_bits[r]
    let mut prev_col = -1
    if bw == 0 {
      for k = 0; k < nnz; k = k + 1 {
        let col = if k == 0 { 0 } else { prev_col + 1 }
        col_idx[start + k] = col
        prev_col = col
      }
    } else {
      let mask = (1UL << bw) - 1UL
      let mut bit_pos = packed.row_bit_off[r]
      for k = 0; k < nnz; k = k + 1 {
        let w_idx = bit_pos >> 6
        let shift = bit_pos & 63
        let mut raw = packed.bitstream[w_idx] >> shift
        if shift + bw > 64 {
          raw = raw | (packed.bitstream[w_idx + 1] << (64 - shift))
        }
        let delta = (raw & mask).to_int()
        let col = if k == 0 { delta } else { prev_col + 1 + delta }
        col_idx[start + k] = col
        prev_col = col
        bit_pos = bit_pos + bw
      }
    }
  }

  let vals_copy = FixedArray::make(total_nnz, 0L)
  FixedArray::unsafe_blit(vals_copy, 0, packed.vals, 0, total_nnz)
  { rows, cols: packed.cols, row_ptr, col_idx, vals: vals_copy }
}

pub fn csr_spmv(mat : CsrMatrix, x : FixedArray[Int64]) -> FixedArray[Int64] {
  let y = FixedArray::make(mat.rows, 0L)
  for r = 0; r < mat.rows; r = r + 1 {
    let start = mat.row_ptr[r]
    let end = mat.row_ptr[r + 1]
    let mut acc = 0L
    for k = start; k < end; k = k + 1 {
      acc = acc + mat.vals[k] * x[mat.col_idx[k]]
    }
    y[r] = acc
  }
  y
}
