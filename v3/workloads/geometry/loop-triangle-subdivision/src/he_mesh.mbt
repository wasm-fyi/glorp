pub struct Vertex {
  id : Int
  pos : Vec3
  mut outgoing : HalfEdge?
  mut is_boundary : Bool
}

pub struct HalfEdge {
  id : Int
  origin : Vertex
  dest : Vertex
  mut next : HalfEdge?
  mut prev : HalfEdge?
  mut twin : HalfEdge?
  face : Face
}

pub struct Face {
  id : Int
  mut edge : HalfEdge?
}

pub struct HalfEdgeMesh {
  vertices : Array[Vertex]
  half_edges : Array[HalfEdge]
  faces : Array[Face]
}

fn edge_key(u : Int, v : Int) -> UInt64 {
  (u.to_uint64() << 32) | (v.to_uint64() & 0xffffffffUL)
}

pub fn HalfEdgeMesh::from_indexed(
  positions : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> HalfEdgeMesh {
  let vertices : Array[Vertex] = []
  for i = 0; i < positions.length(); i = i + 1 {
    vertices.push({ id: i, pos: positions[i], outgoing: None, is_boundary: false })
  }

  let half_edges : Array[HalfEdge] = []
  let faces : Array[Face] = []
  let dir_map : @hashmap.HashMap[UInt64, HalfEdge] = @hashmap.HashMap([])

  for fi = 0; fi < tris.length(); fi = fi + 1 {
    let (a, b, c) = tris[fi]
    let face : Face = { id: fi, edge: None }
    let va = vertices[a]
    let vb = vertices[b]
    let vc = vertices[c]

    let he0 : HalfEdge = {
      id: half_edges.length(),
      origin: va,
      dest: vb,
      next: None,
      prev: None,
      twin: None,
      face,
    }
    let he1 : HalfEdge = {
      id: half_edges.length() + 1,
      origin: vb,
      dest: vc,
      next: None,
      prev: None,
      twin: None,
      face,
    }
    let he2 : HalfEdge = {
      id: half_edges.length() + 2,
      origin: vc,
      dest: va,
      next: None,
      prev: None,
      twin: None,
      face,
    }

    he0.next = Some(he1)
    he1.next = Some(he2)
    he2.next = Some(he0)
    he0.prev = Some(he2)
    he1.prev = Some(he0)
    he2.prev = Some(he1)
    face.edge = Some(he0)

    if va.outgoing is None {
      va.outgoing = Some(he0)
    }
    if vb.outgoing is None {
      vb.outgoing = Some(he1)
    }
    if vc.outgoing is None {
      vc.outgoing = Some(he2)
    }

    dir_map.set(edge_key(a, b), he0)
    dir_map.set(edge_key(b, c), he1)
    dir_map.set(edge_key(c, a), he2)

    half_edges.push(he0)
    half_edges.push(he1)
    half_edges.push(he2)
    faces.push(face)
  }

  for i = 0; i < half_edges.length(); i = i + 1 {
    let he = half_edges[i]
    if he.twin is None {
      match dir_map.get(edge_key(he.dest.id, he.origin.id)) {
        Some(tw) => {
          he.twin = Some(tw)
          tw.twin = Some(he)
        }
        None => {
          he.origin.is_boundary = true
          he.dest.is_boundary = true
        }
      }
    }
  }

  { vertices, half_edges, faces }
}

/// Collects all outgoing half-edges of each vertex using O(E) scan (robust for open/closed boundaries).
pub fn HalfEdgeMesh::vertex_rings(
  self : HalfEdgeMesh,
) -> Array[Array[HalfEdge]] {
  let rings : Array[Array[HalfEdge]] = []
  for i = 0; i < self.vertices.length(); i = i + 1 {
    rings.push([])
  }
  for i = 0; i < self.half_edges.length(); i = i + 1 {
    let he = self.half_edges[i]
    rings[he.origin.id].push(he)
  }
  rings
}

pub fn HalfEdgeMesh::metrics(
  self : HalfEdgeMesh,
) -> (Int, Int, Int, Int, Double, Double) {
  let mut boundary_edges = 0
  let mut unique_edges = 0
  for i = 0; i < self.half_edges.length(); i = i + 1 {
    let he = self.half_edges[i]
    match he.twin {
      None => {
        boundary_edges = boundary_edges + 1
        unique_edges = unique_edges + 1
      }
      Some(tw) =>
        if he.id < tw.id {
          unique_edges = unique_edges + 1
        }
    }
  }

  let mut total_area = 0.0
  let mut dihedral_cos_sum = 0.0
  let mut dihedral_cnt = 0

  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    match f.edge {
      None => ()
      Some(e0) => {
        let e1 = e0.next.unwrap()
        let p0 = e0.origin.pos
        let p1 = e0.dest.pos
        let p2 = e1.dest.pos
        let n0 = p1.sub(p0).cross(p2.sub(p0))
        let len = n0.norm()
        total_area = total_area + 0.5 * len
      }
    }
  }

  for i = 0; i < self.half_edges.length(); i = i + 1 {
    let he = self.half_edges[i]
    match he.twin {
      None => ()
      Some(tw) =>
        if he.id < tw.id {
          let p0 = he.origin.pos
          let p1 = he.dest.pos
          let p2 = he.next.unwrap().dest.pos
          let q2 = tw.next.unwrap().dest.pos
          let n1 = p1.sub(p0).cross(p2.sub(p0)).normalize()
          let n2 = p0.sub(p1).cross(q2.sub(p1)).normalize()
          dihedral_cos_sum = dihedral_cos_sum + n1.dot(n2)
          dihedral_cnt = dihedral_cnt + 1
        }
    }
  }

  let euler = self.vertices.length() - unique_edges + self.faces.length()
  let mean_dih = if dihedral_cnt > 0 {
    dihedral_cos_sum / dihedral_cnt.to_double()
  } else {
    1.0
  }
  (
    self.vertices.length(),
    unique_edges,
    self.faces.length(),
    euler + boundary_edges * 0, // euler is V - E + F
    total_area,
    mean_dih,
  )
}

pub fn HalfEdgeMesh::boundary_count(self : HalfEdgeMesh) -> Int {
  let mut cnt = 0
  for i = 0; i < self.half_edges.length(); i = i + 1 {
    if self.half_edges[i].twin is None {
      cnt = cnt + 1
    }
  }
  cnt
}
