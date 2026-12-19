///| 1:1:3:1:1 Finder Pattern Detector, GC Cluster Tree, and DLT Homography Rectifier
pub let img_w : Int = 160
pub let img_h : Int = 160

///|
pub struct FinderHit {
  x : Double
  y : Double
  module_px : Double
}

///| GC-managed spatial cluster tree node for grouping finder scanline hits
pub enum ClusterTree {
  Leaf(Double, Double, Double, Int) // sum_x, sum_y, sum_mod, count
  Branch(ClusterTree, ClusterTree, Double, Double) // left, right, split_x, split_y
}

///|
fn insert_cluster(
  node : ClusterTree,
  x : Double,
  y : Double,
  mod_px : Double,
  thresh : Double,
) -> ClusterTree {
  match node {
    Leaf(sx, sy, sm, cnt) => {
      let cx = sx / cnt.to_double()
      let cy = sy / cnt.to_double()
      let dx = x - cx
      let dy = y - cy
      if dx * dx + dy * dy <= thresh * thresh {
        Leaf(sx + x, sy + y, sm + mod_px, cnt + 1)
      } else {
        Branch(
          Leaf(sx, sy, sm, cnt),
          Leaf(x, y, mod_px, 1),
          0.5 * (cx + x),
          0.5 * (cy + y),
        )
      }
    }
    Branch(l, r, mx, my) => {
      let go_left = (x - mx) * (x - mx) + (y - my) * (y - my) < 25.0 || x < mx
      if go_left {
        Branch(insert_cluster(l, x, y, mod_px, thresh), r, mx, my)
      } else {
        Branch(l, insert_cluster(r, x, y, mod_px, thresh), mx, my)
      }
    }
  }
}

///| Tail-recursive cluster collector (flattened into array)
fn collect_clusters(
  stack : Array[ClusterTree],
  out : Array[(Double, Double, Double, Int)],
) -> Unit {
  if stack.length() == 0 {
    return
  }
  let top = stack.pop().unwrap()
  match top {
    Leaf(sx, sy, sm, cnt) =>
      out.push((sx / cnt.to_double(), sy / cnt.to_double(), sm / cnt.to_double(), cnt))
    Branch(l, r, _, _) => {
      stack.push(r)
      stack.push(l)
    }
  }
  collect_clusters(stack, out)
}

///|
fn check_ratio_11311(r0 : Int, r1 : Int, r2 : Int, r3 : Int, r4 : Int) -> Double {
  let total = r0 + r1 + r2 + r3 + r4
  if total < 7 {
    return -1.0
  }
  let mod_sz = total.to_double() / 7.0
  let max_var = mod_sz * 0.65
  if (r0.to_double() - mod_sz).abs() < max_var &&
    (r1.to_double() - mod_sz).abs() < max_var &&
    (r2.to_double() - 3.0 * mod_sz).abs() < 3.0 * max_var &&
    (r3.to_double() - mod_sz).abs() < max_var &&
    (r4.to_double() - mod_sz).abs() < max_var {
    mod_sz
  } else {
    -1.0
  }
}

