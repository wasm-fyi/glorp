// Indexed Half-Edge Mesh representation supporting arbitrary-degree faces,
// boundary loops, and semi-sharp edge creases.

priv struct HEVertex {
  pos : Vec3
  mut half_edge : Int // one outgoing half-edge (-1 if isolated)
  mut is_boundary : Bool
}

priv struct HEHalfEdge {
  origin : Int
  dest : Int
  mut twin : Int // -1 on boundary
  next : Int
  prev : Int
  face : Int
  mut edge : Int
}

priv struct HEEdge {
  he0 : Int
  he1 : Int // -1 if boundary edge
  sharpness : Double
  is_boundary : Bool
}

priv struct HEFace {
  half_edge : Int
  degree : Int
}

priv struct HalfEdgeMesh {
  verts : Array[HEVertex]
  half_edges : Array[HEHalfEdge]
  edges : Array[HEEdge]
  faces : Array[HEFace]
}

priv struct EdgeCrease {
  v0 : Int
  v1 : Int
  sharpness : Double
}

fn edge_key(a : Int, b : Int) -> UInt64 {
  let lo = if a < b { a } else { b }
  let hi = if a < b { b } else { a }
  (lo.to_uint64() << 32) | (hi.to_uint64() & 0xFFFFFFFFUL)
}

fn dir_edge_key(a : Int, b : Int) -> UInt64 {
  (a.to_uint64() << 32) | (b.to_uint64() & 0xFFFFFFFFUL)
}

fn HalfEdgeMesh::from_indexed_faces(
  positions : Array[Vec3],
  face_indices : Array[Array[Int]],
  creases : Array[EdgeCrease]
) -> HalfEdgeMesh {
  let verts : Array[HEVertex] = Array::makei(positions.length(), fn(i) {
    { pos: positions[i], half_edge: -1, is_boundary: false }
  })

  let crease_map : Map[UInt64, Double] = Map::new()
  for i = 0; i < creases.length(); i = i + 1 {
    let c = creases[i]
    crease_map.set(edge_key(c.v0, c.v1), c.sharpness)
  }

  let half_edges : Array[HEHalfEdge] = []
  let faces : Array[HEFace] = []
  let dir_map : Map[UInt64, Int] = Map::new()

  for f_idx = 0; f_idx < face_indices.length(); f_idx = f_idx + 1 {
    let ring = face_indices[f_idx]
    let deg = ring.length()
    let base_he = half_edges.length()
    faces.push({ half_edge: base_he, degree: deg })

    for k = 0; k < deg; k = k + 1 {
      let v0 = ring[k]
      let v1 = ring[(k + 1) % deg]
      let he_id = base_he + k
      let next_id = base_he + ((k + 1) % deg)
      let prev_id = base_he + ((k + deg - 1) % deg)

      half_edges.push({
        origin: v0,
        dest: v1,
        twin: -1,
        next: next_id,
        prev: prev_id,
        face: f_idx,
        edge: -1,
      })

      if verts[v0].half_edge == -1 {
        verts[v0].half_edge = he_id
      }
      dir_map.set(dir_edge_key(v0, v1), he_id)
    }
  }

  // Link twins and build undirected edge records
  let edges : Array[HEEdge] = []
  for i = 0; i < half_edges.length(); i = i + 1 {
    if half_edges[i].edge != -1 {
      continue
    }
    let u = half_edges[i].origin
    let v = half_edges[i].dest
    let rev = dir_map.get(dir_edge_key(v, u))
    let sharp = match crease_map.get(edge_key(u, v)) {
      Some(s) => s
      None => 0.0
    }
    let eid = edges.length()
    match rev {
      Some(twin_id) => {
        half_edges[i].twin = twin_id
        half_edges[twin_id].twin = i
        half_edges[i].edge = eid
        half_edges[twin_id].edge = eid
        edges.push({ he0: i, he1: twin_id, sharpness: sharp, is_boundary: false })
      }
      None => {
        half_edges[i].edge = eid
        verts[u].is_boundary = true
        verts[v].is_boundary = true
        // Prefer starting outgoing half-edge on boundary for clockwise/CCW traversal
        verts[u].half_edge = i
        edges.push({ he0: i, he1: -1, sharpness: sharp, is_boundary: true })
      }
    }
  }

  { verts, half_edges, edges, faces }
}

fn HalfEdgeMesh::euler_characteristic(self : HalfEdgeMesh) -> Int {
  self.verts.length() - self.edges.length() + self.faces.length()
}

/// Collect outgoing half-edges around vertex `v_idx` in cyclic order.
/// Returns `(outgoing_hes, is_boundary_vertex)`.
fn HalfEdgeMesh::vertex_star(self : HalfEdgeMesh, v_idx : Int) -> (Array[Int], Bool) {
  let out : Array[Int] = []
  let start = self.verts[v_idx].half_edge
  if start == -1 {
    return (out, false)
  }

  // Walk backward via prev -> twin to reach boundary start if vertex is on boundary
  let mut cur = start
  let mut steps = 0
  let max_steps = self.half_edges.length() + 1
  while steps < max_steps {
    let prev_he = self.half_edges[cur].prev
    let twin = self.half_edges[prev_he].twin
    if twin == -1 {
      // `cur` is the leftmost outgoing half-edge on boundary
      break
    }
    cur = twin
    steps = steps + 1
    if cur == start {
      break
    }
  }

  let walk_start = cur
  let mut is_bnd = false
  steps = 0
  while steps < max_steps {
    out.push(cur)
    let twin = self.half_edges[cur].twin
    if twin == -1 {
      is_bnd = true
      break
    }
    let next_out = self.half_edges[twin].next
    if next_out == walk_start {
      break
    }
    cur = next_out
    steps = steps + 1
  }

  (out, is_bnd || self.verts[v_idx].is_boundary)
}
