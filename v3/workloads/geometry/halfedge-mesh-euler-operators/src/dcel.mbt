// GC-managed DCEL HalfEdge, Vertex, and Face struct references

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

pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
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

pub struct HEVertex {
  id : Int
  mut pos : Vec3
  mut edge : HalfEdge?
  mut alive : Bool
}

pub struct HEFace {
  id : Int
  mut edge : HalfEdge?
  mut alive : Bool
}

pub struct HalfEdge {
  id : Int
  mut vert : HEVertex
  mut face : HEFace
  mut next : HalfEdge?
  mut prev : HalfEdge?
  mut twin : HalfEdge?
  mut alive : Bool
}

pub struct HEMesh {
  verts : Array[HEVertex]
  edges : Array[HalfEdge]
  faces : Array[HEFace]
}

pub fn HEMesh::new() -> HEMesh {
  { verts: Array(), edges: Array(), faces: Array() }
}

pub fn HEMesh::alloc_vertex(self : HEMesh, pos : Vec3) -> HEVertex {
  let v : HEVertex = { id: self.verts.length(), pos, edge: None, alive: true }
  self.verts.push(v)
  v
}

pub fn HEMesh::alloc_face(self : HEMesh) -> HEFace {
  let f : HEFace = { id: self.faces.length(), edge: None, alive: true }
  self.faces.push(f)
  f
}

pub fn HEMesh::alloc_edge(self : HEMesh, v : HEVertex, f : HEFace) -> HalfEdge {
  let e : HalfEdge = {
    id: self.edges.length(),
    vert: v,
    face: f,
    next: None,
    prev: None,
    twin: None,
    alive: true,
  }
  self.edges.push(e)
  e
}

pub fn HEFace::degree(self : HEFace) -> Int {
  let start = match self.edge {
    Some(e) => e
    None => return 0
  }
  let mut cur = start
  let mut deg = 0
  while true {
    deg += 1
    cur = cur.next.unwrap()
    if cur.id == start.id || deg > 256 {
      break
    }
  }
  deg
}

pub fn HEVertex::valence(self : HEVertex) -> Int {
  let start = match self.edge {
    Some(e) => e
    None => return 0
  }
  let mut cur = start
  let mut val = 0
  while true {
    val += 1
    cur = cur.prev.unwrap().twin.unwrap()
    if cur.id == start.id || val > 256 {
      break
    }
  }
  val
}

pub fn HEMesh::verify_manifold(self : HEMesh, expected_genus : Int) -> (Bool, Int, Int, Int) {
  let mut v_cnt = 0
  let mut e_cnt = 0
  let mut f_cnt = 0

  for i = 0; i < self.verts.length(); i = i + 1 {
    let v = self.verts[i]
    if !v.alive {
      continue
    }
    v_cnt += 1
    let start = match v.edge {
      Some(e) => e
      None => return (false, 0, 0, 0)
    }
    if !start.alive || start.vert.id != v.id {
      return (false, 0, 0, 0)
    }
    let mut cur = start
    let mut steps = 0
    while true {
      if !cur.alive || cur.vert.id != v.id {
        return (false, 0, 0, 0)
      }
      cur = cur.prev.unwrap().twin.unwrap()
      steps += 1
      if cur.id == start.id {
        break
      }
      if steps > 256 {
        return (false, 0, 0, 0)
      }
    }
  }

  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if !f.alive {
      continue
    }
    f_cnt += 1
    let start = match f.edge {
      Some(e) => e
      None => return (false, 0, 0, 0)
    }
    if !start.alive || start.face.id != f.id {
      return (false, 0, 0, 0)
    }
    let mut cur = start
    let mut steps = 0
    while true {
      if !cur.alive || cur.face.id != f.id {
        return (false, 0, 0, 0)
      }
      cur = cur.next.unwrap()
      steps += 1
      if cur.id == start.id {
        break
      }
      if steps > 256 {
        return (false, 0, 0, 0)
      }
    }
    if steps < 3 {
      return (false, 0, 0, 0)
    }
  }

  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    if !e.alive {
      continue
    }
    let nxt = e.next.unwrap()
    let prv = e.prev.unwrap()
    let tw = e.twin.unwrap()
    if !nxt.alive || !prv.alive || !tw.alive {
      return (false, 0, 0, 0)
    }
    if nxt.prev.unwrap().id != e.id || prv.next.unwrap().id != e.id {
      return (false, 0, 0, 0)
    }
    if tw.twin.unwrap().id != e.id {
      return (false, 0, 0, 0)
    }
    if e.vert.id == tw.vert.id {
      return (false, 0, 0, 0)
    }
    if e.id < tw.id {
      e_cnt += 1
    }
  }

  let euler = v_cnt - e_cnt + f_cnt
  let expected_euler = 2 - 2 * expected_genus
  (euler == expected_euler, v_cnt, e_cnt, f_cnt)
}
