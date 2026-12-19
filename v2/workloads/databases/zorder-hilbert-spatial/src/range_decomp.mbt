// Adaptive Space-Filling Curve Range Decomposition (2D & 3D Z-order and Hilbert)
// Splits bounding boxes recursively into curve key intervals and merges minimal gaps

pub struct CurveInterval {
  lo : UInt64
  hi : UInt64
}

pub struct Box2D {
  min_x : UInt
  min_y : UInt
  max_x : UInt
  max_y : UInt
}

pub struct Box3D {
  min_x : UInt
  min_y : UInt
  min_z : UInt
  max_x : UInt
  max_y : UInt
  max_z : UInt
}

pub fn Box2D::contains(self : Box2D, x : UInt, y : UInt) -> Bool {
  x >= self.min_x && x <= self.max_x && y >= self.min_y && y <= self.max_y
}

pub fn Box3D::contains(self : Box3D, x : UInt, y : UInt, z : UInt) -> Bool {
  x >= self.min_x &&
  x <= self.max_x &&
  y >= self.min_y &&
  y <= self.max_y &&
  z >= self.min_z &&
  z <= self.max_z
}

fn merge_intervals_to_budget(
  intervals : Array[CurveInterval],
  max_ranges : Int
) -> Array[CurveInterval] {
  if intervals.length() <= 1 {
    return intervals
  }
  intervals.sort_by(fn(a, b) {
    if a.lo < b.lo {
      -1
    } else if a.lo > b.lo {
      1
    } else if a.hi < b.hi {
      -1
    } else if a.hi > b.hi {
      1
    } else {
      0
    }
  })

  // Merge directly adjacent or overlapping intervals
  let merged : Array[CurveInterval] = []
  let mut cur = intervals[0]
  for i = 1; i < intervals.length(); i = i + 1 {
    let nxt = intervals[i]
    if nxt.lo <= cur.hi + 1UL {
      let hi = if nxt.hi > cur.hi { nxt.hi } else { cur.hi }
      cur = { lo: cur.lo, hi }
    } else {
      merged.push(cur)
      cur = nxt
    }
  }
  merged.push(cur)

  // Greedily merge smallest gaps until <= max_ranges
  while merged.length() > max_ranges {
    let mut best_idx = 0
    let mut best_gap = merged[1].lo - merged[0].hi
    for i = 1; i + 1 < merged.length(); i = i + 1 {
      let gap = merged[i + 1].lo - merged[i].hi
      if gap < best_gap {
        best_gap = gap
        best_idx = i
      }
    }
    let a = merged[best_idx]
    let b = merged[best_idx + 1]
    merged[best_idx] = { lo: a.lo, hi: if b.hi > a.hi { b.hi } else { a.hi } }
    ignore(merged.remove(best_idx + 1))
  }
  merged
}

priv struct QuadNode {
  x0 : UInt
  y0 : UInt
  level : Int // remaining bit depth
  curve_lo : UInt64
}

pub fn decompose_box2d(
  box : Box2D,
  bits : Int,
  use_hilbert : Bool,
  max_ranges : Int
) -> Array[CurveInterval] {
  let out : Array[CurveInterval] = []
  let queue : Array[QuadNode] = [{ x0: 0U, y0: 0U, level: bits, curve_lo: 0UL }]
  let soft_limit = max_ranges * 3

  let mut head = 0
  while head < queue.length() {
    let node = queue[head]
    head += 1

    let size = 1U << node.level
    let x1 = node.x0 + size - 1U
    let y1 = node.y0 + size - 1U

    // Disjoint check
    if x1 < box.min_x || node.x0 > box.max_x || y1 < box.min_y || node.y0 > box.max_y {
      continue
    }

    let cell_span = 1UL << (node.level * 2)
    let curve_hi = node.curve_lo + cell_span - 1UL

    // Full containment or leaf or queue budget reached
    let contained =
      node.x0 >= box.min_x &&
      x1 <= box.max_x &&
      node.y0 >= box.min_y &&
      y1 <= box.max_y
    if contained || node.level == 0 || (queue.length() - head + out.length()) >= soft_limit {
      out.push({ lo: node.curve_lo, hi: curve_hi })
      continue
    }

    let child_level = node.level - 1
    let half = 1U << child_level
    let child_span = 1UL << (child_level * 2)

    for qy = 0U; qy < 2U; qy = qy + 1U {
      for qx = 0U; qx < 2U; qx = qx + 1U {
        let cx = node.x0 + qx * half
        let cy = node.y0 + qy * half
        let c_lo = if use_hilbert {
          let code = hilbert2d_encode(bits, cx, cy)
          // Align to quadrant start
          code & (child_span - 1UL).lnot()
        } else {
          morton2d_encode(cx, cy)
        }
        queue.push({ x0: cx, y0: cy, level: child_level, curve_lo: c_lo })
      }
    }
  }

  merge_intervals_to_budget(out, max_ranges)
}

priv struct OctNode {
  x0 : UInt
  y0 : UInt
  z0 : UInt
  level : Int
  curve_lo : UInt64
}

pub fn decompose_box3d(
  box : Box3D,
  bits : Int,
  use_hilbert : Bool,
  max_ranges : Int
) -> Array[CurveInterval] {
  let out : Array[CurveInterval] = []
  let queue : Array[OctNode] = [{ x0: 0U, y0: 0U, z0: 0U, level: bits, curve_lo: 0UL }]
  let soft_limit = max_ranges * 4

  let mut head = 0
  while head < queue.length() {
    let node = queue[head]
    head += 1

    let size = 1U << node.level
    let x1 = node.x0 + size - 1U
    let y1 = node.y0 + size - 1U
    let z1 = node.z0 + size - 1U

    if x1 < box.min_x ||
      node.x0 > box.max_x ||
      y1 < box.min_y ||
      node.y0 > box.max_y ||
      z1 < box.min_z ||
      node.z0 > box.max_z {
      continue
    }

    let cell_span = 1UL << (node.level * 3)
    let curve_hi = node.curve_lo + cell_span - 1UL

    let contained =
      node.x0 >= box.min_x &&
      x1 <= box.max_x &&
      node.y0 >= box.min_y &&
      y1 <= box.max_y &&
      node.z0 >= box.min_z &&
      z1 <= box.max_z

    if contained || node.level == 0 || (queue.length() - head + out.length()) >= soft_limit {
      out.push({ lo: node.curve_lo, hi: curve_hi })
      continue
    }

    let child_level = node.level - 1
    let half = 1U << child_level
    let child_span = 1UL << (child_level * 3)

    for qz = 0U; qz < 2U; qz = qz + 1U {
      for qy = 0U; qy < 2U; qy = qy + 1U {
        for qx = 0U; qx < 2U; qx = qx + 1U {
          let cx = node.x0 + qx * half
          let cy = node.y0 + qy * half
          let cz = node.z0 + qz * half
          let c_lo = if use_hilbert {
            hilbert3d_encode(bits, cx, cy, cz) & (child_span - 1UL).lnot()
          } else {
            morton3d_encode(cx, cy, cz)
          }
          queue.push({ x0: cx, y0: cy, z0: cz, level: child_level, curve_lo: c_lo })
        }
      }
    }
  }

  merge_intervals_to_budget(out, max_ranges)
}
