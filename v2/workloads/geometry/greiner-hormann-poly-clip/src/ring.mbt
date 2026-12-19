// Circular doubly-linked vertex ring, even-odd point-in-polygon test,
// segment intersection, and signed polygon area/perimeter helpers.

pub struct Pt2 {
  x : Double
  y : Double
}

pub struct GhNode {
  x : Double
  y : Double
  mut next : Int
  mut prev : Int
  mut neighbor : Int
  alpha : Double
  is_intersect : Bool
  is_subj : Bool
  mut entry : Bool
  mut visited : Bool
}

pub fn poly_signed_area(pts : Array[Pt2]) -> Double {
  let n = pts.length()
  if n < 3 {
    return 0.0
  }
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let j = (i + 1) % n
    sum = sum + (pts[i].x * pts[j].y - pts[j].x * pts[i].y)
  }
  0.5 * sum
}

pub fn poly_perimeter(pts : Array[Pt2]) -> Double {
  let n = pts.length()
  if n < 2 {
    return 0.0
  }
  let mut perim = 0.0
  for i = 0; i < n; i = i + 1 {
    let j = (i + 1) % n
    let dx = pts[j].x - pts[i].x
    let dy = pts[j].y - pts[i].y
    perim = perim + (dx * dx + dy * dy).sqrt()
  }
  perim
}

// Even-odd point-in-polygon test (supports self-intersecting polygons naturally)
pub fn point_in_poly_even_odd(px : Double, py : Double, poly : Array[Pt2]) -> Bool {
  let n = poly.length()
  let mut inside = false
  let mut j = n - 1
  for i = 0; i < n; i = i + 1 {
    let xi = poly[i].x
    let yi = poly[i].y
    let xj = poly[j].x
    let yj = poly[j].y
    let cond = (yi > py) != (yj > py)
    if cond {
      let x_int = (xj - xi) * (py - yi) / (yj - yi) + xi
      if px < x_int {
        inside = !inside
      }
    }
    j = i
  }
  inside
}

// Proper segment-segment intersection returning (hit, ix, iy, ua, ub)
pub fn intersect_segments(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
  dx : Double,
  dy : Double,
) -> (Bool, Double, Double, Double, Double) {
  let abx = bx - ax
  let aby = by - ay
  let cdx = dx - cx
  let cdy = dy - cy
  let denom = abx * cdy - aby * cdx
  if denom.abs() <= 1.0e-12 {
    return (false, 0.0, 0.0, 0.0, 0.0)
  }
  let acx = cx - ax
  let acy = cy - ay
  let ua = (acx * cdy - acy * cdx) / denom
  let ub = (acx * aby - acy * abx) / denom
  if ua > 1.0e-9 && ua < 1.0 - 1.0e-9 && ub > 1.0e-9 && ub < 1.0 - 1.0e-9 {
    (true, ax + ua * abx, ay + ua * aby, ua, ub)
  } else {
    (false, 0.0, 0.0, 0.0, 0.0)
  }
}

pub fn alloc_ring(
  nodes : Array[GhNode],
  poly : Array[Pt2],
  is_subj : Bool,
) -> Array[Int] {
  let n = poly.length()
  let orig_ids : Array[Int] = []
  let base = nodes.length()
  for i = 0; i < n; i = i + 1 {
    let id = base + i
    orig_ids.push(id)
    nodes.push({
      x: poly[i].x,
      y: poly[i].y,
      next: base + (i + 1) % n,
      prev: base + (i + n - 1) % n,
      neighbor: -1,
      alpha: 0.0,
      is_intersect: false,
      is_subj,
      entry: false,
      visited: false,
    })
  }
  orig_ids
}

// Insert intersection node `new_id` into ring segment [seg_start .. seg_end] sorted by `alpha`
pub fn insert_sorted_alpha(
  nodes : Array[GhNode],
  seg_start : Int,
  seg_end : Int,
  new_id : Int,
) -> Unit {
  let alpha = nodes[new_id].alpha
  let mut cur = nodes[seg_start].next
  while cur != seg_end && nodes[cur].is_intersect && nodes[cur].alpha < alpha {
    cur = nodes[cur].next
  }
  let prev_node = nodes[cur].prev
  nodes[new_id].prev = prev_node
  nodes[new_id].next = cur
  nodes[prev_node].next = new_id
  nodes[cur].prev = new_id
}
