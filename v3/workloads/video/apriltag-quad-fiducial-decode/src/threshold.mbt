// Adaptive Tile Min/Max Thresholding & 8-Connected Component Edge Extraction

pub struct GrayFrame {
  w : Int
  h : Int
  px : Array[Int] // 0..255
}

pub fn GrayFrame::new(w : Int, h : Int, bg : Int) -> GrayFrame {
  { w, h, px: Array::make(w * h, bg) }
}

pub fn GrayFrame::get(self : GrayFrame, x : Int, y : Int) -> Int {
  let cx = if x < 0 { 0 } else if x >= self.w { self.w - 1 } else { x }
  let cy = if y < 0 { 0 } else if y >= self.h { self.h - 1 } else { y }
  self.px[cy * self.w + cx]
}

// Ternary threshold map: 0 = black, 255 = white, 127 = uncertain
pub fn adaptive_threshold(frame : GrayFrame) -> Array[Int] {
  let tw = (frame.w + 3) / 4
  let th = (frame.h + 3) / 4
  let tmin = Array::make(tw * th, 255)
  let tmax = Array::make(tw * th, 0)

  for ty = 0; ty < th; ty = ty + 1 {
    for tx = 0; tx < tw; tx = tx + 1 {
      let mut lo = 255
      let mut hi = 0
      for dy = 0; dy < 4; dy = dy + 1 {
        let y = ty * 4 + dy
        if y >= frame.h { continue }
        for dx = 0; dx < 4; dx = dx + 1 {
          let x = tx * 4 + dx
          if x >= frame.w { continue }
          let v = frame.px[y * frame.w + x]
          if v < lo { lo = v }
          if v > hi { hi = v }
        }
      }
      tmin[ty * tw + tx] = lo
      tmax[ty * tw + tx] = hi
    }
  }

  // 3x3 morphological extrema filter across tile grid
  let fmin = Array::make(tw * th, 255)
  let fmax = Array::make(tw * th, 0)
  for ty = 0; ty < th; ty = ty + 1 {
    for tx = 0; tx < tw; tx = tx + 1 {
      let mut lo = 255
      let mut hi = 0
      for ky = -1; ky <= 1; ky = ky + 1 {
        let yy = if ty + ky < 0 { 0 } else if ty + ky >= th { th - 1 } else { ty + ky }
        for kx = -1; kx <= 1; kx = kx + 1 {
          let xx = if tx + kx < 0 { 0 } else if tx + kx >= tw { tw - 1 } else { tx + kx }
          let v0 = tmin[yy * tw + xx]
          let v1 = tmax[yy * tw + xx]
          if v0 < lo { lo = v0 }
          if v1 > hi { hi = v1 }
        }
      }
      fmin[ty * tw + tx] = lo
      fmax[ty * tw + tx] = hi
    }
  }

  let out = Array::make(frame.w * frame.h, 127)
  for y = 0; y < frame.h; y = y + 1 {
    let ty = y / 4
    for x = 0; x < frame.w; x = x + 1 {
      let tx = x / 4
      let lo = fmin[ty * tw + tx]
      let hi = fmax[ty * tw + tx]
      if hi - lo < 22 {
        out[y * frame.w + x] = 127
      } else {
        let mid = (lo + hi) / 2
        let v = frame.px[y * frame.w + x]
        out[y * frame.w + x] = if v > mid { 255 } else { 0 }
      }
    }
  }
  out
}

pub fn build_components(w : Int, h : Int, thresh : Array[Int]) -> UnionFind {
  let uf = UnionFind::new(w * h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let v = thresh[idx]
      if v == 127 { continue }
      // 4-neighbor forward scan + diagonal for black (8-connected black, 4-connected white)
      if x + 1 < w && thresh[idx + 1] == v {
        let _ = uf.union_ids(idx, idx + 1)
      }
      if y + 1 < h {
        let down = (y + 1) * w + x
        if thresh[down] == v {
          let _ = uf.union_ids(idx, down)
        }
        if v == 0 {
          if x > 0 && thresh[down - 1] == 0 {
            let _ = uf.union_ids(idx, down - 1)
          }
          if x + 1 < w && thresh[down + 1] == 0 {
            let _ = uf.union_ids(idx, down + 1)
          }
        }
      }
    }
  }
  uf
}

pub fn extract_clusters(
  frame : GrayFrame,
  thresh : Array[Int],
  uf : UnionFind
) -> Array[EdgeCluster] {
  let w = frame.w
  let h = frame.h
  let table = ClusterTable::new(4096)

  for y = 1; y < h - 1; y = y + 1 {
    for x = 1; x < w - 1; x = x + 1 {
      let idx = y * w + x
      let v0 = thresh[idx]
      if v0 == 127 { continue }
      let rep0 = uf.find(idx)
      if uf.size[rep0] < 18 { continue }

      let neighbors : Array[(Int, Int, Int)] = [
        (x + 1, y, 1),
        (x, y + 1, 2),
        (x + 1, y + 1, 3),
        (x - 1, y + 1, 4),
      ]
      for k = 0; k < neighbors.length(); k = k + 1 {
        let (nx, ny, _) = neighbors[k]
        let nidx = ny * w + nx
        let v1 = thresh[nidx]
        if v1 == 127 || v1 == v0 { continue }
        let rep1 = uf.find(nidx)
        if uf.size[rep1] < 18 { continue }
        // Keep only edges around a dark interior surrounded by bright exterior (or vice versa)
        let gx = (frame.get(x + 1, y) - frame.get(x - 1, y)).to_double() * 0.5
        let gy = (frame.get(x, y + 1) - frame.get(x, y - 1)).to_double() * 0.5
        if gx * gx + gy * gy < 100.0 { continue }
        let px = 0.5 * (x.to_double() + nx.to_double())
        let py = 0.5 * (y.to_double() + ny.to_double())
        // Orient gradient from black -> white consistently
        let sgx = if v0 == 0 {
          (frame.get(nx, ny) - frame.get(x, y)).to_double()
        } else {
          (frame.get(x, y) - frame.get(nx, ny)).to_double()
        }
        let _ = sgx
        table.add_point(rep0, rep1, { x: px, y: py, gx, gy, theta: 0.0 })
      }
    }
  }
  table.collect_valid(24)
}
