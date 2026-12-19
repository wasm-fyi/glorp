// Manifold Mesh Structure + Topology Guard Exceptions for Progressive Meshes

pub suberror CollapseError {
  LinkConditionViolation
  TriangleFoldover
  DegenerateValence
}

pub struct PMVertex {
  id : Int
  mut pos : Vec3
  mut alive : Bool
  mut quadric : Quadric
  mut version : Int
  incident_faces : Array[Int]
}

pub struct PMFace {
  id : Int
  mut v0 : Int
  mut v1 : Int
  mut v2 : Int
  mut alive : Bool
}

pub struct PMMesh {
  verts : Array[PMVertex]
  faces : Array[PMFace]
  mut alive_verts : Int
  mut alive_faces : Int
}

pub fn PMMesh::new(
  positions : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> PMMesh {
  let verts : Array[PMVertex] = Array(capacity=positions.length())
  for i = 0; i < positions.length(); i = i + 1 {
    verts.push({
      id: i,
      pos: positions[i],
      alive: true,
      quadric: Quadric::zero(),
      version: 0,
      incident_faces: Array(capacity=8),
    })
  }
  let faces : Array[PMFace] = Array(capacity=tris.length())
  for fi = 0; fi < tris.length(); fi = fi + 1 {
    let (a, b, c) = tris[fi]
    faces.push({ id: fi, v0: a, v1: b, v2: c, alive: true })
    verts[a].incident_faces.push(fi)
    verts[b].incident_faces.push(fi)
    verts[c].incident_faces.push(fi)

    let p0 = positions[a]
    let p1 = positions[b]
    let p2 = positions[c]
    let n = p1.sub(p0).cross(p2.sub(p0))
    let len = n.norm()
    if len > 1.0e-12 {
      let un = n.scale(1.0 / len)
      let d = -un.dot(p0)
      let q = Quadric::from_plane(un.x, un.y, un.z, d)
      verts[a].quadric = verts[a].quadric.add(q)
      verts[b].quadric = verts[b].quadric.add(q)
      verts[c].quadric = verts[c].quadric.add(q)
    }
  }
  {
    verts,
    faces,
    alive_verts: positions.length(),
    alive_faces: tris.length(),
  }
}

pub fn PMFace::has_vertex(self : PMFace, v : Int) -> Bool {
  self.v0 == v || self.v1 == v || self.v2 == v
}

pub fn PMFace::replace_vertex(self : PMFace, old_v : Int, new_v : Int) -> Unit {
  if self.v0 == old_v {
    self.v0 = new_v
  } else if self.v1 == old_v {
    self.v1 = new_v
  } else if self.v2 == old_v {
    self.v2 = new_v
  }
}

pub fn PMFace::other_vertex(self : PMFace, u : Int, v : Int) -> Int {
  if self.v0 != u && self.v0 != v {
    self.v0
  } else if self.v1 != u && self.v1 != v {
    self.v1
  } else {
    self.v2
  }
}

pub fn PMFace::normal(self : PMFace, mesh : PMMesh) -> Vec3 {
  let p0 = mesh.verts[self.v0].pos
  let p1 = mesh.verts[self.v1].pos
  let p2 = mesh.verts[self.v2].pos
  p1.sub(p0).cross(p2.sub(p0))
}

pub fn PMMesh::collect_neighbors(self : PMMesh, v : Int) -> Array[Int] {
  let out : Array[Int] = Array(capacity=10)
  let inc = self.verts[v].incident_faces
  for i = 0; i < inc.length(); i = i + 1 {
    let f = self.faces[inc[i]]
    if !f.alive {
      continue
    }
    let vs = [f.v0, f.v1, f.v2]
    for k = 0; k < 3; k = k + 1 {
      let w = vs[k]
      if w != v {
        let mut seen = false
        for j = 0; j < out.length(); j = j + 1 {
          if out[j] == w {
            seen = true
            break
          }
        }
        if !seen {
          out.push(w)
        }
      }
    }
  }
  out
}

pub fn PMMesh::verify_closed_manifold(self : PMMesh) -> (Bool, Int) {
  let edge_counts : @hashmap.HashMap[UInt64, Int] = @hashmap.HashMap(
    [],
    capacity=self.alive_faces * 3,
  )
  for fi = 0; fi < self.faces.length(); fi = fi + 1 {
    let f = self.faces[fi]
    if !f.alive {
      continue
    }
    if !self.verts[f.v0].alive || !self.verts[f.v1].alive || !self.verts[f.v2].alive {
      return (false, 0)
    }
    if f.v0 == f.v1 || f.v1 == f.v2 || f.v2 == f.v0 {
      return (false, 0)
    }
    let pairs = [(f.v0, f.v1), (f.v1, f.v2), (f.v2, f.v0)]
    for k = 0; k < 3; k = k + 1 {
      let (u, v) = pairs[k]
      let key = (u.to_uint64() << 32) | (v.to_uint64() & 0xFFFFFFFFUL)
      let prev = match edge_counts.get(key) {
        Some(c) => c
        None => 0
      }
      if prev > 0 {
        return (false, 0)
      }
      edge_counts.set(key, 1)
    }
  }
  let mut directed = 0
  edge_counts.each(fn(k, _v) {
    let u = (k >> 32).to_int()
    let v = (k & 0xFFFFFFFFUL).to_int()
    let rev = (v.to_uint64() << 32) | (u.to_uint64() & 0xFFFFFFFFUL)
    if edge_counts.get(rev) is None {
      directed = -999999
    } else {
      directed += 1
    }
  })
  if directed < 0 {
    return (false, 0)
  }
  let euler = self.alive_verts - directed / 2 + self.alive_faces
  (true, euler)
}

pub fn PMMesh::surface_area(self : PMMesh) -> Double {
  let mut area = 0.0
  for fi = 0; fi < self.faces.length(); fi = fi + 1 {
    let f = self.faces[fi]
    if f.alive {
      area += 0.5 * f.normal(self).norm()
    }
  }
  area
}