///|
fn check_vertical_11311(
  bin : FixedArray[Int],
  cx : Int,
  cy : Int,
  est_mod : Double,
) -> (Bool, Double) {
  if cx < 0 || cx >= img_w || cy < 0 || cy >= img_h || bin[cy * img_w + cx] != 1 {
    return (false, 0.0)
  }
  let max_span = (est_mod * 4.5).to_int() + 4
  let mut y_top = cy
  while y_top > 0 && bin[(y_top - 1) * img_w + cx] == 1 && cy - y_top < max_span {
    y_top = y_top - 1
  }
  let mut y_bot = cy
  while y_bot + 1 < img_h && bin[(y_bot + 1) * img_w + cx] == 1 && y_bot - cy < max_span {
    y_bot = y_bot + 1
  }
  let r2 = y_bot - y_top + 1

  let mut y = y_top - 1
  let mut r1 = 0
  while y >= 0 && bin[y * img_w + cx] == 0 && r1 < max_span {
    r1 = r1 + 1
    y = y - 1
  }
  let mut r0 = 0
  while y >= 0 && bin[y * img_w + cx] == 1 && r0 < max_span {
    r0 = r0 + 1
    y = y - 1
  }

  y = y_bot + 1
  let mut r3 = 0
  while y < img_h && bin[y * img_w + cx] == 0 && r3 < max_span {
    r3 = r3 + 1
    y = y + 1
  }
  let mut r4 = 0
  while y < img_h && bin[y * img_w + cx] == 1 && r4 < max_span {
    r4 = r4 + 1
    y = y + 1
  }

  let m = check_ratio_11311(r0, r1, r2, r3, r4)
  if m > 0.0 {
    let center_y = 0.5 * (y_top.to_double() + y_bot.to_double() + 1.0)
    (true, center_y)
  } else {
    (false, 0.0)
  }
}

///| Detect 3 finder centers (TL, TR, BL) via 1:1:3:1:1 scan + GC cluster tree
pub fn detect_finders(img : FixedArray[Int]) -> Array[FinderHit] {
  // Adaptive mean threshold binarization
  let mut sum = 0
  for i = 0; i < img_w * img_h; i = i + 1 {
    sum = sum + img[i]
  }
  let thresh = sum / (img_w * img_h) - 8
  let bin = FixedArray::make(img_w * img_h, 0)
  for i = 0; i < img_w * img_h; i = i + 1 {
    bin[i] = if img[i] < thresh { 1 } else { 0 }
  }

  let mut tree : ClusterTree? = None

  for y = 2; y < img_h - 2; y = y + 1 {
    let counts = [0, 0, 0, 0, 0]
    let mut state = 0
    for x = 0; x < img_w; x = x + 1 {
      let pix = bin[y * img_w + x]
      if pix == 1 {
        if (state & 1) == 1 {
          state = state + 1
        }
        counts[state] = counts[state] + 1
      } else {
        if (state & 1) == 0 {
          if state == 4 {
            let mod_px = check_ratio_11311(counts[0], counts[1], counts[2], counts[3], counts[4])
            if mod_px > 0.0 {
              let cx_f = x.to_double() - (counts[4] + counts[3]).to_double() - 0.5 * counts[2].to_double()
              let (ok_v, cy_f) = check_vertical_11311(bin, cx_f.to_int(), y, mod_px)
              if ok_v {
                tree = match tree {
                  None => Some(Leaf(cx_f, cy_f, mod_px, 1))
                  Some(t) => Some(insert_cluster(t, cx_f, cy_f, mod_px, mod_px * 3.5))
                }
              }
            }
            counts[0] = counts[2]
            counts[1] = counts[3]
            counts[2] = counts[4]
            counts[3] = 1
            counts[4] = 0
            state = 3
          } else {
            state = state + 1
            counts[state] = counts[state] + 1
          }
        } else {
          counts[state] = counts[state] + 1
        }
      }
    }
  }

  let raw_clusters : Array[(Double, Double, Double, Int)] = []
  match tree {
    Some(t) => collect_clusters([t], raw_clusters)
    None => ()
  }

  // Merge nearby tree leaves & keep top 3 strongest clusters
  let merged : Array[(Double, Double, Double, Int)] = []
  for i = 0; i < raw_clusters.length(); i = i + 1 {
    let (cx, cy, mp, cnt) = raw_clusters[i]
    let mut found = false
    for j = 0; j < merged.length(); j = j + 1 {
      let (mx, my, mmp, mcnt) = merged[j]
      let d2 = (cx - mx) * (cx - mx) + (cy - my) * (cy - my)
      if d2 < 64.0 {
        let tot = mcnt + cnt
        merged[j] = (
          (mx * mcnt.to_double() + cx * cnt.to_double()) / tot.to_double(),
          (my * mcnt.to_double() + cy * cnt.to_double()) / tot.to_double(),
          (mmp * mcnt.to_double() + mp * cnt.to_double()) / tot.to_double(),
          tot,
        )
        found = true
        break
      }
    }
    if !found {
      merged.push((cx, cy, mp, cnt))
    }
  }

  // Sort descending by hit count
  for i = 0; i < merged.length(); i = i + 1 {
    for j = i + 1; j < merged.length(); j = j + 1 {
      if merged[j].3 > merged[i].3 {
        let tmp = merged[i]
        merged[i] = merged[j]
        merged[j] = tmp
      }
    }
  }

  let hits : Array[FinderHit] = []
  let limit = if merged.length() < 3 { merged.length() } else { 3 }
  for i = 0; i < limit; i = i + 1 {
    hits.push({ x: merged[i].0, y: merged[i].1, module_px: merged[i].2 })
  }
  order_finder_tl_tr_bl(hits)
}

