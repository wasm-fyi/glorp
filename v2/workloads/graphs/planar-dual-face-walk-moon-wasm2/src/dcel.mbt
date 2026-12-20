pub struct Vertex {
  id : Int
  x : Int64
  y : Int64
  mut inc_he : Int
}

pub struct HalfEdge {
  id : Int
  origin : Int
  dest : Int
  twin : Int
  mut next : Int
  mut prev : Int
  mut face : Int
  edge_id : Int
  weight : Int64
}

pub struct Face {
  id : Int
  start_he : Int
  deg : Int
  area2 : Int64
  is_outer : Bool
}

pub struct DCEL {
  verts : Array[Vertex]
  half_edges : Array[HalfEdge]
  faces : Array[Face]
  outer_face : Int
  euler_ok : Bool
}

pub fn mix64(x : UInt64) -> UInt64 {
  let mut z = x + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn fnv_step(h : UInt64, val : UInt64) -> UInt64 {
  (h ^ val) * 1099511628211UL
}

fn half_plane(dx : Int64, dy : Int64) -> Int {
  // 0 for upper half-plane (dy > 0 or (dy == 0 && dx > 0)), 1 otherwise
  if dy > 0L || (dy == 0L && dx > 0L) {
    0
  } else {
    1
  }
}

fn cmp_angle_ccw(
  dx1 : Int64,
  dy1 : Int64,
  dx2 : Int64,
  dy2 : Int64,
) -> Int {
  let hp1 = half_plane(dx1, dy1)
  let hp2 = half_plane(dx2, dy2)
  if hp1 != hp2 {
    return if hp1 < hp2 { -1 } else { 1 }
  }
  let cross = dx1 * dy2 - dy1 * dx2
  if cross > 0L {
    -1
  } else if cross < 0L {
    1
  } else {
    0
  }
}

pub fn DCEL::build(
  xs : Array[Int64],
  ys : Array[Int64],
  edges : Array[(Int, Int, Int64)],
) -> DCEL {
  let n = xs.length()
  let m = edges.length()
  let verts : Array[Vertex] = Array::makei(n, fn(i) {
    { id: i, x: xs[i], y: ys[i], inc_he: -1 }
  })
  let half_edges : Array[HalfEdge] = []
  let out_lists : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })

  for eid = 0; eid < m; eid = eid + 1 {
    let (u, v, w) = edges[eid]
    let h0 = eid * 2
    let h1 = eid * 2 + 1
    half_edges.push({
      id: h0,
      origin: u,
      dest: v,
      twin: h1,
      next: -1,
      prev: -1,
      face: -1,
      edge_id: eid,
      weight: w,
    })
    half_edges.push({
      id: h1,
      origin: v,
      dest: u,
      twin: h0,
      next: -1,
      prev: -1,
      face: -1,
      edge_id: eid,
      weight: w,
    })
    out_lists[u].push(h0)
    out_lists[v].push(h1)
  }

  // Sort outgoing half-edges CCW around each vertex and wire twin(ccw_{i+1}).next = ccw_i
  for u = 0; u < n; u = u + 1 {
    let list = out_lists[u]
    let k = list.length()
    if k == 0 {
      continue
    }
    let ux = verts[u].x
    let uy = verts[u].y
    for i = 1; i < k; i = i + 1 {
      let he_id = list[i]
      let dst = half_edges[he_id].dest
      let dx = verts[dst].x - ux
      let dy = verts[dst].y - uy
      let mut j = i - 1
      while j >= 0 {
        let prev_he = list[j]
        let pdst = half_edges[prev_he].dest
        let pdx = verts[pdst].x - ux
        let pdy = verts[pdst].y - uy
        if cmp_angle_ccw(dx, dy, pdx, pdy) < 0 {
          list[j + 1] = prev_he
          j -= 1
        } else {
          break
        }
      }
      list[j + 1] = he_id
    }
    verts[u].inc_he = list[0]
    for i = 0; i < k; i = i + 1 {
      let cur = list[i]
      let ccw_next = list[(i + 1) % k]
      let tw = half_edges[ccw_next].twin
      half_edges[tw].next = cur
      half_edges[cur].prev = tw
    }
  }

  // Walk face loops
  let faces : Array[Face] = []
  let mut outer_face = 0
  let mut min_area2 = 9223372036854775807L
  let total_he = half_edges.length()
  for start_he = 0; start_he < total_he; start_he = start_he + 1 {
    if half_edges[start_he].face != -1 {
      continue
    }
    let fid = faces.length()
    let mut cur = start_he
    let mut deg = 0
    let mut area2 = 0L
    while true {
      half_edges[cur].face = fid
      let u = half_edges[cur].origin
      let v = half_edges[cur].dest
      area2 += verts[u].x * verts[v].y - verts[u].y * verts[v].x
      deg += 1
      cur = half_edges[cur].next
      if cur == start_he || cur == -1 || deg > total_he {
        break
      }
    }
    let is_outer = area2 < 0L
    if area2 < min_area2 {
      min_area2 = area2
      outer_face = fid
    }
    faces.push({ id: fid, start_he, deg, area2, is_outer })
  }

  // Verify V - E + F == 2 and unique negative-area outer face
  let mut neg_faces = 0
  for i = 0; i < faces.length(); i = i + 1 {
    if faces[i].area2 < 0L {
      neg_faces += 1
    }
  }
  let euler_ok = (n - m + faces.length() == 2) && neg_faces == 1
  { verts, half_edges, faces, outer_face, euler_ok }
}
