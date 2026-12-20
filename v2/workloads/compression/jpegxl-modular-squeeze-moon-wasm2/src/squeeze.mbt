// Reversible YCoCg-R Color Transform & Multi-Scale 2D Haar Squeeze Transform (JPEG-XL Modular)

pub struct SqueezeStep {
  horizontal : Bool
  w : Int // active LL region width before squeeze
  h : Int // active LL region height before squeeze
}

pub fn ycocgr_forward(planes : Array[Array[Int]], len : Int) -> Unit {
  let r = planes[0]
  let g = planes[1]
  let b = planes[2]
  for i = 0; i < len; i = i + 1 {
    let rv = r[i]
    let gv = g[i]
    let bv = b[i]
    let co = rv - bv
    let t = bv + (co >> 1)
    let cg = gv - t
    let y = t + (cg >> 1)
    r[i] = y
    g[i] = co
    b[i] = cg
  }
}

pub fn ycocgr_inverse(planes : Array[Array[Int]], len : Int) -> Unit {
  let p0 = planes[0]
  let p1 = planes[1]
  let p2 = planes[2]
  for i = 0; i < len; i = i + 1 {
    let y = p0[i]
    let co = p1[i]
    let cg = p2[i]
    let t = y - (cg >> 1)
    let gv = cg + t
    let bv = t - (co >> 1)
    let rv = bv + co
    p0[i] = rv
    p1[i] = gv
    p2[i] = bv
  }
}

fn horiz_squeeze_plane(plane : Array[Int], stride : Int, w : Int, h : Int) -> Unit {
  let avg_w = (w + 1) >> 1
  let row_tmp = Array::make(w, 0)
  for y = 0; y < h; y = y + 1 {
    let base = y * stride
    let pairs = w >> 1
    for x = 0; x < pairs; x = x + 1 {
      let a = plane[base + x * 2]
      let b = plane[base + x * 2 + 1]
      let avg = (a + b) >> 1
      let diff = a - b
      row_tmp[x] = avg
      row_tmp[avg_w + x] = diff
    }
    if (w & 1) != 0 {
      row_tmp[avg_w - 1] = plane[base + w - 1]
    }
    for x = 0; x < w; x = x + 1 {
      plane[base + x] = row_tmp[x]
    }
  }
}

fn horiz_unsqueeze_plane(plane : Array[Int], stride : Int, w : Int, h : Int) -> Unit {
  let avg_w = (w + 1) >> 1
  let row_tmp = Array::make(w, 0)
  for y = 0; y < h; y = y + 1 {
    let base = y * stride
    let pairs = w >> 1
    for x = 0; x < pairs; x = x + 1 {
      let avg = plane[base + x]
      let diff = plane[base + avg_w + x]
      let a = avg + ((diff + 1) >> 1)
      let b = a - diff
      row_tmp[x * 2] = a
      row_tmp[x * 2 + 1] = b
    }
    if (w & 1) != 0 {
      row_tmp[w - 1] = plane[base + avg_w - 1]
    }
    for x = 0; x < w; x = x + 1 {
      plane[base + x] = row_tmp[x]
    }
  }
}

fn vert_squeeze_plane(plane : Array[Int], stride : Int, w : Int, h : Int) -> Unit {
  let avg_h = (h + 1) >> 1
  let col_tmp = Array::make(h, 0)
  for x = 0; x < w; x = x + 1 {
    let pairs = h >> 1
    for y = 0; y < pairs; y = y + 1 {
      let a = plane[(y * 2) * stride + x]
      let b = plane[(y * 2 + 1) * stride + x]
      let avg = (a + b) >> 1
      let diff = a - b
      col_tmp[y] = avg
      col_tmp[avg_h + y] = diff
    }
    if (h & 1) != 0 {
      col_tmp[avg_h - 1] = plane[(h - 1) * stride + x]
    }
    for y = 0; y < h; y = y + 1 {
      plane[y * stride + x] = col_tmp[y]
    }
  }
}

fn vert_unsqueeze_plane(plane : Array[Int], stride : Int, w : Int, h : Int) -> Unit {
  let avg_h = (h + 1) >> 1
  let col_tmp = Array::make(h, 0)
  for x = 0; x < w; x = x + 1 {
    let pairs = h >> 1
    for y = 0; y < pairs; y = y + 1 {
      let avg = plane[y * stride + x]
      let diff = plane[(avg_h + y) * stride + x]
      let a = avg + ((diff + 1) >> 1)
      let b = a - diff
      col_tmp[y * 2] = a
      col_tmp[y * 2 + 1] = b
    }
    if (h & 1) != 0 {
      col_tmp[h - 1] = plane[(avg_h - 1) * stride + x]
    }
    for y = 0; y < h; y = y + 1 {
      plane[y * stride + x] = col_tmp[y]
    }
  }
}

/// Multi-scale pyramidal Haar Squeeze returning the exact forward step list
pub fn squeeze_forward(
  planes : Array[Array[Int]],
  w : Int,
  h : Int,
  min_size : Int,
) -> Array[SqueezeStep] {
  let steps : Array[SqueezeStep] = Array(capacity=16)
  let mut cw = w
  let mut ch = h
  while cw > min_size || ch > min_size {
    if cw >= ch && cw > min_size {
      steps.push({ horizontal: true, w: cw, h: ch })
      for c = 0; c < planes.length(); c = c + 1 {
        horiz_squeeze_plane(planes[c], w, cw, ch)
      }
      cw = (cw + 1) >> 1
    } else if ch > min_size {
      steps.push({ horizontal: false, w: cw, h: ch })
      for c = 0; c < planes.length(); c = c + 1 {
        vert_squeeze_plane(planes[c], w, cw, ch)
      }
      ch = (ch + 1) >> 1
    } else {
      break
    }
  }
  steps
}

pub fn squeeze_inverse(
  planes : Array[Array[Int]],
  stride : Int,
  steps : Array[SqueezeStep],
) -> Unit {
  for i = steps.length() - 1; i >= 0; i = i - 1 {
    let st = steps[i]
    for c = 0; c < planes.length(); c = c + 1 {
      if st.horizontal {
        horiz_unsqueeze_plane(planes[c], stride, st.w, st.h)
      } else {
        vert_unsqueeze_plane(planes[c], stride, st.w, st.h)
      }
    }
  }
}
