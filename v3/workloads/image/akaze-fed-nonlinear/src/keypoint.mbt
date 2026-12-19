priv struct Keypoint {
  x : Double
  y : Double
  size : Double
  angle : Double
  response : Double
  octave : Int
  level_idx : Int
  desc : FixedArray[UInt64] // 8 x 64-bit = 512-bit packed M-LDB descriptor
}

priv struct KpCandidate {
  x : Double
  y : Double
  size : Double
  response : Double
  octave : Int
  level_idx : Int
} derive(Eq)

impl Compare for KpCandidate with compare(self, other) {
  if self.response < other.response {
    -1
  } else if self.response > other.response {
    1
  } else {
    0
  }
}

fn detect_keypoints(pyr : NonlinearPyramid, thresh : Double, max_kps : Int) -> Array[Keypoint] {
  let pq : @priority_queue.PriorityQueue[KpCandidate] = @priority_queue.PriorityQueue([])
  let nlevels = pyr.levels.length()

  for li = 0; li < nlevels; li = li + 1 {
    let cur = pyr.levels[li]
    let w = cur.hessian.w
    let h = cur.hessian.h
    let border = cur.sigma_size + 2
    let scale = (1 << cur.octave).to_double()

    for y = border; y < h - border; y = y + 1 {
      for x = border; x < w - border; x = x + 1 {
        let v = cur.hessian.at(x, y)
        if v <= thresh {
          continue
        }
        // 3x3 spatial non-maximum suppression
        let mut is_max = true
        for dy = -1; dy <= 1 && is_max; dy = dy + 1 {
          for dx = -1; dx <= 1; dx = dx + 1 {
            if dx == 0 && dy == 0 { continue }
            if cur.hessian.at(x + dx, y + dy) >= v {
              is_max = false
              break
            }
          }
        }
        if !is_max { continue }

        // Check cross-scale neighbors if same octave & dimensions
        if li > 0 {
          let prev = pyr.levels[li - 1]
          if prev.octave == cur.octave && prev.hessian.at(x, y) > v {
            is_max = false
          }
        }
        if is_max && li + 1 < nlevels {
          let next = pyr.levels[li + 1]
          if next.octave == cur.octave && next.hessian.at(x, y) > v {
            is_max = false
          }
        }
        if !is_max { continue }

        // 2D quadratic Taylor sub-pixel refinement
        let dx = 0.5 * (cur.hessian.at(x + 1, y) - cur.hessian.at(x - 1, y))
        let dy = 0.5 * (cur.hessian.at(x, y + 1) - cur.hessian.at(x, y - 1))
        let dxx = cur.hessian.at(x + 1, y) - 2.0 * v + cur.hessian.at(x - 1, y)
        let dyy = cur.hessian.at(x, y + 1) - 2.0 * v + cur.hessian.at(x, y - 1)
        let dxy = 0.25 * (cur.hessian.at(x + 1, y + 1) - cur.hessian.at(x - 1, y + 1) - cur.hessian.at(x + 1, y - 1) + cur.hessian.at(x - 1, y - 1))
        let det = dxx * dyy - dxy * dxy
        let mut sx = 0.0
        let mut sy = 0.0
        if m_abs(det) > 1.0e-12 {
          let ox = -(dyy * dx - dxy * dy) / det
          let oy = -(-dxy * dx + dxx * dy) / det
          if m_abs(ox) < 1.0 && m_abs(oy) < 1.0 {
            sx = ox
            sy = oy
          }
        }

        pq.push({
          x: (x.to_double() + sx) * scale,
          y: (y.to_double() + sy) * scale,
          size: cur.sigma,
          response: v,
          octave: cur.octave,
          level_idx: li,
        })
      }
    }
  }

  let kps : Array[Keypoint] = []
  while kps.length() < max_kps {
    match pq.pop() {
      None => break
      Some(c) => {
        let lvl = pyr.levels[c.level_idx]
        let angle = compute_main_orientation(lvl, c.x, c.y, c.size)
        let desc = compute_mldb_descriptor(lvl, c.x, c.y, c.size, angle)
        kps.push({
          x: c.x,
          y: c.y,
          size: c.size,
          angle,
          response: c.response,
          octave: c.octave,
          level_idx: c.level_idx,
          desc,
        })
      }
    }
  }
  kps
}

/// AKAZE dominant orientation via 60-degree sliding angular window over Gaussian-weighted gradients.
fn compute_main_orientation(lvl : ScaleLevel, kx : Double, ky : Double, size : Double) -> Double {
  let scale = (1 << lvl.octave).to_double()
  let xf = kx / scale
  let yf = ky / scale
  let rad = m_max(3.0, 4.0 * size / scale)
  let irad = m_round_i(rad)
  let sig2 = 2.0 * (2.5 * size / scale) * (2.5 * size / scale)

  let angs : Array[Double] = []
  let res_x : Array[Double] = []
  let res_y : Array[Double] = []

  let ix = m_round_i(xf)
  let iy = m_round_i(yf)
  for dy = -irad; dy <= irad; dy = dy + 1 {
    for dx = -irad; dx <= irad; dx = dx + 1 {
      let r2 = (dx * dx + dy * dy).to_double()
      if r2 <= rad * rad {
        let w = m_exp(-r2 / sig2)
        let gx = lvl.lx.at(ix + dx, iy + dy) * w
        let gy = lvl.ly.at(ix + dx, iy + dy) * w
        angs.push(m_atan2(gy, gx))
        res_x.push(gx)
        res_y.push(gy)
      }
    }
  }

  let mut best_norm = -1.0
  let mut best_ang = 0.0
  let window = PI / 3.0
  let step = TWO_PI / 36.0
  for s = 0; s < 36; s = s + 1 {
    let ang1 = -PI + s.to_double() * step
    let ang2 = ang1 + window
    let mut sum_x = 0.0
    let mut sum_y = 0.0
    for k = 0; k < angs.length(); k = k + 1 {
      let a = angs[k]
      let in_win = if ang2 <= PI {
        a >= ang1 && a < ang2
      } else {
        a >= ang1 || a < (ang2 - TWO_PI)
      }
      if in_win {
        sum_x = sum_x + res_x[k]
        sum_y = sum_y + res_y[k]
      }
    }
    let norm = sum_x * sum_x + sum_y * sum_y
    if norm > best_norm {
      best_norm = norm
      best_ang = m_atan2(sum_y, sum_x)
    }
  }
  best_ang
}

