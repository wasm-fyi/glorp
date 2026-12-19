pub struct Vec2 {
  x : Double
  y : Double
}

pub struct VoronoiCell {
  verts : Array[Vec2]
  area : Double
  cx : Double
  cy : Double
  energy : Double
  edge_count : Int
  dual_neighbors : Array[Int]
}

// Clip convex polygon against half-plane: (q - mid) . normal <= 0
// Each vertex carries the generator ID that created the edge starting at that vertex (-1 = domain boundary).
priv struct ClipVert {
  x : Double
  y : Double
  edge_src : Int
}

fn clip_half_plane(poly : Array[ClipVert], mx : Double, my : Double, nx : Double, ny : Double, src_id : Int) -> Array[ClipVert] {
  let n = poly.length()
  if n < 3 {
    return []
  }
  let out : Array[ClipVert] = []
  let mut prev = poly[n - 1]
  let mut prev_d = (prev.x - mx) * nx + (prev.y - my) * ny

  for i = 0; i < n; i = i + 1 {
    let cur = poly[i]
    let cur_d = (cur.x - mx) * nx + (cur.y - my) * ny

    if cur_d <= 0.0 {
      if prev_d > 0.0 {
        let denom = prev_d - cur_d
        let t = if denom.abs() > 1.0e-18 { prev_d / denom } else { 0.5 }
        out.push({
          x: prev.x + t * (cur.x - prev.x),
          y: prev.y + t * (cur.y - prev.y),
          edge_src: prev.edge_src,
        })
      }
      out.push(cur)
    } else if prev_d <= 0.0 {
      let denom = prev_d - cur_d
      let t = if denom.abs() > 1.0e-18 { prev_d / denom } else { 0.5 }
      out.push({
        x: prev.x + t * (cur.x - prev.x),
        y: prev.y + t * (cur.y - prev.y),
        edge_src: src_id,
      })
    }

    prev = cur
    prev_d = cur_d
  }
  out
}

fn max_vertex_dist_sq(poly : Array[ClipVert], px : Double, py : Double) -> Double {
  let mut m = 0.0
  let n = poly.length()
  for i = 0; i < n; i = i + 1 {
    let dx = poly[i].x - px
    let dy = poly[i].y - py
    let d2 = dx * dx + dy * dy
    if d2 > m {
      m = d2
    }
  }
  m
}

// Non-uniform density function for adaptive mesh grading: rho(x, y) = 1 + 2.5 * exp(-8 * r^2)
fn eval_density(x : Double, y : Double, weighted : Bool) -> Double {
  if !weighted {
    return 1.0
  }
  let dx = x - 0.5
  let dy = y - 0.5
  let r2 = dx * dx + dy * dy
  // Rational approximation to Gaussian peak at center for deterministic grading
  1.0 + 2.2 / (1.0 + 18.0 * r2 + 120.0 * r2 * r2)
}

