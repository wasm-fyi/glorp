pub struct PowerCell {
  site_id : Int
  verts : Array[Point]
  area : Double
  centroid : Point
}

pub struct AABB {
  min_x : Double
  max_x : Double
  min_y : Double
  max_y : Double
}

fn compute_aabb(poly : Array[Point]) -> AABB {
  let mut min_x = poly[0].x
  let mut max_x = poly[0].x
  let mut min_y = poly[0].y
  let mut max_y = poly[0].y
  for i = 1; i < poly.length(); i = i + 1 {
    let p = poly[i]
    if p.x < min_x {
      min_x = p.x
    }
    if p.x > max_x {
      max_x = p.x
    }
    if p.y < min_y {
      min_y = p.y
    }
    if p.y > max_y {
      max_y = p.y
    }
  }
  { min_x, max_x, min_y, max_y }
}

// Clip convex polygon `poly` against half-plane: nx * x + ny * y <= c.
// Writes output into `out` (reused buffer) and returns whether any vertices remain.
pub fn clip_halfplane(
  poly : Array[Point],
  out : Array[Point],
  nx : Double,
  ny : Double,
  c : Double
) -> Bool {
  out.clear()
  let n = poly.length()
  if n == 0 {
    return false
  }
  let eps = 1.0e-12
  let mut prev = poly[n - 1]
  let mut prev_d = nx * prev.x + ny * prev.y - c
  let mut prev_in = prev_d <= eps

  for i = 0; i < n; i = i + 1 {
    let curr = poly[i]
    let curr_d = nx * curr.x + ny * curr.y - c
    let curr_in = curr_d <= eps

    if curr_in != prev_in {
      let denom = prev_d - curr_d
      if denom > 1.0e-18 || denom < -1.0e-18 {
        let t = prev_d / denom
        let ix = prev.x + t * (curr.x - prev.x)
        let iy = prev.y + t * (curr.y - prev.y)
        out.push(pt(ix, iy))
      }
    }
    if curr_in {
      out.push(curr)
    }
    prev = curr
    prev_d = curr_d
    prev_in = curr_in
  }
  out.length() >= 3
}

pub fn build_power_diagram(
  sites : Array[Site],
  domain : Array[Point]
) -> Array[PowerCell] {
  let n = sites.length()
  let cells : Array[PowerCell] = Array(capacity=n)

  // Precompute power offsets (|p|^2 - w) for radical-axis plane equations
  let pow_off : Array[Double] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    let s = sites[i]
    pow_off.push(s.x * s.x + s.y * s.y - s.w)
  }

  let buf_a : Array[Point] = Array(capacity=32)
  let buf_b : Array[Point] = Array(capacity=32)

  // Sort candidate order indices per site? We reuse an index list sorted by distance
  let order : Array[Int] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    order.push(i)
  }

  for i = 0; i < n; i = i + 1 {
    let si = sites[i]
    let oi = pow_off[i]

    // Initialize cell buffer from bounding domain
    buf_a.clear()
    for k = 0; k < domain.length(); k = k + 1 {
      buf_a.push(domain[k])
    }
    let mut active = buf_a
    let mut scratch = buf_b
    let mut box = compute_aabb(active)
    let mut alive = true

    // Sort indices by Euclidean distance from site i so nearest bisectors clip first
    // (rapidly shrinks the cell AABB so faraway sites are pruned in O(1))
    order.sort_by(fn(a, b) {
      let sa = sites[a]
      let sb = sites[b]
      let da = (sa.x - si.x) * (sa.x - si.x) + (sa.y - si.y) * (sa.y - si.y)
      let db = (sb.x - si.x) * (sb.x - si.x) + (sb.y - si.y) * (sb.y - si.y)
      if da < db {
        -1
      } else if da > db {
        1
      } else {
        0
      }
    })

    for idx = 0; idx < n; idx = idx + 1 {
      let j = order[idx]
      if j == i {
        continue
      }
      let sj = sites[j]
      let nx = sj.x - si.x
      let ny = sj.y - si.y
      let c = 0.5 * (pow_off[j] - oi)

      // Degenerate coincident sites: keep lower-id / higher-weight
      if nx * nx + ny * ny < 1.0e-18 {
        if c < 0.0 || (c == 0.0 && j < i) {
          alive = false
          break
        }
        continue
      }

      // Fast AABB test: max value of (nx*x + ny*y - c) over current cell AABB
      let max_x = if nx >= 0.0 { box.max_x } else { box.min_x }
      let max_y = if ny >= 0.0 { box.max_y } else { box.min_y }
      if nx * max_x + ny * max_y - c <= 1.0e-12 {
        // Entire cell is strictly inside the half-plane; no clipping needed!
        continue
      }

      let min_x = if nx >= 0.0 { box.min_x } else { box.max_x }
      let min_y = if ny >= 0.0 { box.min_y } else { box.max_y }
      if nx * min_x + ny * min_y - c > 1.0e-12 {
        // Entire cell is strictly outside the half-plane; site is hidden!
        alive = false
        break
      }

      if !clip_halfplane(active, scratch, nx, ny, c) {
        alive = false
        break
      }
      let tmp = active
      active = scratch
      scratch = tmp
      box = compute_aabb(active)
    }

    if alive {
      let (area, centroid) = polygon_area_and_centroid(active)
      if area > 1.0e-12 {
        cells.push({
          site_id: si.id,
          verts: active.copy(),
          area,
          centroid,
        })
      } else {
        cells.push({
          site_id: si.id,
          verts: [],
          area: 0.0,
          centroid: pt(si.x, si.y),
        })
      }
    } else {
      cells.push({
        site_id: si.id,
        verts: [],
        area: 0.0,
        centroid: pt(si.x, si.y),
      })
    }
  }
  cells
}
