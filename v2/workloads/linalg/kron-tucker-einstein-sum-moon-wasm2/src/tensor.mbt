// Dense N-dimensional tensor with row-major strides, strided index permutation,
// and blocked GEMM kernel.

pub struct Tensor {
  shape : Array[Int]
  strides : Array[Int]
  data : FixedArray[Double]
}

pub fn compute_strides(shape : Array[Int]) -> Array[Int] {
  let ndim = shape.length()
  let strides : Array[Int] = Array::make(ndim, 1)
  let mut acc = 1
  for i = ndim - 1; i >= 0; i = i - 1 {
    strides[i] = acc
    acc = acc * shape[i]
  }
  strides
}

pub fn numel(shape : Array[Int]) -> Int {
  let mut n = 1
  for i = 0; i < shape.length(); i = i + 1 {
    n = n * shape[i]
  }
  n
}

pub fn Tensor::new_seeded(shape : Array[Int], seed : UInt64) -> Tensor {
  let n = numel(shape)
  let data : FixedArray[Double] = FixedArray::make(n, 0.0)
  let mut s = seed
  for i = 0; i < n; i = i + 1 {
    s = s ^ (s >> 30)
    s = s * 0xBF58476D1CE4E5B9UL
    s = s ^ (s >> 27)
    s = s * 0x94D049BB133111EBUL
    s = s ^ (s >> 31)
    let unit = (s & 0xFFFFUL).to_double() / 65535.0
    data[i] = (unit - 0.5) * 1.4
  }
  { shape, strides: compute_strides(shape), data }
}

pub fn Tensor::zeros(shape : Array[Int]) -> Tensor {
  let n = numel(shape)
  { shape, strides: compute_strides(shape), data: FixedArray::make(n, 0.0) }
}

/// Permutes tensor axes according to `perm` (perm[new_axis] = old_axis)
/// using general multi-index strided iteration.
pub fn Tensor::permute(self : Tensor, perm : Array[Int]) -> Tensor {
  let ndim = self.shape.length()
  if ndim == 0 {
    return {
      shape: [],
      strides: [],
      data: FixedArray::make(1, self.data[0]),
    }
  }
  let mut is_identity = true
  for i = 0; i < ndim; i = i + 1 {
    if perm[i] != i {
      is_identity = false
    }
  }
  if is_identity {
    let n = self.data.length()
    let copy : FixedArray[Double] = FixedArray::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      copy[i] = self.data[i]
    }
    return {
      shape: self.shape.copy(),
      strides: self.strides.copy(),
      data: copy,
    }
  }

  let new_shape : Array[Int] = Array::make(ndim, 0)
  let mapped_strides : Array[Int] = Array::make(ndim, 0)
  for i = 0; i < ndim; i = i + 1 {
    let old_ax = perm[i]
    new_shape[i] = self.shape[old_ax]
    mapped_strides[i] = self.strides[old_ax]
  }
  let out_strides = compute_strides(new_shape)
  let total = numel(new_shape)
  let out_data : FixedArray[Double] = FixedArray::make(total, 0.0)
  let coords : Array[Int] = Array::make(ndim, 0)

  let mut src_off = 0
  for dst_off = 0; dst_off < total; dst_off = dst_off + 1 {
    out_data[dst_off] = self.data[src_off]
    // Increment multi-index coordinate from innermost axis
    let mut ax = ndim - 1
    while ax >= 0 {
      coords[ax] = coords[ax] + 1
      src_off = src_off + mapped_strides[ax]
      if coords[ax] < new_shape[ax] {
        break
      }
      src_off = src_off - coords[ax] * mapped_strides[ax]
      coords[ax] = 0
      ax = ax - 1
    }
  }

  { shape: new_shape, strides: out_strides, data: out_data }
}

/// Batched GEMM: C[b, m, n] = sum_{k} A[b, m, k] * B[b, k, n]
/// Uses 4x4 register-tiled micro-accumulation on the innermost loop.
pub fn batched_gemm(
  a : FixedArray[Double],
  b : FixedArray[Double],
  batch : Int,
  m : Int,
  k : Int,
  n : Int,
) -> FixedArray[Double] {
  let c : FixedArray[Double] = FixedArray::make(batch * m * n, 0.0)
  let stride_a = m * k
  let stride_b = k * n
  let stride_c = m * n

  for bi = 0; bi < batch; bi = bi + 1 {
    let a_base = bi * stride_a
    let b_base = bi * stride_b
    let c_base = bi * stride_c

    let mut i = 0
    while i + 3 < m {
      let row0 = a_base + i * k
      let row1 = row0 + k
      let row2 = row1 + k
      let row3 = row2 + k
      let crow0 = c_base + i * n
      let crow1 = crow0 + n
      let crow2 = crow1 + n
      let crow3 = crow2 + n
      for p = 0; p < k; p = p + 1 {
        let a0 = a[row0 + p]
        let a1 = a[row1 + p]
        let a2 = a[row2 + p]
        let a3 = a[row3 + p]
        let brow = b_base + p * n
        for j = 0; j < n; j = j + 1 {
          let bv = b[brow + j]
          c[crow0 + j] = c[crow0 + j] + a0 * bv
          c[crow1 + j] = c[crow1 + j] + a1 * bv
          c[crow2 + j] = c[crow2 + j] + a2 * bv
          c[crow3 + j] = c[crow3 + j] + a3 * bv
        }
      }
      i = i + 4
    }
    while i < m {
      let row = a_base + i * k
      let crow = c_base + i * n
      for p = 0; p < k; p = p + 1 {
        let av = a[row + p]
        let brow = b_base + p * n
        for j = 0; j < n; j = j + 1 {
          c[crow + j] = c[crow + j] + av * b[brow + j]
        }
      }
      i = i + 1
    }
  }
  c
}

pub fn Tensor::frobenius_norm(self : Tensor) -> Double {
  let mut s = 0.0
  for i = 0; i < self.data.length(); i = i + 1 {
    let v = self.data[i]
    s = s + v * v
  }
  s.sqrt()
}
