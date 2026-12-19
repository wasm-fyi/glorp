priv struct EdgePoint {
  ix : Int
  iy : Int
  sx : Double
  sy : Double
  gx : Double
  gy : Double
  modg : Double
  mut prev_idx : Int
  mut next_idx : Int
  mut active : Bool
}

priv struct EdgeChain {
  points : Array[EdgePoint]
  closed : Bool
  length : Double
  mean_grad : Double
}

fn gaussian_blur(src : GrayImg, sigma : Double) -> GrayImg {
  let w = src.w
  let h = src.h
  let rad = m_max(1.0, 2.5 * sigma).to_int()
  let klen = 2 * rad + 1
  let kern = FixedArray::make(klen, 0.0)
  let mut ksum = 0.0
  let inv2s2 = 1.0 / (2.0 * sigma * sigma)
  for i = -rad; i <= rad; i = i + 1 {
    let v = m_exp(-(i * i).to_double() * inv2s2)
    kern[i + rad] = v
    ksum = ksum + v
  }
  for i = 0; i < klen; i = i + 1 {
    kern[i] = kern[i] / ksum
  }

  let tmp = GrayImg::new(w, h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let mut s = 0.0
      for k = -rad; k <= rad; k = k + 1 {
        s = s + src.at(x + k, y) * kern[k + rad]
      }
      tmp.px[y * w + x] = s
    }
  }

  let dst = GrayImg::new(w, h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let mut s = 0.0
      for k = -rad; k <= rad; k = k + 1 {
        s = s + tmp.at(x, y + k) * kern[k + rad]
      }
      dst.px[y * w + x] = s
    }
  }
  dst
}

fn chain_nodes_distance(a : EdgePoint, b : EdgePoint) -> Double {
  let dx = a.sx - b.sx
  let dy = a.sy - b.sy
  (dx * dx + dy * dy).sqrt()
}

/// Checks if two edge points have compatible tangent/gradient orientation (dot > 0)
fn compatible_dir(a : EdgePoint, b : EdgePoint) -> Bool {
  a.gx * b.gx + a.gy * b.gy > 0.0
}

/// Evaluates whether chaining from `a` to `b` aligns with the tangent orthogonal to (gx, gy).
/// For Devernay edges, tangent is (gy, -gx).
fn chain_score(a : EdgePoint, b : EdgePoint) -> Double {
  let dx = b.sx - a.sx
  let dy = b.sy - a.sy
  let d2 = dx * dx + dy * dy
  // Tangent vector along edge is (gy, -gx)
  let forward = a.gy * dx - a.gx * dy
  if forward <= 0.0 {
    return 1.0e12
  }
  d2
}