///| Order 3 finder centers into [TL, TR, BL] using right-angle & cross-product orientation
fn order_finder_tl_tr_bl(hits : Array[FinderHit]) -> Array[FinderHit] {
  if hits.length() != 3 {
    return hits
  }
  fn dist2(a : FinderHit, b : FinderHit) -> Double {
    let dx = a.x - b.x
    let dy = a.y - b.y
    dx * dx + dy * dy
  }
  let d01 = dist2(hits[0], hits[1])
  let d12 = dist2(hits[1], hits[2])
  let d02 = dist2(hits[0], hits[2])

  let (tl, p1, p2) = if d12 >= d01 && d12 >= d02 {
    (hits[0], hits[1], hits[2])
  } else if d02 >= d01 && d02 >= d12 {
    (hits[1], hits[0], hits[2])
  } else {
    (hits[2], hits[0], hits[1])
  }

  // Cross product (p1 - tl) x (p2 - tl): in image coords (y down), TR x BL > 0
  let cross = (p1.x - tl.x) * (p2.y - tl.y) - (p1.y - tl.y) * (p2.x - tl.x)
  if cross > 0.0 {
    [tl, p1, p2]
  } else {
    [tl, p2, p1]
  }
}

///| Solve 3x3 homography mapping QR module coords (u, v) -> image (x, y) via 4-point DLT
pub fn solve_homography(
  src_pts : Array[(Double, Double)],
  dst_pts : Array[(Double, Double)],
) -> FixedArray[Double] {
  // 8x8 linear system for h[0..7] with h[8] = 1
  let a = FixedArray::make(8 * 9, 0.0)
  for i = 0; i < 4; i = i + 1 {
    let (u, v) = src_pts[i]
    let (x, y) = dst_pts[i]
    let r0 = i * 2
    a[r0 * 9 + 0] = u
    a[r0 * 9 + 1] = v
    a[r0 * 9 + 2] = 1.0
    a[r0 * 9 + 6] = -u * x
    a[r0 * 9 + 7] = -v * x
    a[r0 * 9 + 8] = x

    let r1 = i * 2 + 1
    a[r1 * 9 + 3] = u
    a[r1 * 9 + 4] = v
    a[r1 * 9 + 5] = 1.0
    a[r1 * 9 + 6] = -u * y
    a[r1 * 9 + 7] = -v * y
    a[r1 * 9 + 8] = y
  }

  for col = 0; col < 8; col = col + 1 {
    let mut piv = col
    let mut best = a[col * 9 + col].abs()
    for r = col + 1; r < 8; r = r + 1 {
      let av = a[r * 9 + col].abs()
      if av > best {
        best = av
        piv = r
      }
    }
    if piv != col {
      for k = 0; k < 9; k = k + 1 {
        let tmp = a[col * 9 + k]
        a[col * 9 + k] = a[piv * 9 + k]
        a[piv * 9 + k] = tmp
      }
    }
    let inv_d = 1.0 / (if a[col * 9 + col].abs() > 1.0e-12 { a[col * 9 + col] } else { 1.0e-12 })
    for k = 0; k < 9; k = k + 1 {
      a[col * 9 + k] = a[col * 9 + k] * inv_d
    }
    for r = 0; r < 8; r = r + 1 {
      if r != col {
        let f = a[r * 9 + col]
        for k = 0; k < 9; k = k + 1 {
          a[r * 9 + k] = a[r * 9 + k] - f * a[col * 9 + k]
        }
      }
    }
  }

  let h = FixedArray::make(9, 1.0)
  for i = 0; i < 8; i = i + 1 {
    h[i] = a[i * 9 + 8]
  }
  h
}

