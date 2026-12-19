///|
/// Vorbis Residue-0 partitioned VQ codebook decoder + IMDCT synthesis.
pub fn decode_residue0(
  br : BitReader,
  books : Array[Codebook],
  class_book : Codebook,
  res_books : Array[Int],
  part_size : Int,
  n_spec : Int,
  out_spec : FixedArray[Double],
) -> Unit {
  for i = 0; i < n_spec; i = i + 1 {
    out_spec[i] = 0.0
  }
  let n_parts = n_spec / part_size
  let classes = FixedArray::make(n_parts, 0)
  let class_words = class_book.dim
  let num_classes = 4

  // Pass 0..2 multistage VQ refinement
  for pass = 0; pass < 3; pass = pass + 1 {
    let mut part = 0
    while part < n_parts {
      if pass == 0 {
        let mut temp = br.read_huff(class_book.tree)
        if temp < 0 { temp = 0 }
        let mut j = class_words - 1
        while j >= 0 {
          if part + j < n_parts {
            classes[part + j] = temp % num_classes
          }
          temp = temp / num_classes
          j = j - 1
        }
      }
      let mut cw = 0
      while cw < class_words && part < n_parts {
        let vq_cls = classes[part]
        let book_idx = res_books[vq_cls * 3 + pass]
        if book_idx >= 0 {
          let cb = books[book_idx]
          let base = part * part_size
          let mut k = 0
          while k < part_size {
            let sym = br.read_huff(cb.tree)
            if sym >= 0 {
              let lut_off = sym * cb.dim
              for d = 0; d < cb.dim; d = d + 1 {
                if base + k + d < n_spec {
                  out_spec[base + k + d] = out_spec[base + k + d] + cb.vq_lut[lut_off + d]
                }
              }
            }
            k = k + cb.dim
          }
        }
        part = part + 1
        cw = cw + 1
      }
    }
  }
}

///|
/// Vorbis slope-shaped window applied via typed function reference dispatch.
pub fn apply_vorbis_window(buf : FixedArray[Double], n : Int, scale_mode : Int) -> Unit {
  let half = n / 2
  let pi = 3.14159265358979323846
  let gain = if scale_mode == 0 { 1.0 } else { 0.85 }
  for i = 0; i < half; i = i + 1 {
    let s = @math.sin(pi * (i.to_double() + 0.5) / n.to_double())
    let w = @math.sin(0.5 * pi * s * s) * gain
    buf[i] = buf[i] * w
    buf[n - 1 - i] = buf[n - 1 - i] * w
  }
}

///|
/// Direct Type-IV IMDCT converting N/2 spectral coefficients to N time-domain samples.
pub fn imdct_vorbis(spec : FixedArray[Double], n : Int, time_out : FixedArray[Double]) -> Unit {
  let half = n / 2
  let pi = 3.14159265358979323846
  let n_f = n.to_double()
  let shift = (half.to_double() + 1.0) * 0.5
  let inv_n = 2.0 / n_f
  for i = 0; i < n; i = i + 1 {
    let ni = i.to_double() + 0.5 + shift
    let mut acc = 0.0
    for k = 0; k < half; k = k + 1 {
      let angle = (pi / n_f) * ni * (k.to_double() + 0.5)
      acc = acc + spec[k] * @math.cos(angle)
    }
    time_out[i] = acc * inv_n
  }
}