/// Modified-Local Difference Binary (M-LDB) descriptor across 2x2, 3x3, and 4x4 rotated subgrids.
fn compute_mldb_descriptor(lvl : ScaleLevel, kx : Double, ky : Double, size : Double, angle : Double) -> FixedArray[UInt64] {
  let desc = FixedArray::make(8, 0UL)
  let scale = (1 << lvl.octave).to_double()
  let xf = kx / scale
  let yf = ky / scale
  let pattern_r = m_max(4.0, 6.0 * size / scale)
  let co = m_cos(angle)
  let si = m_sin(angle)

  let mut bit_idx = 0
  let grids = [2, 3, 4]
  for gi = 0; gi < grids.length(); gi = gi + 1 {
    let g = grids[gi]
    let ncells = g * g
    let mean_l = FixedArray::make(ncells, 0.0)
    let mean_dx = FixedArray::make(ncells, 0.0)
    let mean_dy = FixedArray::make(ncells, 0.0)
    let cell_step = (2.0 * pattern_r) / g.to_double()

    for cy = 0; cy < g; cy = cy + 1 {
      for cx = 0; cx < g; cx = cx + 1 {
        let mut s_l = 0.0
        let mut s_x = 0.0
        let mut s_y = 0.0
        let mut cnt = 0
        // 3x3 subsamples per grid cell
        for sy = 0; sy < 3; sy = sy + 1 {
          for sx = 0; sx < 3; sx = sx + 1 {
            let lx = -pattern_r + (cx.to_double() + (sx.to_double() + 0.5) / 3.0) * cell_step
            let ly = -pattern_r + (cy.to_double() + (sy.to_double() + 0.5) / 3.0) * cell_step
            let rx = xf + lx * co - ly * si
            let ry = yf + lx * si + ly * co
            let val = lvl.lt.bilinear(rx, ry)
            let gx = lvl.lx.bilinear(rx, ry)
            let gy = lvl.ly.bilinear(rx, ry)
            // Rotate gradient into keypoint frame
            let rgx = gx * co + gy * si
            let rgy = -gx * si + gy * co
            s_l = s_l + val
            s_x = s_x + rgx
            s_y = s_y + rgy
            cnt = cnt + 1
          }
        }
        let inv = 1.0 / cnt.to_double()
        let idx = cy * g + cx
        mean_l[idx] = s_l * inv
        mean_dx[idx] = s_x * inv
        mean_dy[idx] = s_y * inv
      }
    }

    // Pairwise binary tests across (L, dL_x, dL_y)
    for i = 0; i < ncells; i = i + 1 {
      for j = i + 1; j < ncells; j = j + 1 {
        if bit_idx < 512 {
          if mean_l[i] > mean_l[j] {
            desc[bit_idx / 64] = desc[bit_idx / 64] | (1UL << (bit_idx % 64))
          }
          bit_idx = bit_idx + 1
        }
        if bit_idx < 512 {
          if mean_dx[i] > mean_dx[j] {
            desc[bit_idx / 64] = desc[bit_idx / 64] | (1UL << (bit_idx % 64))
          }
          bit_idx = bit_idx + 1
        }
        if bit_idx < 512 {
          if mean_dy[i] > mean_dy[j] {
            desc[bit_idx / 64] = desc[bit_idx / 64] | (1UL << (bit_idx % 64))
          }
          bit_idx = bit_idx + 1
        }
      }
    }
  }
  desc
}

fn hamming_dist(a : FixedArray[UInt64], b : FixedArray[UInt64]) -> Int {
  let mut d = 0
  for i = 0; i < 8; i = i + 1 {
    d = d + popcount_u64(a[i] ^ b[i])
  }
  d
}

fn match_keypoints_nn(kps1 : Array[Keypoint], kps2 : Array[Keypoint]) -> (Int, Int) {
  let mut good = 0
  let mut total_dist = 0
  for i = 0; i < kps1.length(); i = i + 1 {
    let mut best1 = 999999
    let mut best2 = 999999
    for j = 0; j < kps2.length(); j = j + 1 {
      let d = hamming_dist(kps1[i].desc, kps2[j].desc)
      if d < best1 {
        best2 = best1
        best1 = d
      } else if d < best2 {
        best2 = d
      }
    }
    if best1 * 10 < best2 * 8 && best1 < 160 {
      good = good + 1
      total_dist = total_dist + best1
    }
  }
  (good, total_dist)
}