fn run_devernay(src : GrayImg, sigma : Double, low_th : Double, high_th : Double) -> Array[EdgeChain] {
  let w = src.w
  let h = src.h
  let smooth = gaussian_blur(src, sigma)
  let gx_img = GrayImg::new(w, h)
  let gy_img = GrayImg::new(w, h)
  let modg_img = GrayImg::new(w, h)

  // 1. Compute gradients & magnitudes
  for y = 1; y < h - 1; y = y + 1 {
    for x = 1; x < w - 1; x = x + 1 {
      let gx = 0.5 * (smooth.at(x + 1, y) - smooth.at(x - 1, y))
      let gy = 0.5 * (smooth.at(x, y + 1) - smooth.at(x, y - 1))
      let idx = y * w + x
      gx_img.px[idx] = gx
      gy_img.px[idx] = gy
      modg_img.px[idx] = (gx * gx + gy * gy).sqrt()
    }
  }

  // 2. Devernay non-maximum suppression + parabolic sub-pixel maxima fit
  let grid_idx = FixedArray::make(w * h, -1)
  let nodes : Array[EdgePoint] = []

  for y = 2; y < h - 2; y = y + 1 {
    for x = 2; x < w - 2; x = x + 1 {
      let idx = y * w + x
      let g0 = modg_img.px[idx]
      if g0 < low_th { continue }
      let gx = gx_img.px[idx]
      let gy = gy_img.px[idx]
      let ax = m_abs(gx)
      let ay = m_abs(gy)

      let mut sx = -1.0
      let mut sy = -1.0
      if ax >= ay {
        let gm = modg_img.at(x - 1, y)
        let gp = modg_img.at(x + 1, y)
        if g0 >= gm && g0 >= gp {
          let denom = gm - 2.0 * g0 + gp
          if m_abs(denom) > 1.0e-9 {
            let offset = 0.5 * (gm - gp) / denom
            if m_abs(offset) <= 0.5 {
              sx = x.to_double() + offset
              sy = y.to_double()
            }
          }
        }
      } else {
        let gm = modg_img.at(x, y - 1)
        let gp = modg_img.at(x, y + 1)
        if g0 >= gm && g0 >= gp {
          let denom = gm - 2.0 * g0 + gp
          if m_abs(denom) > 1.0e-9 {
            let offset = 0.5 * (gm - gp) / denom
            if m_abs(offset) <= 0.5 {
              sx = x.to_double()
              sy = y.to_double() + offset
            }
          }
        }
      }

      if sx >= 0.0 {
        let nid = nodes.length()
        grid_idx[idx] = nid
        nodes.push({
          ix: x,
          iy: y,
          sx,
          sy,
          gx,
          gy,
          modg: g0,
          prev_idx: -1,
          next_idx: -1,
          active: false,
        })
      }
    }
  }

  // 3. Forward & backward greedy Devernay chaining across 5x5 neighborhood
  for i = 0; i < nodes.length(); i = i + 1 {
    let a = nodes[i]
    let mut best_next = -1
    let mut best_score = 1.0e11
    for dy = -2; dy <= 2; dy = dy + 1 {
      for dx = -2; dx <= 2; dx = dx + 1 {
        if dx == 0 && dy == 0 { continue }
        let nx = a.ix + dx
        let ny = a.iy + dy
        if nx < 0 || nx >= w || ny < 0 || ny >= h { continue }
        let nid = grid_idx[ny * w + nx]
        if nid < 0 || nid == i { continue }
        let b = nodes[nid]
        if !compatible_dir(a, b) { continue }
        let sc = chain_score(a, b)
        if sc < best_score {
          best_score = sc
          best_next = nid
        }
      }
    }

    if best_next >= 0 && best_score <= 5.0 {
      // Only link if no closer incoming link exists on best_next
      let existing_prev = nodes[best_next].prev_idx
      if existing_prev < 0 {
        nodes[i].next_idx = best_next
        nodes[best_next].prev_idx = i
      } else {
        let cur_dist = chain_nodes_distance(nodes[existing_prev], nodes[best_next])
        let new_dist = chain_nodes_distance(a, nodes[best_next])
        if new_dist < cur_dist {
          nodes[existing_prev].next_idx = -1
          nodes[i].next_idx = best_next
          nodes[best_next].prev_idx = i
        }
      }
    }
  }

  // 4. Dual-threshold hysteresis propagation along linked chains using Deque
  let q : @deque.Deque[Int] = @deque.Deque::new()
  for i = 0; i < nodes.length(); i = i + 1 {
    if nodes[i].modg >= high_th {
      nodes[i].active = true
      q.push_back(i)
    }
  }

  while true {
    match q.pop_front() {
      None => break
      Some(idx) => {
        let n = nodes[idx]
        if n.next_idx >= 0 && !nodes[n.next_idx].active {
          nodes[n.next_idx].active = true
          q.push_back(n.next_idx)
        }
        if n.prev_idx >= 0 && !nodes[n.prev_idx].active {
          nodes[n.prev_idx].active = true
          q.push_back(n.prev_idx)
        }
      }
    }
  }

  // 5. Extract WasmGC EdgeChain polylines (open & closed loops)
  let visited = FixedArray::make(nodes.length(), false)
  let chains : Array[EdgeChain] = []

  // First pass: open chains starting at nodes with prev_idx == -1
  for i = 0; i < nodes.length(); i = i + 1 {
    if !nodes[i].active || visited[i] || nodes[i].prev_idx >= 0 { continue }
    let pts : Array[EdgePoint] = []
    let mut cur = i
    let mut total_len = 0.0
    let mut sum_grad = 0.0
    while cur >= 0 && !visited[cur] && nodes[cur].active {
      visited[cur] = true
      let p = nodes[cur]
      if pts.length() > 0 {
        total_len = total_len + chain_nodes_distance(pts[pts.length() - 1], p)
      }
      sum_grad = sum_grad + p.modg
      pts.push(p)
      cur = p.next_idx
    }
    if pts.length() >= 4 {
      chains.push({
        points: pts,
        closed: false,
        length: total_len,
        mean_grad: sum_grad / pts.length().to_double(),
      })
    }
  }

  // Second pass: closed edge loops
  for i = 0; i < nodes.length(); i = i + 1 {
    if !nodes[i].active || visited[i] { continue }
    let pts : Array[EdgePoint] = []
    let mut cur = i
    let mut total_len = 0.0
    let mut sum_grad = 0.0
    let mut closed = false
    while cur >= 0 && !visited[cur] && nodes[cur].active {
      visited[cur] = true
      let p = nodes[cur]
      if pts.length() > 0 {
        total_len = total_len + chain_nodes_distance(pts[pts.length() - 1], p)
      }
      sum_grad = sum_grad + p.modg
      pts.push(p)
      cur = p.next_idx
      if cur == i {
        closed = true
        total_len = total_len + chain_nodes_distance(p, nodes[i])
        break
      }
    }
    if pts.length() >= 4 {
      chains.push({
        points: pts,
        closed,
        length: total_len,
        mean_grad: sum_grad / pts.length().to_double(),
      })
    }
  }

  chains
}
