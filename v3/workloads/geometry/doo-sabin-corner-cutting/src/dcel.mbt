// GC Dual-Face Cyclic Vertex-Face Incidence Representation for Doo-Sabin

pub suberror DualTopologyError {
  OpenBoundaryEdge(Int, Int)
  CyclicRingBroken(Int)
}

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

pub fn Vec3::norm(self : Vec3) -> Double {
  (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
}

pub struct DSVertex {
  id : Int
  pos : Vec3
  // Cyclic CCW vertex-face incidence ring of outgoing corners
  cyclic_corners : Array[DSCorner]
}

pub struct DSFace {
  id : Int
  corners : Array[DSCorner]
}

pub struct DSCorner {
  id : Int
  vert : DSVertex
  face : DSFace
  mut next : DSCorner?
  mut prev : DSCorner?
  mut twin : DSCorner?
  mut new_vid : Int
}

pub struct DSMesh {
  verts : Array[DSVertex]
  faces : Array[DSFace]
  corners : Array[DSCorner]
}

fn dir_edge_key(u : Int, v : Int) -> UInt64 {
  (u.to_uint64() << 32) | (v.to_uint64() & 0xFFFFFFFFUL)
}

pub fn DSMesh::from_polygons(
  positions : Array[Vec3],
  polys : Array[Array[Int]],
) -> DSMesh raise DualTopologyError {
  let verts : Array[DSVertex] = Array(capacity=positions.length())
  for i = 0; i < positions.length(); i = i + 1 {
    verts.push({ id: i, pos: positions[i], cyclic_corners: Array() })
  }

  let faces : Array[DSFace] = Array(capacity=polys.length())
  let corners : Array[DSCorner] = Array(capacity=polys.length() * 4)
  let edge_map : @hashmap.HashMap[UInt64, DSCorner] = @hashmap.HashMap(
    [],
    capacity=polys.length() * 4,
  )

  for fi = 0; fi < polys.length(); fi = fi + 1 {
    let poly = polys[fi]
    let deg = poly.length()
    let face : DSFace = { id: fi, corners: Array(capacity=deg) }
    for k = 0; k < deg; k = k + 1 {
      let u = poly[k]
      let v = poly[(k + 1) % deg]
      let c : DSCorner = {
        id: corners.length(),
        vert: verts[u],
        face,
        next: None,
        prev: None,
        twin: None,
        new_vid: -1,
      }
      corners.push(c)
      face.corners.push(c)
      edge_map.set(dir_edge_key(u, v), c)
    }
    for k = 0; k < deg; k = k + 1 {
      let c = face.corners[k]
      c.next = Some(face.corners[(k + 1) % deg])
      c.prev = Some(face.corners[(k + deg - 1) % deg])
    }
    faces.push(face)
  }

  // Link twins and check closed manifold condition
  for i = 0; i < corners.length(); i = i + 1 {
    let c = corners[i]
    let u = c.vert.id
    let v = c.next.unwrap().vert.id
    match edge_map.get(dir_edge_key(v, u)) {
      Some(tw) => c.twin = Some(tw)
      None => raise OpenBoundaryEdge(u, v)
    }
  }

  // Populate cyclic vertex-face incidence lists by walking c -> c.prev.twin around each vertex
  let first_corner : Array[DSCorner?] = Array::make(verts.length(), None)
  for i = 0; i < corners.length(); i = i + 1 {
    let c = corners[i]
    if first_corner[c.vert.id] is None {
      first_corner[c.vert.id] = Some(c)
    }
  }

  for vi = 0; vi < verts.length(); vi = vi + 1 {
    let start = match first_corner[vi] {
      Some(c) => c
      None => raise CyclicRingBroken(vi)
    }
    let mut cur = start
    let mut steps = 0
    while true {
      verts[vi].cyclic_corners.push(cur)
      let nxt = match cur.prev.unwrap().twin {
        Some(tw) => tw
        None => raise CyclicRingBroken(vi)
      }
      cur = nxt
      steps += 1
      if cur.id == start.id {
        break
      }
      if steps > 64 {
        raise CyclicRingBroken(vi)
      }
    }
  }

  { verts, faces, corners }
}

pub fn DSMesh::verify_closed_manifold(self : DSMesh) -> (Bool, Int, Int) {
  let unique_edges = self.corners.length() / 2
  let euler = self.verts.length() - unique_edges + self.faces.length()
  let mut valence4_verts = 0
  for i = 0; i < self.verts.length(); i = i + 1 {
    if self.verts[i].cyclic_corners.length() == 4 {
      valence4_verts += 1
    }
  }
  for i = 0; i < self.corners.length(); i = i + 1 {
    let c = self.corners[i]
    match c.twin {
      Some(tw) =>
        if tw.twin.unwrap().id != c.id {
          return (false, 0, 0)
        }
      None => return (false, 0, 0)
    }
  }
  (true, euler, valence4_verts)
}
