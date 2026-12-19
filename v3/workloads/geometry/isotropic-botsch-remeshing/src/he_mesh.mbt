pub struct Vertex {
  id : Int
  mut pos : Vec3
  mut outgoing : HalfEdge?
  mut alive : Bool
  mut is_boundary : Bool
}

pub struct HalfEdge {
  id : Int
  mut origin : Vertex
  mut dest : Vertex
  mut next : HalfEdge?
  mut prev : HalfEdge?
  mut twin : HalfEdge?
  mut face : Face
  mut alive : Bool
}

pub struct Face {
  id : Int
  mut edge : HalfEdge?
  mut alive : Bool
}

pub struct HalfEdgeMesh {
  vertices : Array[Vertex]
  half_edges : Array[HalfEdge]
  faces : Array[Face]
  mut next_vid : Int
  mut next_heid : Int
  mut next_fid : Int
}

fn dir_key(u : Int, v : Int) -> UInt64 {
  (u.to_uint64() << 32) | (v.to_uint64() & 0xffffffffUL)
}

pub fn HalfEdgeMesh::from_indexed(
  positions : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> HalfEdgeMesh {
  let vertices : Array[Vertex] = []
  for i = 0; i < positions.length(); i = i + 1 {
    vertices.push({
      id: i,
      pos: positions[i],
      outgoing: None,
      alive: true,
      is_boundary: false,
    })
  }
  let half_edges : Array[HalfEdge] = []
  let faces : Array[Face] = []
  let dir_map : @hashmap.HashMap[UInt64, HalfEdge] = @hashmap.HashMap([])

  for fi = 0; fi < tris.length(); fi = fi + 1 {
    let (a, b, c) = tris[fi]
    let face : Face = { id: fi, edge: None, alive: true }
    let va = vertices[a]
    let vb = vertices[b]
    let vc = vertices[c]
    let h0 : HalfEdge = {
      id: half_edges.length(),
      origin: va,
      dest: vb,
      next: None,
      prev: None,
      twin: None,
      face,
      alive: true,
    }
    let h1 : HalfEdge = {
      id: half_edges.length() + 1,
      origin: vb,
      dest: vc,
      next: None,
      prev: None,
      twin: None,
      face,
      alive: true,
    }
    let h2 : HalfEdge = {
      id: half_edges.length() + 2,
      origin: vc,
      dest: va,
      next: None,
      prev: None,
      twin: None,
      face,
      alive: true,
    }
    h0.next = Some(h1)
    h1.next = Some(h2)
    h2.next = Some(h0)
    h0.prev = Some(h2)
    h1.prev = Some(h0)
    h2.prev = Some(h1)
    face.edge = Some(h0)
    if va.outgoing is None {
      va.outgoing = Some(h0)
    }
    if vb.outgoing is None {
      vb.outgoing = Some(h1)
    }
    if vc.outgoing is None {
      vc.outgoing = Some(h2)
    }
    dir_map.set(dir_key(a, b), h0)
    dir_map.set(dir_key(b, c), h1)
    dir_map.set(dir_key(c, a), h2)
    half_edges.push(h0)
    half_edges.push(h1)
    half_edges.push(h2)
    faces.push(face)
  }

  for i = 0; i < half_edges.length(); i = i + 1 {
    let he = half_edges[i]
    if he.twin is None {
      match dir_map.get(dir_key(he.dest.id, he.origin.id)) {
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

  {
    vertices,
    half_edges,
    faces,
    next_vid: vertices.length(),
    next_heid: half_edges.length(),
    next_fid: faces.length(),
  }
}

fn HalfEdgeMesh::new_vertex(self : HalfEdgeMesh, pos : Vec3) -> Vertex {
  let v : Vertex = {
    id: self.next_vid,
    pos,
    outgoing: None,
    alive: true,
    is_boundary: false,
  }
  self.next_vid = self.next_vid + 1
  self.vertices.push(v)
  v
}

fn HalfEdgeMesh::new_face(self : HalfEdgeMesh) -> Face {
  let f : Face = { id: self.next_fid, edge: None, alive: true }
  self.next_fid = self.next_fid + 1
  self.faces.push(f)
  f
}

fn HalfEdgeMesh::new_he(
  self : HalfEdgeMesh,
  origin : Vertex,
  dest : Vertex,
  face : Face,
) -> HalfEdge {
  let he : HalfEdge = {
    id: self.next_heid,
    origin,
    dest,
    next: None,
    prev: None,
    twin: None,
    face,
    alive: true,
  }
  self.next_heid = self.next_heid + 1
  self.half_edges.push(he)
  he
}

fn link_tri(e0 : HalfEdge, e1 : HalfEdge, e2 : HalfEdge, f : Face) -> Unit {
  e0.next = Some(e1)
  e1.next = Some(e2)
  e2.next = Some(e0)
  e0.prev = Some(e2)
  e1.prev = Some(e0)
  e2.prev = Some(e1)
  e0.face = f
  e1.face = f
  e2.face = f
  f.edge = Some(e0)
}

/// Collects CCW 1-ring vertices around an interior vertex via `prev.twin`
pub fn interior_ring_neighbors(v : Vertex) -> Array[Vertex] {
  let out : Array[Vertex] = []
  if !v.alive || v.is_boundary {
    return out
  }
  match v.outgoing {
    None => ()
    Some(start_e) => {
      let mut cur = start_e
      let mut steps = 0
      while steps < 48 {
        if !cur.alive {
          break
        }
        out.push(cur.dest)
        steps = steps + 1
        match cur.prev {
          None => break
          Some(pe) =>
            match pe.twin {
              None => {
                out.clear()
                break
              }
              Some(nxt) => {
                if nxt.id == start_e.id {
                  break
                }
                cur = nxt
              }
            }
        }
      }
    }
  }
  out
}

/// Collects outgoing alive half-edges around an interior vertex
fn interior_ring_hes(v : Vertex) -> Array[HalfEdge] {
  let out : Array[HalfEdge] = []
  if !v.alive || v.is_boundary {
    return out
  }
  match v.outgoing {
    None => ()
    Some(start_e) => {
      let mut cur = start_e
      let mut steps = 0
      while steps < 48 {
        if !cur.alive {
          break
        }
        out.push(cur)
        steps = steps + 1
        match cur.prev {
          None => break
          Some(pe) =>
            match pe.twin {
              None => {
                out.clear()
                break
              }
              Some(nxt) => {
                if nxt.id == start_e.id {
                  break
                }
                cur = nxt
              }
            }
        }
      }
    }
  }
  out
}

/// Splits an interior edge `e0` (`u -> v`) into 4 triangles with new midpoint vertex `m`.
pub fn HalfEdgeMesh::split_edge(self : HalfEdgeMesh, e0 : HalfEdge) -> Bool {
  if !e0.alive {
    return false
  }
  let e1 = match e0.twin {
    None => return false
    Some(tw) => if tw.alive { tw } else { return false }
  }

  let e0_next = e0.next.unwrap()
  let e0_prev = e0.prev.unwrap()
  let e1_next = e1.next.unwrap()
  let e1_prev = e1.prev.unwrap()

  let u = e0.origin
  let v = e0.dest
  let a = e0_next.dest
  let b = e1_next.dest

  let m = self.new_vertex(u.pos.add(v.pos).scale(0.5))

  let f0 = e0.face
  let f1 = e1.face
  let f2 = self.new_face()
  let f3 = self.new_face()

  // Reuse e0 as (u -> m) in f0, e1 as (v -> m) in f1
  e0.dest = m
  e1.dest = m

  let e_mv = self.new_he(m, v, f2)
  let e_am = self.new_he(a, m, f0)
  let e_ma = self.new_he(m, a, f2)
  e_am.twin = Some(e_ma)
  e_ma.twin = Some(e_am)

  let e_mu = self.new_he(m, u, f3)
  let e_bm = self.new_he(b, m, f1)
  let e_mb = self.new_he(m, b, f3)
  e_bm.twin = Some(e_mb)
  e_mb.twin = Some(e_bm)

  e0.twin = Some(e_mu)
  e_mu.twin = Some(e0)
  e1.twin = Some(e_mv)
  e_mv.twin = Some(e1)

  // f0: u -> m -> a (e0, e_ma? Wait: e_am is a->m, so f0 is u->m (e0), m->a (e_ma), a->u (e0_prev)!)
  link_tri(e0, e_ma, e0_prev, f0)
  // f2: m -> v -> a (e_mv, e0_next, e_am)
  link_tri(e_mv, e0_next, e_am, f2)
  // f1: v -> m -> b (e1, e_mb, e1_prev)
  link_tri(e1, e_mb, e1_prev, f1)
  // f3: m -> u -> b (e_mu, e1_next, e_bm)
  link_tri(e_mu, e1_next, e_bm, f3)

  u.outgoing = Some(e0)
  v.outgoing = Some(e1)
  a.outgoing = Some(e0_prev)
  b.outgoing = Some(e1_prev)
  m.outgoing = Some(e_mv)
  true
}

/// Flips an interior edge `e0` (`u -> v`) to `(a -> b)` if manifold & improves valence-6 error.
pub fn HalfEdgeMesh::flip_edge(self : HalfEdgeMesh, e0 : HalfEdge) -> Bool {
  ignore(self)
  if !e0.alive {
    return false
  }
  let e1 = match e0.twin {
    None => return false
    Some(tw) => if tw.alive { tw } else { return false }
  }
  let u = e0.origin
  let v = e0.dest
  if u.is_boundary || v.is_boundary {
    return false
  }
  let e0_next = e0.next.unwrap()
  let e0_prev = e0.prev.unwrap()
  let e1_next = e1.next.unwrap()
  let e1_prev = e1.prev.unwrap()
  let a = e0_next.dest
  let b = e1_next.dest
  if a.id == b.id {
    return false
  }

  let ring_u = interior_ring_neighbors(u)
  let ring_v = interior_ring_neighbors(v)
  let ring_a = interior_ring_neighbors(a)
  let ring_b = interior_ring_neighbors(b)
  let du = ring_u.length()
  let dv = ring_v.length()
  let da = ring_a.length()
  let db = ring_b.length()
  if du <= 4 || dv <= 4 || da < 3 || db < 3 {
    return false
  }

  // Manifoldness check: edge (a, b) must NOT already exist
  for i = 0; i < ring_a.length(); i = i + 1 {
    if ring_a[i].id == b.id {
      return false
    }
  }

  // Valence-6 objective: (du-6)^2 + (dv-6)^2 + (da-6)^2 + (db-6)^2
  let err_before = (du - 6) * (du - 6) +
    (dv - 6) * (dv - 6) +
    (da - 6) * (da - 6) +
    (db - 6) * (db - 6)
  let err_after = (du - 7) * (du - 7) +
    (dv - 7) * (dv - 7) +
    (da - 5) * (da - 5) +
    (db - 5) * (db - 5)
  if err_after >= err_before {
    return false
  }

  // Normal flip / foldover guard
  let old_n0 = v.pos.sub(u.pos).cross(a.pos.sub(u.pos))
  let old_n1 = u.pos.sub(v.pos).cross(b.pos.sub(v.pos))
  let new_n0 = b.pos.sub(a.pos).cross(v.pos.sub(a.pos))
  let new_n1 = a.pos.sub(b.pos).cross(u.pos.sub(b.pos))
  if new_n0.norm2() < 1.0e-14 || new_n1.norm2() < 1.0e-14 {
    return false
  }
  let avg_old = old_n0.add(old_n1).normalize()
  if new_n0.normalize().dot(avg_old) < 0.25 ||
    new_n1.normalize().dot(avg_old) < 0.25 {
    return false
  }

  let f0 = e0.face
  let f1 = e1.face

  e0.origin = a
  e0.dest = b
  e1.origin = b
  e1.dest = a

  // f0 becomes (a, b, v): e0 (a->b), e1_prev (b->v), e0_next (v->a)
  link_tri(e0, e1_prev, e0_next, f0)
  // f1 becomes (b, a, u): e1 (b->a), e0_prev (a->u), e1_next (u->b)
  link_tri(e1, e0_prev, e1_next, f1)

  u.outgoing = Some(e1_next)
  v.outgoing = Some(e0_next)
  a.outgoing = Some(e0)
  b.outgoing = Some(e1)
  true
}

/// Collapses interior edge `e0` (`u -> v`) into midpoint at `u`, checking link condition & foldover.
pub fn HalfEdgeMesh::collapse_edge(self : HalfEdgeMesh, e0 : HalfEdge) -> Bool {
  ignore(self)
  if !e0.alive {
    return false
  }
  let e1 = match e0.twin {
    None => return false
    Some(tw) => if tw.alive { tw } else { return false }
  }
  let u = e0.origin
  let v = e0.dest
  if u.is_boundary || v.is_boundary || u.id == v.id {
    return false
  }

  let e0_next = e0.next.unwrap()
  let e0_prev = e0.prev.unwrap()
  let e1_next = e1.next.unwrap()
  let e1_prev = e1.prev.unwrap()

  let a = e0_next.dest
  let b = e1_next.dest
  if a.id == b.id {
    return false
  }

  let ring_u = interior_ring_neighbors(u)
  let ring_v = interior_ring_neighbors(v)
  let ring_a = interior_ring_neighbors(a)
  let ring_b = interior_ring_neighbors(b)
  if ring_u.length() < 4 || ring_v.length() < 4 ||
    ring_a.length() <= 3 || ring_b.length() <= 3 {
    return false
  }

  // Link condition: common neighbors of u and v must be exactly {a, b}
  let mut common = 0
  for i = 0; i < ring_u.length(); i = i + 1 {
    let nu = ring_u[i].id
    for j = 0; j < ring_v.length(); j = j + 1 {
      if nu == ring_v[j].id {
        if nu != a.id && nu != b.id {
          return false
        }
        common = common + 1
      }
    }
  }
  if common != 2 {
    return false
  }

  // Ensure outgoing edges around v can be safely rewired
  let v_hes = interior_ring_hes(v)
  if v_hes.length() != ring_v.length() {
    return false
  }

  // Check twins of the 4 side edges of f0 and f1
  let t_va = match e0_next.twin {
    None => return false
    Some(t) => if t.alive { t } else { return false }
  }
  let t_au = match e0_prev.twin {
    None => return false
    Some(t) => if t.alive { t } else { return false }
  }
  let t_ub = match e1_next.twin {
    None => return false
    Some(t) => if t.alive { t } else { return false }
  }
  let t_bv = match e1_prev.twin {
    None => return false
    Some(t) => if t.alive { t } else { return false }
  }

  let mid = u.pos.add(v.pos).scale(0.5)

  // Redirect all half-edges incident to v -> u
  for i = 0; i < v_hes.length(); i = i + 1 {
    let he = v_hes[i]
    he.origin = u
    match he.twin {
      Some(tw) => tw.dest = u
      None => ()
    }
  }

  // Stitch twin pairs across deleted triangles f0 and f1
  t_va.twin = Some(t_au)
  t_au.twin = Some(t_va)
  t_ub.twin = Some(t_bv)
  t_bv.twin = Some(t_ub)

  u.pos = mid
  u.outgoing = Some(t_au.twin.unwrap()) // wait: t_au is u->a! So t_au.origin is u!
  u.outgoing = Some(t_au)
  a.outgoing = Some(t_va)
  b.outgoing = Some(t_ub)

  // Mark collapsed entities dead
  v.alive = false
  e0.face.alive = false
  e1.face.alive = false
  e0.alive = false
  e0_next.alive = false
  e0_prev.alive = false
  e1.alive = false
  e1_next.alive = false
  e1_prev.alive = false
  true
}

pub fn HalfEdgeMesh::quality_stats(
  self : HalfEdgeMesh,
) -> (Int, Int, Int, Int, Double, Double, Double) {
  let mut nv = 0
  for i = 0; i < self.vertices.length(); i = i + 1 {
    if self.vertices[i].alive {
      nv = nv + 1
    }
  }
  let mut nf = 0
  let mut q_sum = 0.0
  let mut q_min = 1.0
  let mut area_sum = 0.0
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if !f.alive {
      continue
    }
    nf = nf + 1
    let e0 = f.edge.unwrap()
    let e1 = e0.next.unwrap()
    let a = e0.origin.pos
    let b = e0.dest.pos
    let c = e1.dest.pos
    let q = triangle_quality(a, b, c)
    q_sum = q_sum + q
    if q < q_min {
      q_min = q
    }
    area_sum = area_sum + 0.5 * b.sub(a).cross(c.sub(a)).norm()
  }
  let mut ne = 0
  for i = 0; i < self.half_edges.length(); i = i + 1 {
    let he = self.half_edges[i]
    if !he.alive {
      continue
    }
    match he.twin {
      None => ne = ne + 1
      Some(tw) =>
        if !tw.alive || he.id < tw.id {
          ne = ne + 1
        }
    }
  }
  let euler = nv - ne + nf
  let q_mean = if nf > 0 { q_sum / nf.to_double() } else { 0.0 }
  (nv, ne, nf, euler, q_mean, q_min, area_sum)
}
