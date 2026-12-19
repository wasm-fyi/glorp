// Rong-Tan (2006) Jump Flooding Algorithm (JFA / 1+JFA) for 2D Euclidean
// Voronoi Diagrams and Signed Distance Fields using ping-pong packed int16x2
// nearest-seed coordinate buffers.

const EMPTY_SEED : Int = -1

fn pack_coord(x : Int, y : Int) -> Int {
  (x << 16) | (y & 0xFFFF)
}

fn unpack_coord(packed : Int) -> (Int, Int) {
  // Arithmetic right shift preserves sign if needed, coordinates are non-negative
  let x = packed >> 16
  let y = (packed << 16) >> 16
  (x, y)
}

pub struct JfaResult {
  coords : FixedArray[Int]
  dist2 : FixedArray[Int]
}

fn jfa_step(
  src : FixedArray[Int],
  dst : FixedArray[Int],
  w : Int,
  h : Int,
  step : Int,
) -> Unit {
  for y = 0; y < h; y = y + 1 {
    let row_off = y * w
    for x = 0; x < w; x = x + 1 {
      let mut best_packed = src[row_off + x]
      let mut best_d2 = 0x3FFFFFFF
      if best_packed != EMPTY_SEED {
        let (sx, sy) = unpack_coord(best_packed)
        let dx = x - sx
        let dy = y - sy
        best_d2 = dx * dx + dy * dy
      }

      for oy = -1; oy <= 1; oy = oy + 1 {
        let ny = y + oy * step
        if ny < 0 || ny >= h {
          continue
        }
        let nrow = ny * w
        for ox = -1; ox <= 1; ox = ox + 1 {
          if ox == 0 && oy == 0 {
            continue
          }
          let nx = x + ox * step
          if nx < 0 || nx >= w {
            continue
          }
          let cand = src[nrow + nx]
          if cand != EMPTY_SEED {
            let (sx, sy) = unpack_coord(cand)
            let dx = x - sx
            let dy = y - sy
            let d2 = dx * dx + dy * dy
            if d2 < best_d2 {
              best_d2 = d2
              best_packed = cand
            }
          }
        }
      }
      dst[row_off + x] = best_packed
    }
  }
}

pub fn run_jfa(
  w : Int,
  h : Int,
  seed_xs : Array[Int],
  seed_ys : Array[Int],
  one_plus_jfa : Bool,
) -> JfaResult {
  let n = w * h
  let mut buf_a = FixedArray::make(n, EMPTY_SEED)
  let mut buf_b = FixedArray::make(n, EMPTY_SEED)

  for i = 0; i < seed_xs.length(); i = i + 1 {
    let sx = seed_xs[i]
    let sy = seed_ys[i]
    if sx >= 0 && sx < w && sy >= 0 && sy < h {
      buf_a[sy * w + sx] = pack_coord(sx, sy)
    }
  }

  let max_dim = if w > h { w } else { h }
  let mut pow2 = 1
  while pow2 < max_dim {
    pow2 = pow2 << 1
  }

  if one_plus_jfa {
    jfa_step(buf_a, buf_b, w, h, 1)
    let tmp = buf_a
    buf_a = buf_b
    buf_b = tmp
  }

  let mut step = pow2 >> 1
  while step >= 1 {
    jfa_step(buf_a, buf_b, w, h, step)
    let tmp = buf_a
    buf_a = buf_b
    buf_b = tmp
    step = step >> 1
  }

  // Final refinement pass (JFA+1) reduces Voronoi corner quantization islands
  jfa_step(buf_a, buf_b, w, h, 1)
  let final_coords = buf_b

  let dist2 = FixedArray::make(n, 0)
  for y = 0; y < h; y = y + 1 {
    let row = y * w
    for x = 0; x < w; x = x + 1 {
      let c = final_coords[row + x]
      if c != EMPTY_SEED {
        let (sx, sy) = unpack_coord(c)
        let dx = x - sx
        let dy = y - sy
        dist2[row + x] = dx * dx + dy * dy
      } else {
        dist2[row + x] = 0x3FFFFFFF
      }
    }
  }
  { coords: final_coords, dist2 }
}

pub fn compute_sdf_from_mask(
  w : Int,
  h : Int,
  mask : FixedArray[Int],
) -> (FixedArray[Double], Int, Int) {
  let seed_xs : Array[Int] = []
  let seed_ys : Array[Int] = []
  let mut boundary_count = 0
  let mut interior_count = 0

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let m = mask[y * w + x]
      if m != 0 {
        interior_count = interior_count + 1
      }
      let mut is_boundary = false
      if x > 0 && mask[y * w + (x - 1)] != m {
        is_boundary = true
      } else if x + 1 < w && mask[y * w + (x + 1)] != m {
        is_boundary = true
      } else if y > 0 && mask[(y - 1) * w + x] != m {
        is_boundary = true
      } else if y + 1 < h && mask[(y + 1) * w + x] != m {
        is_boundary = true
      }
      if is_boundary {
        seed_xs.push(x)
        seed_ys.push(y)
        boundary_count = boundary_count + 1
      }
    }
  }

  let res = run_jfa(w, h, seed_xs, seed_ys, true)
  let sdf = FixedArray::make(w * h, 0.0)
  for i = 0; i < w * h; i = i + 1 {
    let d = res.dist2[i].to_double().sqrt()
    sdf[i] = if mask[i] != 0 { -d } else { d }
  }
  (sdf, boundary_count, interior_count)
}