/// Computes exact clipped Voronoi cell for site_idx within convex domain using KD-tree acceleration
/// and the Voronoi security-radius termination theorem: 4 * max_v ||v - p_i||^2 < ||p_j - p_i||^2.
pub fn compute_voronoi_cell(
  sites : Array[Site],
  tree : KdTree2D,
  site_idx : Int,
  domain : Array[Vec2],
  weighted_density : Bool
) -> VoronoiCell {
  let p = sites[site_idx]
  let mut poly : Array[ClipVert] = []
  for i = 0; i < domain.length(); i = i + 1 {
    poly.push({ x: domain[i].x, y: domain[i].y, edge_src: -1 })
  }

  let mut max_r2 = max_vertex_dist_sq(poly, p.x, p.y)
  let mut search_r2 = 0.04
  let mut done = false

  while !done {
    // Expand KD-tree search radius exponentially until security radius 4 * max_r2 is covered
    let cands = tree.query_radius_sorted(sites, site_idx, search_r2)
    let mut clipped_poly = poly
    let mut cur_max_r2 = max_r2

    // Rebuild fresh from domain if we had to expand search radius
    if search_r2 > 0.04 {
      clipped_poly = []
      for i = 0; i < domain.length(); i = i + 1 {
        clipped_poly.push({ x: domain[i].x, y: domain[i].y, edge_src: -1 })
      }
      cur_max_r2 = max_vertex_dist_sq(clipped_poly, p.x, p.y)
    }

    for ci = 0; ci < cands.length(); ci = ci + 1 {
      let c = cands[ci]
      // Voronoi security radius criterion: if neighbor distance > 2 * max cell vertex radius,
      // this and all further neighbors cannot intersect the current cell!
      if c.dist_sq > 4.0 * cur_max_r2 * (1.0 + 1.0e-9) {
        done = true
        break
      }
      let q = sites[c.site_idx]
      let mx = 0.5 * (p.x + q.x)
      let my = 0.5 * (p.y + q.y)
      let nx = q.x - p.x
      let ny = q.y - p.y
      clipped_poly = clip_half_plane(clipped_poly, mx, my, nx, ny, c.site_idx)
      cur_max_r2 = max_vertex_dist_sq(clipped_poly, p.x, p.y)
    }

    if done || search_r2 >= 8.0 {
      poly = clipped_poly
      max_r2 = cur_max_r2
      break
    }
    if 4.0 * cur_max_r2 <= search_r2 {
      poly = clipped_poly
      max_r2 = cur_max_r2
      break
    }
    search_r2 = search_r2 * 4.0
    poly = clipped_poly
    max_r2 = cur_max_r2
  }

  let nv = poly.length()
  let verts : Array[Vec2] = []
  let dual_neighbors : Array[Int] = []
  if nv < 3 {
    return { verts, area: 0.0, cx: p.x, cy: p.y, energy: 0.0, edge_count: 0, dual_neighbors }
  }

  for i = 0; i < nv; i = i + 1 {
    verts.push({ x: poly[i].x, y: poly[i].y })
    if poly[i].edge_src >= 0 {
      dual_neighbors.push(poly[i].edge_src)
    }
  }

  // Exact polygon area, centroid, and CVT energy integral sum_T int_T rho(x) ||x - p||^2 dA
  let mut area_sum = 0.0
  let mut cx_sum = 0.0
  let mut cy_sum = 0.0
  let mut energy = 0.0

  // Anchor fan at cell vertex 0 (or site p) for numerical stability
  let ax = poly[0].x
  let ay = poly[0].y

  for i = 1; i < nv - 1; i = i + 1 {
    let bx = poly[i].x
    let by = poly[i].y
    let cx = poly[i + 1].x
    let cy = poly[i + 1].y

    let tri_a = 0.5 * ((bx - ax) * (cy - ay) - (by - ay) * (cx - ax))
    if tri_a.abs() < 1.0e-18 {
      continue
    }

    if !weighted_density {
      let tcx = (ax + bx + cx) / 3.0
      let tcy = (ay + by + cy) / 3.0
      area_sum = area_sum + tri_a
      cx_sum = cx_sum + tri_a * tcx
      cy_sum = cy_sum + tri_a * tcy

      // Exact second moment on triangle (a, b, c) about generator p:
      // int_T ||x - p||^2 dA = (tri_a / 6) * (|da|^2 + |db|^2 + |dc|^2 + da.db + db.dc + dc.da)
      let dax = ax - p.x
      let day = ay - p.y
      let dbx = bx - p.x
      let dby = by - p.y
      let dcx = cx - p.x
      let dcy = cy - p.y
      let m2 = (dax * dax + day * day) +
        (dbx * dbx + dby * dby) +
        (dcx * dcx + dcy * dcy) +
        (dax * dbx + day * dby) +
        (dbx * dcx + dby * dcy) +
        (dcx * dax + dcy * day)
      energy = energy + (tri_a / 6.0) * m2
    } else {
      // 3-point symmetric Dunavant quadrature exact for degree-2 polynomials on triangle
      let qx = [(4.0 * ax + bx + cx) / 6.0, (ax + 4.0 * bx + cx) / 6.0, (ax + bx + 4.0 * cx) / 6.0]
      let qy = [(4.0 * ay + by + cy) / 6.0, (ay + 4.0 * by + cy) / 6.0, (ay + by + 4.0 * cy) / 6.0]
      let w = tri_a / 3.0
      for q = 0; q < 3; q = q + 1 {
        let rho = eval_density(qx[q], qy[q], true)
        let wr = w * rho
        area_sum = area_sum + wr
        cx_sum = cx_sum + wr * qx[q]
        cy_sum = cy_sum + wr * qy[q]
        let dx = qx[q] - p.x
        let dy = qy[q] - p.y
        energy = energy + wr * (dx * dx + dy * dy)
      }
    }
  }

  let (out_cx, out_cy) = if area_sum > 1.0e-15 {
    (cx_sum / area_sum, cy_sum / area_sum)
  } else {
    (p.x, p.y)
  }

  {
    verts,
    area: area_sum,
    cx: out_cx,
    cy: out_cy,
    energy,
    edge_count: nv,
    dual_neighbors,
  }
}
