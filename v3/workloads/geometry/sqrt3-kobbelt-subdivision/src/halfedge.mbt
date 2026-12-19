pub struct Vert3 {
  id : Int
  mut x : Double
  mut y : Double
  mut z : Double
  mut sx : Double
  mut sy : Double
  mut sz : Double
  mut he : HalfEdge3?
}

pub struct HalfEdge3 {
  id : Int
  mut origin : Vert3
  mut next : HalfEdge3?
  mut prev : HalfEdge3?
  mut twin : HalfEdge3?
  mut face : Face3?
  mut is_orig : Bool
}

pub struct Face3 {
  id : Int
  mut edge : HalfEdge3?
}

pub struct SubdivMesh {
  verts : Array[Vert3]
  edges : Array[HalfEdge3]
  faces : Array[Face3]
}

pub fn he3_next(e : HalfEdge3) -> HalfEdge3 {
  match e.next {
    Some(n) => n
    None => e
  }
}

pub fn he3_prev(e : HalfEdge3) -> HalfEdge3 {
  match e.prev {
    Some(p) => p
    None => e
  }
}

pub fn f3_edge(f : Face3) -> HalfEdge3 {
  match f.edge {
    Some(e) => e
    None => abort("face without edge")
  }
}

pub fn link_tri3(
  f : Face3,
  e0 : HalfEdge3,
  e1 : HalfEdge3,
  e2 : HalfEdge3,
) -> Unit {
  e0.next = Some(e1)
  e1.next = Some(e2)
  e2.next = Some(e0)
  e0.prev = Some(e2)
  e1.prev = Some(e0)
  e2.prev = Some(e1)
  e0.face = Some(f)
  e1.face = Some(f)
  e2.face = Some(f)
  f.edge = Some(e0)
}

pub fn SubdivMesh::from_indexed(
  coords : Array[(Double, Double, Double)],
  tris : Array[(Int, Int, Int)],
) -> SubdivMesh {
  let verts : Array[Vert3] = []
  for i = 0; i < coords.length(); i = i + 1 {
    let (x, y, z) = coords[i]
    verts.push({
      id: i,
      x,
      y,
      z,
      sx: x,
      sy: y,
      sz: z,
      he: None,
    })
  }
  let edges : Array[HalfEdge3] = []
  let faces : Array[Face3] = []
  let edge_map : @hashmap.HashMap[Int64, HalfEdge3] = @hashmap.from_array([])

  for i = 0; i < tris.length(); i = i + 1 {
    let (i0, i1, i2) = tris[i]
    let f : Face3 = { id: i, edge: None }
    let e0 : HalfEdge3 = {
      id: edges.length(),
      origin: verts[i0],
      next: None,
      prev: None,
      twin: None,
      face: Some(f),
      is_orig: false,
    }
    edges.push(e0)
    let e1 : HalfEdge3 = {
      id: edges.length(),
      origin: verts[i1],
      next: None,
      prev: None,
      twin: None,
      face: Some(f),
      is_orig: false,
    }
    edges.push(e1)
    let e2 : HalfEdge3 = {
      id: edges.length(),
      origin: verts[i2],
      next: None,
      prev: None,
      twin: None,
      face: Some(f),
      is_orig: false,
    }
    edges.push(e2)
    link_tri3(f, e0, e1, e2)
    faces.push(f)

    verts[i0].he = Some(e0)
    verts[i1].he = Some(e1)
    verts[i2].he = Some(e2)

    let pairs = [(i0, i1, e0), (i1, i2, e1), (i2, i0, e2)]
    for k = 0; k < 3; k = k + 1 {
      let (u, v, e) = pairs[k]
      let key = (u.to_int64() << 32) | v.to_int64()
      let rev_key = (v.to_int64() << 32) | u.to_int64()
      match edge_map.get(rev_key) {
        Some(t) => {
          e.twin = Some(t)
          t.twin = Some(e)
        }
        None => ()
      }
      edge_map.set(key, e)
    }
  }
  { verts, edges, faces }
}

pub fn SubdivMesh::refresh_vertex_he(self : SubdivMesh) -> Unit {
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    e.origin.he = Some(e)
  }
}

pub fn SubdivMesh::verify_manifold(self : SubdivMesh) -> Bool {
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    match e.twin {
      Some(t) => {
        match t.twin {
          Some(tt) => if tt.id != e.id { return false }
          None => return false
        }
        let u = e.origin
        let v = he3_next(e).origin
        let tu = t.origin
        let tv = he3_next(t).origin
        if u.id != tv.id || v.id != tu.id {
          return false
        }
      }
      None => return false
    }
  }
  true
}
