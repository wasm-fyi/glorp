// Potrace Straight-Subpath Prefix Sums, Cone Constraint, and Optimal Polygon DP

pub struct PathSums {
  x : Double
  y : Double
  x2 : Double
  xy : Double
  y2 : Double
}

pub struct OptPolygon {
  x0 : Int
  y0 : Int
  indices : Array[Int] // cyclic indices into RawPath.pts
  sums : Array[PathSums]
  seg_count : Int
  total_penalty : Double
}

fn cross2i(ax : Int, ay : Int, bx : Int, by : Int) -> Int {
  ax * by - ay * bx
}

fn sign_i(v : Int) -> Int {
  if v > 0 { 1 } else if v < 0 { -1 } else { 0 }
}

fn dpara(ax : Double, ay : Double, bx : Double, by : Double, cx : Double, cy : Double) -> Double {
  (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
}

pub fn build_prefix_sums(pts : Array[Pt2i]) -> (Int, Int, Array[PathSums]) {
  let n = pts.length()
  let x0 = pts[0].x
  let y0 = pts[0].y
  let sums : Array[PathSums] = Array::make(n + 1, { x: 0.0, y: 0.0, x2: 0.0, xy: 0.0, y2: 0.0 })
  let mut sx = 0.0
  let mut sy = 0.0
  let mut sx2 = 0.0
  let mut sxy = 0.0
  let mut sy2 = 0.0
  for i = 0; i < n; i = i + 1 {
    let px = (pts[i].x - x0).to_double()
    let py = (pts[i].y - y0).to_double()
    sx = sx + px
    sy = sy + py
    sx2 = sx2 + px * px
    sxy = sxy + px * py
    sy2 = sy2 + py * py
    sums[i + 1] = { x: sx, y: sy, x2: sx2, xy: sxy, y2: sy2 }
  }
  (x0, y0, sums)
}

// Compute longest straight subpaths (calc_lon) using Potrace 4-direction + dual-cone test
fn calc_lon(pts : Array[Pt2i]) -> Array[Int] {
  let n = pts.length()
  let nc = Array::make(n, 0)
  let mut k = 0
  let mut i = n - 1
  while i >= 0 {
    if pts[i].x != pts[k].x && pts[i].y != pts[k].y {
      k = i + 1
    }
    nc[i] = k
    i = i - 1
  }

  let pivk = Array::make(n, 0)
  let ct = Array::make(4, 0)
  let mut idx = n - 1
  while idx >= 0 {
    ct[0] = 0
    ct[1] = 0
    ct[2] = 0
    ct[3] = 0
    let dir = (3 + 3 * (pts[(idx + 1) % n].x - pts[idx].x) + (pts[(idx + 1) % n].y - pts[idx].y)) / 2
    ct[dir] = ct[dir] + 1

    let mut c0x = 0
    let mut c0y = 0
    let mut c1x = 0
    let mut c1y = 0
    let mut k1 = idx
    let mut k2 = nc[idx]
    let mut found_k = false

    while true {
      let dir2 = (3 + 3 * sign_i(pts[k2].x - pts[k1].x) + sign_i(pts[k2].y - pts[k1].y)) / 2
      ct[dir2] = ct[dir2] + 1
      if ct[0] != 0 && ct[1] != 0 && ct[2] != 0 && ct[3] != 0 {
        pivk[idx] = k1
        found_k = true
        break
      }

      let cur_x = pts[k2].x - pts[idx].x
      let cur_y = pts[k2].y - pts[idx].y
      if cross2i(c0x, c0y, cur_x, cur_y) < 0 || cross2i(c1x, c1y, cur_x, cur_y) > 0 {
        break
      }

      let abs_x = if cur_x < 0 { -cur_x } else { cur_x }
      let abs_y = if cur_y < 0 { -cur_y } else { cur_y }
      if abs_x > 1 || abs_y > 1 {
        let mut off_x = cur_x + (if cur_y >= 0 && (cur_y > 0 || cur_x < 0) { 1 } else { -1 })
        let mut off_y = cur_y + (if cur_x <= 0 && (cur_x < 0 || cur_y < 0) { 1 } else { -1 })
        if cross2i(c0x, c0y, off_x, off_y) >= 0 {
          c0x = off_x
          c0y = off_y
        }
        off_x = cur_x + (if cur_y <= 0 && (cur_y < 0 || cur_x < 0) { 1 } else { -1 })
        off_y = cur_y + (if cur_x >= 0 && (cur_x > 0 || cur_y < 0) { 1 } else { -1 })
        if cross2i(c1x, c1y, off_x, off_y) <= 0 {
          c1x = off_x
          c1y = off_y
        }
      }

      k1 = k2
      k2 = nc[k1]
      if !((k2 > idx && k1 < k2) || (k2 <= idx && k1 > idx && k1 < k2) || (k2 <= idx && k1 >= idx)) {
        // Fallback: check cyclic wrap
        if !(k1 > k2 && (k2 > idx || k1 < idx)) {
          // keep looping only if forward cyclic progress
        }
      }
      if k1 == idx {
        break
      }
      let _ = dir2
      // Check cyclic stop condition: crossed idx
      let d_k1 = (k1 - idx + n) % n
      let d_k2 = (k2 - idx + n) % n
      if d_k2 <= d_k1 {
        break
      }
    }

    if !found_k {
      let dk_x = sign_i(pts[k2].x - pts[k1].x)
      let dk_y = sign_i(pts[k2].y - pts[k1].y)
      let cur_x = pts[k1].x - pts[idx].x
      let cur_y = pts[k1].y - pts[idx].y
      let a = cross2i(c0x, c0y, cur_x, cur_y)
      let b = cross2i(c0x, c0y, dk_x, dk_y)
      let c = cross2i(c1x, c1y, cur_x, cur_y)
      let d = cross2i(c1x, c1y, dk_x, dk_y)
      let mut j = 10000000
      if b < 0 {
        j = a / (-b)
      }
      if d > 0 {
        let j2 = (-c) / d
        if j2 < j {
          j = j2
        }
      }
      pivk[idx] = (k1 + j) % n
    }
    idx = idx - 1
  }

  let lon = Array::make(n, 0)
  let mut j = pivk[n - 1]
  lon[n - 1] = j
  i = n - 2
  while i >= 0 {
    let di = (pivk[i] - i + n) % n
    let dj = (j - i + n) % n
    if dj < di {
      // j is strictly closer to i than pivk[i], keep j
    } else {
      j = pivk[i]
    }
    lon[i] = j
    i = i - 1
  }
  // Ensure cyclic consistency
  let mut i2 = n - 1
  while i2 >= 0 {
    let next_lon = lon[(i2 + 1) % n]
    if ((next_lon - i2 + n) % n) < ((lon[i2] - i2 + n) % n) {
      lon[i2] = next_lon
    } else {
      break
    }
    i2 = i2 - 1
  }
  lon
}

// Compute Potrace chord penalty3(i, j) using O(1) prefix-sum moments
fn penalty3(
  pts : Array[Pt2i],
  x0 : Int,
  y0 : Int,
  sums : Array[PathSums],
  i : Int,
  j_in : Int,
) -> Double {
  let n = pts.length()
  let mut r = 0
  let mut j = j_in
  if j >= n {
    j = j - n
    r = 1
  }
  let mut x = sums[j + 1].x - sums[i].x
  let mut y = sums[j + 1].y - sums[i].y
  let mut x2 = sums[j + 1].x2 - sums[i].x2
  let mut xy = sums[j + 1].xy - sums[i].xy
  let mut y2 = sums[j + 1].y2 - sums[i].y2
  let k = j + 1 - i + r * n
  if r != 0 {
    x = x + sums[n].x
    y = y + sums[n].y
    x2 = x2 + sums[n].x2
    xy = xy + sums[n].xy
    y2 = y2 + sums[n].y2
  }
  let px = (pts[i].x + pts[j].x).to_double() * 0.5 - x0.to_double()
  let py = (pts[i].y + pts[j].y).to_double() * 0.5 - y0.to_double()
  let ey = (pts[j].x - pts[i].x).to_double()
  let ex = -(pts[j].y - pts[i].y).to_double()
  let kf = k.to_double()
  let a = (x2 - 2.0 * x * px) / kf + px * px
  let b = (xy - x * py - y * px) / kf + px * py
  let c = (y2 - 2.0 * y * py) / kf + py * py
  let s = ex * ex * a + 2.0 * ex * ey * b + ey * ey * c
  (if s < 0.0 { 0.0 } else { s }).sqrt()
}

pub fn build_optimal_polygon(path : RawPath) -> OptPolygon {
  let pts = path.pts
  let n = pts.length()
  let (x0, y0, sums) = build_prefix_sums(pts)
  let lon = calc_lon(pts)

  // clip0[i]: furthest endpoint j reachable from i as a valid straight segment
  let clip0 = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let mut c = (lon[(i - 1 + n) % n] - 1 + n) % n
    if c == i {
      c = (i + 1) % n
    }
    if ((c - i + n) % n) == 0 {
      c = (i + 1) % n
    }
    clip0[i] = c
  }

  // clip1[j]: furthest predecessor i <= j (mod n) that can reach j
  let clip1 = Array::make(n + 1, 0)
  let mut j = 1
  for i = 0; i < n; i = i + 1 {
    while j <= (clip0[i] - i + n) % n + i && j <= n {
      clip1[j] = i
      j = j + 1
    }
  }

  // Shortest-path DAG segment count bounds seg0 / seg1
  let seg0 = Array::make(n + 1, 0)
  let seg1 = Array::make(n + 1, 0)
  let mut i_pos = 0
  let mut m = 0
  while i_pos < n {
    seg0[m] = i_pos
    m = m + 1
    let nxt = (clip0[i_pos] - i_pos + n) % n + i_pos
    i_pos = if nxt <= i_pos { i_pos + 1 } else { nxt }
  }
  seg0[m] = n

  i_pos = n
  let mut m2 = m
  while i_pos > 0 && m2 > 0 {
    seg1[m2] = i_pos
    i_pos = clip1[i_pos]
    m2 = m2 - 1
  }
  seg1[0] = 0

  // Find starting point i0 with narrowest seg1-seg0 window
  let mut best_i0 = 0
  if m > 1 {
    let mut min_span = n + 1
    for k = 0; k < m; k = k + 1 {
      let span = seg1[k + 1] - seg0[k]
      if span < min_span {
        min_span = span
        best_i0 = seg0[k]
      }
    }
  }

  // DP over linearized cycle starting at best_i0
  let pen = Array::make(n + 1, 1.0e18)
  let prev = Array::make(n + 1, -1)
  pen[0] = 0.0

  for k = 1; k <= n; k = k + 1 {
    let max_step = n / 2 + 1
    let lo_i = if k > max_step { k - max_step } else { 0 }
    let mut i_idx = k - 1
    while i_idx >= lo_i {
      let gi = (best_i0 + i_idx) % n
      let reach = (clip0[gi] - gi + n) % n
      if k - i_idx <= reach || k - i_idx == 1 {
        let cand = pen[i_idx] + penalty3(pts, x0, y0, sums, gi, gi + (k - i_idx))
        if cand < pen[k] {
          pen[k] = cand
          prev[k] = i_idx
        }
      }
      i_idx = i_idx - 1
    }
  }

  let rev : Array[Int] = []
  let mut cur = n
  while cur > 0 {
    let p = prev[cur]
    if p < 0 {
      break
    }
    rev.push((best_i0 + p) % n)
    cur = p
  }
  let indices : Array[Int] = []
  let mut r_idx = rev.length() - 1
  while r_idx >= 0 {
    indices.push(rev[r_idx])
    r_idx = r_idx - 1
  }
  if indices.length() < 3 {
    indices.clear()
    indices.push(0)
    indices.push(n / 3)
    indices.push((2 * n) / 3)
  }

  let _ = dpara
  {
    x0,
    y0,
    indices,
    sums,
    seg_count: indices.length(),
    total_penalty: pen[n],
  }
}
