// WasmGC Half-Edge DCEL for arbitrary quad/ngon meshes with edge crease sharpness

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

pub struct CCVertex {
  id : Int
  pos : Vec3
  mut edge : CCHalfEdge?
  mut is_boundary : Bool
}

pub struct CCFace {
  id : Int
  mut edge : CCHalfEdge?
  degree : Int
}

pub struct CCHalfEdge {
  id : Int
  vert : CCVertex
  face : CCFace
  mut next : CCHalfEdge?
  mut prev : CCHalfEdge?
  mut twin : CCHalfEdge?
  sharpness : Double
}

pub struct CCMesh {
  verts : Array[CCVertex]
  edges : Array[CCHalfEdge]
  faces : Array[CCFace]
}

pub fn edge_pair_key(u : Int, v : Int) -> UInt64 {
  (u.to_uint64() << 32) | (v.to_uint64() & 0xFFFFFFFFUL)
}

pub fn undirected_edge_key(u : Int, v : Int) -> UInt64 {
  if u < v {
    edge_pair_key(u, v)
  } else {
    edge_pair_key(v, u)
  }
}

pub fn CCMesh::from_polygons(
  positions : Array[Vec3],
  polys : Array[Array[Int]],
  crease_map : @hashmap.HashMap[UInt64, Double],
) -> CCMesh {
  let verts : Array[CCVertex] = Array(capacity=positions.length())
  for i = 0; i < positions.length(); i = i + 1 {
    verts.push({ id: i, pos: positions[i], edge: None, is_boundary: false })
  }

  let edges : Array[CCHalfEdge] = Array(capacity=polys.length() * 4)
  let faces : Array[CCFace] = Array(capacity=polys.length())
  let he_map : @hashmap.HashMap[UInt64, CCHalfEdge] = @hashmap.HashMap([], capacity=polys.length() * 4)

  for fi = 0; fi < polys.length(); fi = fi + 1 {
    let poly = polys[fi]
    let deg = poly.length()
    let face : CCFace = { id: fi, edge: None, degree: deg }
    let face_hes : Array[CCHalfEdge] = Array(capacity=deg)

    for k = 0; k < deg; k = k + 1 {
      let vid = poly[k]
      let nxt_vid = poly[(k + 1) % deg]
      let sharp = match crease_map.get(undirected_edge_key(vid, nxt_vid)) {
        Some(s) => s
        None => 0.0
      }
      let he : CCHalfEdge = {
        id: edges.length(),
        vert: verts[vid],
        face,
        next: None,
        prev: None,
        twin: None,
        sharpness: sharp,
      }
      if verts[vid].edge is None {
        verts[vid].edge = Some(he)
      }
      edges.push(he)
      face_hes.push(he)
      he_map.set(edge_pair_key(vid, nxt_vid), he)
    }

    for k = 0; k < deg; k = k + 1 {
      let he = face_hes[k]
      he.next = Some(face_hes[(k + 1) % deg])
      he.prev = Some(face_hes[(k + deg - 1) % deg])
    }
    face.edge = Some(face_hes[0])
    faces.push(face)
  }

  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    let u = e.vert.id
    let v = e.next.unwrap().vert.id
    match he_map.get(edge_pair_key(v, u)) {
      Some(tw) => e.twin = Some(tw)
      None => {
        e.vert.is_boundary = true
        e.next.unwrap().vert.is_boundary = true
      }
    }
  }

  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    if e.twin is None {
      e.vert.edge = Some(e)
    }
  }

  { verts, edges, faces }
}

pub fn CCMesh::verify_invariants(self : CCMesh) -> (Bool, Int, Int, Int) {
  let mut unique_edges = 0
  let mut crease_edges = 0
  let mut quad_faces = 0
  for i = 0; i < self.faces.length(); i = i + 1 {
    if self.faces[i].degree == 4 {
      quad_faces += 1
    }
  }
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    let nxt = match e.next {
      Some(x) => x
      None => return (false, 0, 0, 0)
    }
    let prv = match e.prev {
      Some(x) => x
      None => return (false, 0, 0, 0)
    }
    if nxt.prev.unwrap().id != e.id || prv.next.unwrap().id != e.id {
      return (false, 0, 0, 0)
    }
    match e.twin {
      Some(tw) => {
        if tw.twin.unwrap().id != e.id {
          return (false, 0, 0, 0)
        }
        if e.id < tw.id {
          unique_edges += 1
          if e.sharpness > 0.0 {
            crease_edges += 1
          }
        }
      }
      None => {
        unique_edges += 1
        if e.sharpness > 0.0 {
          crease_edges += 1
        }
      }
    }
  }
  let euler = self.verts.length() - unique_edges + self.faces.length()
  (true, euler, quad_faces, crease_edges)
}