///| Refine alignment pattern center at QR (18.5, 18.5) near affine estimate
pub fn locate_alignment_center(
  img : FixedArray[Int],
  tl : FinderHit,
  tr : FinderHit,
  bl : FinderHit,
) -> (Double, Double) {
  // Affine prediction for module (18.5, 18.5) from finder centers (3.5, 3.5), (21.5, 3.5), (3.5, 21.5)
  let t = 15.0 / 18.0
  let est_x = tl.x + t * (tr.x - tl.x) + t * (bl.x - tl.x)
  let est_y = tl.y + t * (tr.y - tl.y) + t * (bl.y - tl.y)
  let radius = (tl.module_px * 3.0).to_int() + 4
  let cx0 = est_x.to_int()
  let cy0 = est_y.to_int()

  // Search local dark alignment center dot weighted by 1-module dark core
  let mut best_score = 1.0e18
  let mut best_x = est_x
  let mut best_y = est_y
  for dy = -radius; dy <= radius; dy = dy + 1 {
    let py = cy0 + dy
    if py < 3 || py >= img_h - 3 {
      continue
    }
    for dx = -radius; dx <= radius; dx = dx + 1 {
      let px = cx0 + dx
      if px < 3 || px >= img_w - 3 {
        continue
      }
      let center_val = img[py * img_w + px].to_double()
      // Alignment dot is dark surrounded by light ring at ~1.5 modules
      let r_off = (tl.module_px * 1.4).to_int() + 1
      let ring = (img[(py - r_off) * img_w + px] +
        img[(py + r_off) * img_w + px] +
        img[py * img_w + (px - r_off)] +
        img[py * img_w + (px + r_off)]).to_double() *
        0.25
      let score = center_val - 0.65 * ring + 0.25 * (dx * dx + dy * dy).to_double()
      if score < best_score {
        best_score = score
        best_x = px.to_double()
        best_y = py.to_double()
      }
    }
  }
  (best_x, best_y)
}

///| Sample 25x25 QR module grid using rectified 3x3 homography
pub fn sample_qr_grid(
  img : FixedArray[Int],
  h_mat : FixedArray[Double],
) -> FixedArray[Int] {
  let vals = FixedArray::make(qr_size * qr_size, 0)
  let mut sum = 0
  for r = 0; r < qr_size; r = r + 1 {
    let v = r.to_double() + 0.5
    for c = 0; c < qr_size; c = c + 1 {
      let u = c.to_double() + 0.5
      let w = h_mat[6] * u + h_mat[7] * v + h_mat[8]
      let sx = (h_mat[0] * u + h_mat[1] * v + h_mat[2]) / w
      let sy = (h_mat[3] * u + h_mat[4] * v + h_mat[5]) / w
      let ix = sx.to_int().max(0).min(img_w - 1)
      let iy = sy.to_int().max(0).min(img_h - 1)
      let p = img[iy * img_w + ix]
      vals[r * qr_size + c] = p
      sum = sum + p
    }
  }
  let thresh = sum / (qr_size * qr_size)
  let bits = FixedArray::make(qr_size * qr_size, 0)
  for i = 0; i < qr_size * qr_size; i = i + 1 {
    bits[i] = if vals[i] < thresh { 1 } else { 0 }
  }
  bits
}
