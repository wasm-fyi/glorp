// WasmGC Half-Edge DCEL representation for triangle meshes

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

pub fn Vec3::norm(self : Vec3) -> Double {
  (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
}

pub struct BVertex {
  id : Int
  pos : Vec3
  mut edge : BHalfEdge?
  mut is_boundary : Bool
}

pub struct BFace {
  id : Int
  mut edge : BHalfEdge?
}

pub struct BHalfEdge {
  id : Int
  vert : BVertex // origin vertex
  face : BFace
  mut next : BHalfEdge?
  mut prev : BHalfEdge?
  mut twin : BHalfEdge?
}

pub struct ButterflyMesh {
  verts : Array[BVertex]
  edges : Array[BHalfEdge]
  faces : Array[BFace]
}

fn edge_key(u : Int, v : Int) -> UInt64 {
  (u.to_uint64() << 32) | (v.to_uint64() & 0xFFFFFFFFUL)
}

pub fn ButterflyMesh::from_indexed(
  positions : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> ButterflyMesh {
  let verts : Array[BVertex] = Array(capacity=positions.length())
  for i = 0; i < positions.length(); i = i + 1 {
    verts.push({ id: i, pos: positions[i], edge: None, is_boundary: false })
  }

  let edges : Array[BHalfEdge] = Array(capacity=tris.length() * 3)
  let faces : Array[BFace] = Array(capacity=tris.length())
  let edge_map : @hashmap.HashMap[UInt64, BHalfEdge] = @hashmap.new()

  for fi = 0; fi < tris.length(); fi = fi + 1 {
    let (i0, i1, i2) = tris[fi]
    let face : BFace = { id: fi, edge: None }
    let e0 : BHalfEdge = {
      id: edges.length(),
      vert: verts[i0],
      face,
      next: None,
      prev: None,
      twin: None,
    }
    let e1 : BHalfEdge = {
      id: edges.length() + 1,
      vert: verts[i1],
      face,
      next: None,
      prev: None,
      twin: None,
    }
    let e2 : BHalfEdge = {
      id: edges.length() + 2,
      vert: verts[i2],
      face,
      next: None,
      prev: None,
      twin: None,
    }
    e0.next = Some(e1)
    e1.next = Some(e2)
    e2.next = Some(e0)
    e0.prev = Some(e2)
    e1.prev = Some(e0)
    e2.prev = Some(e1)
    face.edge = Some(e0)
    if verts[i0].edge is None {
      verts[i0].edge = Some(e0)
    }
    if verts[i1].edge is None {
      verts[i1].edge = Some(e1)
    }
    if verts[i2].edge is None {
      verts[i2].edge = Some(e2)
    }
    edges.push(e0)
    edges.push(e1)
    edges.push(e2)
    faces.push(face)

    edge_map.set(edge_key(i0, i1), e0)
    edge_map.set(edge_key(i1, i2), e1)
    edge_map.set(edge_key(i2, i0), e2)
  }

  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    let u = e.vert.id
    let v = e.next.unwrap().vert.id
    match edge_map.get(edge_key(v, u)) {
      Some(tw) => e.twin = Some(tw)
      None => {
        e.vert.is_boundary = true
        e.next.unwrap().vert.is_boundary = true
      }
    }
  }

  // Ensure boundary vertices point to their outgoing boundary-adjacent half-edge
  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    if e.twin is None {
      e.vert.edge = Some(e)
    }
  }

  { verts, edges, faces }
}

pub fn BVertex::valence(self : BVertex) -> Int {
  match self.edge {
    None => 0
    Some(start) => {
      if self.is_boundary {
        // Walk clockwise from outgoing boundary edge until hitting incoming boundary edge
        let mut count = 1
        let mut cur = start
        while true {
          let prev_e = cur.prev.unwrap()
          count += 1
          match prev_e.twin {
            Some(tw) => cur = tw
            None => break
          }
          if cur.id == start.id || count > 64 {
            break
          }
        }
        count
      } else {
        let mut count = 0
        let mut cur = start
        while true {
          count += 1
          let prev_e = cur.prev.unwrap()
          match prev_e.twin {
            Some(tw) => cur = tw
            None => break
          }
          if cur.id == start.id || count > 64 {
            break
          }
        }
        count
      }
    }
  }
}

pub fn ButterflyMesh::verify_invariants(self : ButterflyMesh) -> (Bool, Int) {
  let mut unique_edges = 0
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    let nxt = match e.next {
      Some(x) => x
      None => return (false, 0)
    }
    let prv = match e.prev {
      Some(x) => x
      None => return (false, 0)
    }
    if nxt.prev.unwrap().id != e.id || prv.next.unwrap().id != e.id {
      return (false, 0)
    }
    match e.twin {
      Some(tw) => {
        if tw.twin.unwrap().id != e.id {
          return (false, 0)
        }
        if e.id < tw.id {
          unique_edges += 1
        }
      }
      None => unique_edges += 1
    }
  }
  let euler = self.verts.length() - unique_edges + self.faces.length()
  (true, euler)
}

pub fn ButterflyMesh::surface_area(self : ButterflyMesh) -> Double {
  let mut area = 0.0
  for i = 0; i < self.faces.length(); i = i + 1 {
    let e0 = self.faces[i].edge.unwrap()
    let e1 = e0.next.unwrap()
    let e2 = e1.next.unwrap()
    let p0 = e0.vert.pos
    let p1 = e1.vert.pos
    let p2 = e2.vert.pos
    area += 0.5 * p1.sub(p0).cross(p2.sub(p0)).norm()
  }
  area
}
