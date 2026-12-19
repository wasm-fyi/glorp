pub struct Vertex {
  id : Int
  x : Double
  y : Double
  is_super : Bool
  mut sharp : Bool
}

pub struct HalfEdge {
  id : Int
  mut origin : Vertex
  mut next : HalfEdge?
  mut prev : HalfEdge?
  mut twin : HalfEdge?
  mut face : Face?
  mut constrained : Bool
  mut seg_id : Int
}

pub struct Face {
  id : Int
  mut edge : HalfEdge?
  mut alive : Bool
  mut gen : Int
  mut cx : Double
  mut cy : Double
  mut r2 : Double
  mut b_ratio2 : Double
  mut area : Double
  mut is_exterior : Bool
}

pub struct Segment {
  id : Int
  mut a : Vertex
  mut b : Vertex
  mut edge_ab : HalfEdge?
  active : Bool
  mut split_gen : Int
}

pub struct SkinnyCand {
  b_ratio2 : Double
  face : Face
  gen : Int
}

pub impl Eq for SkinnyCand with equal(self, other) {
  self.face.id == other.face.id && self.gen == other.gen
}

pub impl Compare for SkinnyCand with compare(self, other) {
  if self.b_ratio2 > other.b_ratio2 {
    1
  } else if self.b_ratio2 < other.b_ratio2 {
    -1
  } else if self.face.id > other.face.id {
    1
  } else if self.face.id < other.face.id {
    -1
  } else {
    0
  }
}

pub fn he_next(e : HalfEdge) -> HalfEdge {
  match e.next {
    Some(n) => n
    None => e
  }
}

pub fn he_prev(e : HalfEdge) -> HalfEdge {
  match e.prev {
    Some(p) => p
    None => e
  }
}

pub fn he_face(e : HalfEdge) -> Face {
  match e.face {
    Some(f) => f
    None => {
      id: -1,
      edge: None,
      alive: false,
      gen: 0,
      cx: 0.0,
      cy: 0.0,
      r2: 0.0,
      b_ratio2: 0.0,
      area: 0.0,
      is_exterior: true,
    }
  }
}

pub fn face_edge(f : Face) -> HalfEdge {
  match f.edge {
    Some(e) => e
    None => abort("face without edge")
  }
}

pub fn face_verts(f : Face) -> (Vertex, Vertex, Vertex) {
  let e0 = face_edge(f)
  let e1 = he_next(e0)
  let e2 = he_next(e1)
  (e0.origin, e1.origin, e2.origin)
}

pub fn link_tri(f : Face, e0 : HalfEdge, e1 : HalfEdge, e2 : HalfEdge) -> Unit {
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

pub fn update_face_geom(f : Face) -> Unit {
  let (v0, v1, v2) = face_verts(f)
  let (cx, cy, r2) = circumcircle(v0.x, v0.y, v1.x, v1.y, v2.x, v2.y)
  f.cx = cx
  f.cy = cy
  f.r2 = r2
  f.b_ratio2 = tri_b_ratio2(v0.x, v0.y, v1.x, v1.y, v2.x, v2.y, r2)
  f.area = 0.5 * orient2d(v0.x, v0.y, v1.x, v1.y, v2.x, v2.y).abs()
  f.gen = f.gen + 1
}

pub struct Mesh {
  verts : Array[Vertex]
  faces : Array[Face]
  edges : Array[HalfEdge]
  segments : Array[Segment]
  mut hint_face : Face?
  mut next_v_id : Int
  mut next_f_id : Int
  mut next_e_id : Int
  mut next_s_id : Int
}

pub fn Mesh::new(
  min_x : Double,
  min_y : Double,
  max_x : Double,
  max_y : Double,
) -> Mesh {
  let dx = max_x - min_x
  let dy = max_y - min_y
  let span = if dx > dy { dx } else { dy }
  let midx = 0.5 * (min_x + max_x)
  let midy = 0.5 * (min_y + max_y)
  let m = span * 20.0 + 100.0
  let v0 : Vertex = { id: 0, x: midx - 2.0 * m, y: midy - m, is_super: true, sharp: false }
  let v1 : Vertex = { id: 1, x: midx + 2.0 * m, y: midy - m, is_super: true, sharp: false }
  let v2 : Vertex = { id: 2, x: midx, y: midy + 2.5 * m, is_super: true, sharp: false }

  let f0 : Face = {
    id: 0,
    edge: None,
    alive: true,
    gen: 0,
    cx: 0.0,
    cy: 0.0,
    r2: 0.0,
    b_ratio2: 0.0,
    area: 0.0,
    is_exterior: false,
  }
  let e0 : HalfEdge = {
    id: 0,
    origin: v0,
    next: None,
    prev: None,
    twin: None,
    face: Some(f0),
    constrained: false,
    seg_id: -1,
  }
  let e1 : HalfEdge = {
    id: 1,
    origin: v1,
    next: None,
    prev: None,
    twin: None,
    face: Some(f0),
    constrained: false,
    seg_id: -1,
  }
  let e2 : HalfEdge = {
    id: 2,
    origin: v2,
    next: None,
    prev: None,
    twin: None,
    face: Some(f0),
    constrained: false,
    seg_id: -1,
  }
  link_tri(f0, e0, e1, e2)
  update_face_geom(f0)

  {
    verts: [v0, v1, v2],
    faces: [f0],
    edges: [e0, e1, e2],
    segments: [],
    hint_face: Some(f0),
    next_v_id: 3,
    next_f_id: 1,
    next_e_id: 3,
    next_s_id: 0,
  }
}

pub fn Mesh::new_vertex(self : Mesh, x : Double, y : Double) -> Vertex {
  let v : Vertex = {
    id: self.next_v_id,
    x,
    y,
    is_super: false,
    sharp: false,
  }
  self.next_v_id += 1
  self.verts.push(v)
  v
}

fn Mesh::new_face(self : Mesh, is_exterior : Bool) -> Face {
  let f : Face = {
    id: self.next_f_id,
    edge: None,
    alive: true,
    gen: 0,
    cx: 0.0,
    cy: 0.0,
    r2: 0.0,
    b_ratio2: 0.0,
    area: 0.0,
    is_exterior,
  }
  self.next_f_id += 1
  self.faces.push(f)
  f
}

fn Mesh::new_edge(
  self : Mesh,
  origin : Vertex,
  constrained : Bool,
  seg_id : Int,
) -> HalfEdge {
  let e : HalfEdge = {
    id: self.next_e_id,
    origin,
    next: None,
    prev: None,
    twin: None,
    face: None,
    constrained,
    seg_id,
  }
  self.next_e_id += 1
  self.edges.push(e)
  e
}

pub fn Mesh::find_face_for_point(
  self : Mesh,
  px : Double,
  py : Double,
) -> (Face, HalfEdge?) {
  let mut cur = match self.hint_face {
    Some(f) =>
      if f.alive {
        f
      } else {
        let mut found = self.faces[0]
        for i = 0; i < self.faces.length(); i = i + 1 {
          if self.faces[i].alive {
            found = self.faces[i]
            break
          }
        }
        found
      }
    None => self.faces[0]
  }
  let mut steps = 0
  let max_steps = self.faces.length() * 2 + 32
  while steps < max_steps {
    steps += 1
    let e0 = face_edge(cur)
    let e1 = he_next(e0)
    let e2 = he_next(e1)
    let o0 = orient2d(e0.origin.x, e0.origin.y, e1.origin.x, e1.origin.y, px, py)
    let o1 = orient2d(e1.origin.x, e1.origin.y, e2.origin.x, e2.origin.y, px, py)
    let o2 = orient2d(e2.origin.x, e2.origin.y, e0.origin.x, e0.origin.y, px, py)

    if o0 < -1.0e-11 {
      match e0.twin {
        Some(t) => {
          cur = he_face(t)
          continue
        }
        None => ()
      }
    }
    if o1 < -1.0e-11 {
      match e1.twin {
        Some(t) => {
          cur = he_face(t)
          continue
        }
        None => ()
      }
    }
    if o2 < -1.0e-11 {
      match e2.twin {
        Some(t) => {
          cur = he_face(t)
          continue
        }
        None => ()
      }
    }
    self.hint_face = Some(cur)
    if point_on_segment(e0.origin.x, e0.origin.y, e1.origin.x, e1.origin.y, px, py) {
      return (cur, Some(e0))
    }
    if point_on_segment(e1.origin.x, e1.origin.y, e2.origin.x, e2.origin.y, px, py) {
      return (cur, Some(e1))
    }
    if point_on_segment(e2.origin.x, e2.origin.y, e0.origin.x, e0.origin.y, px, py) {
      return (cur, Some(e2))
    }
    return (cur, None)
  }
  // Linear fallback
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if !f.alive {
      continue
    }
    let e0 = face_edge(f)
    let e1 = he_next(e0)
    let e2 = he_next(e1)
    let o0 = orient2d(e0.origin.x, e0.origin.y, e1.origin.x, e1.origin.y, px, py)
    let o1 = orient2d(e1.origin.x, e1.origin.y, e2.origin.x, e2.origin.y, px, py)
    let o2 = orient2d(e2.origin.x, e2.origin.y, e0.origin.x, e0.origin.y, px, py)
    if o0 >= -1.0e-10 && o1 >= -1.0e-10 && o2 >= -1.0e-10 {
      self.hint_face = Some(f)
      if point_on_segment(e0.origin.x, e0.origin.y, e1.origin.x, e1.origin.y, px, py) {
        return (f, Some(e0))
      }
      if point_on_segment(e1.origin.x, e1.origin.y, e2.origin.x, e2.origin.y, px, py) {
        return (f, Some(e1))
      }
      if point_on_segment(e2.origin.x, e2.origin.y, e0.origin.x, e0.origin.y, px, py) {
        return (f, Some(e2))
      }
      return (f, None)
    }
  }
  (cur, None)
}

pub fn flip_edge(e : HalfEdge) -> Unit {
  if e.constrained {
    return
  }
  let et = match e.twin {
    Some(t) => t
    None => return
  }
  let f_l = he_face(e)
  let f_r = he_face(et)
  let e1 = he_next(e)
  let e2 = he_next(e1)
  let et1 = he_next(et)
  let et2 = he_next(et1)

  let c = e2.origin
  let d = et2.origin

  e.origin = c
  et.origin = d

  link_tri(f_l, e, et2, e1)
  link_tri(f_r, et, e2, et1)

  update_face_geom(f_l)
  update_face_geom(f_r)
}

fn should_flip_delaunay(e : HalfEdge) -> Bool {
  if e.constrained {
    return false
  }
  let et = match e.twin {
    Some(t) => t
    None => return false
  }
  let a = e.origin
  let e1 = he_next(e)
  let b = e1.origin
  let e2 = he_next(e1)
  let c = e2.origin
  let et2 = he_prev(et)
  let d = et2.origin
  incircle(a.x, a.y, b.x, b.y, c.x, c.y, d.x, d.y) > 1.0e-11
}

pub fn Mesh::legalize_stack(
  self : Mesh,
  stack : Array[HalfEdge],
  touched_faces : Array[Face],
) -> Unit {
  let _ = self
  while stack.length() > 0 {
    let e = match stack.pop() {
      Some(x) => x
      None => break
    }
    if e.constrained {
      continue
    }
    let et = match e.twin {
      Some(t) => t
      None => continue
    }
    if !he_face(e).alive || !he_face(et).alive {
      continue
    }
    if should_flip_delaunay(e) {
      let et1 = he_next(et)
      let et2 = he_next(et1)
      let f_l = he_face(e)
      let f_r = he_face(et)
      flip_edge(e)
      touched_faces.push(f_l)
      touched_faces.push(f_r)
      stack.push(et1)
      stack.push(et2)
    }
  }
}

pub fn Mesh::split_face_1to3(
  self : Mesh,
  f : Face,
  v : Vertex,
  touched_faces : Array[Face],
) -> Unit {
  let e0 = face_edge(f)
  let e1 = he_next(e0)
  let e2 = he_next(e1)
  let v0 = e0.origin
  let v1 = e1.origin
  let v2 = e2.origin

  let ext = f.is_exterior
  let f1 = self.new_face(ext)
  let f2 = self.new_face(ext)

  let s01 = self.new_edge(v1, false, -1)
  let s02 = self.new_edge(v, false, -1)
  let s11 = self.new_edge(v2, false, -1)
  let s12 = self.new_edge(v, false, -1)
  let s21 = self.new_edge(v0, false, -1)
  let s22 = self.new_edge(v, false, -1)

  s01.twin = Some(s12)
  s12.twin = Some(s01)
  s11.twin = Some(s22)
  s22.twin = Some(s11)
  s21.twin = Some(s02)
  s02.twin = Some(s21)

  link_tri(f, e0, s01, s02)
  link_tri(f1, e1, s11, s12)
  link_tri(f2, e2, s21, s22)

  update_face_geom(f)
  update_face_geom(f1)
  update_face_geom(f2)

  touched_faces.push(f)
  touched_faces.push(f1)
  touched_faces.push(f2)

  let stack : Array[HalfEdge] = [e0, e1, e2]
  self.legalize_stack(stack, touched_faces)
}

pub fn Mesh::split_edge_2to4(
  self : Mesh,
  e : HalfEdge,
  v : Vertex,
  touched_faces : Array[Face],
  new_segs_out : Array[Segment],
) -> Unit {
  let f_l = he_face(e)
  let e1 = he_next(e)
  let e2 = he_next(e1)
  let v1 = e1.origin
  let v2 = e2.origin
  let was_con = e.constrained
  let old_seg_id = e.seg_id

  match e.twin {
    Some(et) => {
      let f_r = he_face(et)
      let et1 = he_next(et)
      let et2 = he_next(et1)
      let v0 = et1.origin
      let v3 = et2.origin

      let f_l2 = self.new_face(f_l.is_exterior)
      let f_r2 = self.new_face(f_r.is_exterior)

      let e_b = self.new_edge(v, was_con, old_seg_id)
      let et_b = self.new_edge(v, was_con, old_seg_id)

      // Update twins across split edge
      e.twin = Some(et_b)
      et_b.twin = Some(e)
      e_b.twin = Some(et)
      et.twin = Some(e_b)

      // Spokes in f_l: v1->v->v2 and v2->v->v0
      let sl_up = self.new_edge(v2, false, -1)
      let sl_dn = self.new_edge(v, false, -1)
      sl_up.twin = Some(sl_dn)
      sl_dn.twin = Some(sl_up)

      // Spokes in f_r: v3->v->v1 and v0->v->v3
      let sr_up = self.new_edge(v3, false, -1)
      let sr_dn = self.new_edge(v, false, -1)
      sr_up.twin = Some(sr_dn)
      sr_dn.twin = Some(sr_up)

      link_tri(f_l, e, sl_dn, e2)
      link_tri(f_l2, e_b, e1, sl_up)
      link_tri(f_r, et, sr_dn, et2)
      link_tri(f_r2, et_b, et1, sr_up)

      update_face_geom(f_l)
      update_face_geom(f_l2)
      update_face_geom(f_r)
      update_face_geom(f_r2)

      touched_faces.push(f_l)
      touched_faces.push(f_l2)
      touched_faces.push(f_r)
      touched_faces.push(f_r2)

      if was_con && old_seg_id >= 0 && old_seg_id < self.segments.length() {
        let seg = self.segments[old_seg_id]
        if seg.a.id == v0.id {
          seg.b = v
          seg.edge_ab = Some(e)
          let ns : Segment = {
            id: self.next_s_id,
            a: v,
            b: v1,
            edge_ab: Some(e_b),
            active: true,
            split_gen: seg.split_gen + 1,
          }
          self.next_s_id += 1
          e_b.seg_id = ns.id
          et.seg_id = ns.id
          self.segments.push(ns)
          new_segs_out.push(seg)
          new_segs_out.push(ns)
        } else {
          seg.a = v
          seg.edge_ab = Some(e_b)
          let ns : Segment = {
            id: self.next_s_id,
            a: v0,
            b: v,
            edge_ab: Some(e),
            active: true,
            split_gen: seg.split_gen + 1,
          }
          self.next_s_id += 1
          e.seg_id = ns.id
          et_b.seg_id = ns.id
          self.segments.push(ns)
          new_segs_out.push(seg)
          new_segs_out.push(ns)
        }
      }

      let stack : Array[HalfEdge] = [e1, e2, et1, et2]
      self.legalize_stack(stack, touched_faces)
    }
    None => {
      let f_l2 = self.new_face(f_l.is_exterior)
      let e_b = self.new_edge(v, was_con, old_seg_id)
      let sl_up = self.new_edge(v2, false, -1)
      let sl_dn = self.new_edge(v, false, -1)
      sl_up.twin = Some(sl_dn)
      sl_dn.twin = Some(sl_up)
      let v0 = e.origin

      link_tri(f_l, e, sl_dn, e2)
      link_tri(f_l2, e_b, e1, sl_up)

      update_face_geom(f_l)
      update_face_geom(f_l2)

      touched_faces.push(f_l)
      touched_faces.push(f_l2)

      if was_con && old_seg_id >= 0 && old_seg_id < self.segments.length() {
        let seg = self.segments[old_seg_id]
        if seg.a.id == v0.id {
          seg.b = v
          seg.edge_ab = Some(e)
          let ns : Segment = {
            id: self.next_s_id,
            a: v,
            b: v1,
            edge_ab: Some(e_b),
            active: true,
            split_gen: seg.split_gen + 1,
          }
          self.next_s_id += 1
          e_b.seg_id = ns.id
          self.segments.push(ns)
          new_segs_out.push(seg)
          new_segs_out.push(ns)
        } else {
          seg.a = v
          seg.edge_ab = Some(e_b)
          let ns : Segment = {
            id: self.next_s_id,
            a: v0,
            b: v,
            edge_ab: Some(e),
            active: true,
            split_gen: seg.split_gen + 1,
          }
          self.next_s_id += 1
          e.seg_id = ns.id
          self.segments.push(ns)
          new_segs_out.push(seg)
          new_segs_out.push(ns)
        }
      }

      let stack : Array[HalfEdge] = [e1, e2]
      self.legalize_stack(stack, touched_faces)
    }
  }
}

pub fn Mesh::insert_point(
  self : Mesh,
  x : Double,
  y : Double,
  touched_faces : Array[Face],
  new_segs_out : Array[Segment],
) -> Vertex {
  let (f, on_edge) = self.find_face_for_point(x, y)
  let (v0, v1, v2) = face_verts(f)
  if dist2(x, y, v0.x, v0.y) < 1.0e-18 {
    return v0
  }
  if dist2(x, y, v1.x, v1.y) < 1.0e-18 {
    return v1
  }
  if dist2(x, y, v2.x, v2.y) < 1.0e-18 {
    return v2
  }
  let v = self.new_vertex(x, y)
  match on_edge {
    Some(e) => self.split_edge_2to4(e, v, touched_faces, new_segs_out)
    None => self.split_face_1to3(f, v, touched_faces)
  }
  v
}

/// Find a half-edge starting at vertex v_id (scanning alive faces).
fn Mesh::find_edge_from_vertex(self : Mesh, v_id : Int) -> HalfEdge? {
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if !f.alive {
      continue
    }
    let e0 = face_edge(f)
    let e1 = he_next(e0)
    let e2 = he_next(e1)
    if e0.origin.id == v_id {
      return Some(e0)
    }
    if e1.origin.id == v_id {
      return Some(e1)
    }
    if e2.origin.id == v_id {
      return Some(e2)
    }
  }
  None
}

/// Enforce constrained segment (va, vb) via Sloan's crossing-edge flip algorithm.
pub fn Mesh::insert_constrained_segment(
  self : Mesh,
  va : Vertex,
  vb : Vertex,
) -> Unit {
  // Check if already present
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    if !he_face(e).alive {
      continue
    }
    let dst = he_next(e).origin
    if e.origin.id == va.id && dst.id == vb.id {
      let sid = self.next_s_id
      self.next_s_id += 1
      e.constrained = true
      e.seg_id = sid
      match e.twin {
        Some(t) => {
          t.constrained = true
          t.seg_id = sid
        }
        None => ()
      }
      self.segments.push({
        id: sid,
        a: va,
        b: vb,
        edge_ab: Some(e),
        active: true,
        split_gen: 0,
      })
      return
    }
  }

  // Collect crossing half-edges along segment va -> vb
  let crossing : @deque.Deque[HalfEdge] = @deque.from_array([])
  let mut cur_edge = match self.find_edge_from_vertex(va.id) {
    Some(e) => e
    None => return
  }

  // Walk fan around va to find triangle whose opposite edge crosses (va, vb)
  let mut guard_cnt = 0
  let mut start_e : HalfEdge? = None
  while guard_cnt < 128 {
    guard_cnt += 1
    let e1 = he_next(cur_edge)
    let e2 = he_next(e1)
    if e1.origin.id == vb.id {
      // Found direct edge
      let sid = self.next_s_id
      self.next_s_id += 1
      cur_edge.constrained = true
      cur_edge.seg_id = sid
      match cur_edge.twin {
        Some(t) => {
          t.constrained = true
          t.seg_id = sid
        }
        None => ()
      }
      self.segments.push({
        id: sid,
        a: va,
        b: vb,
        edge_ab: Some(cur_edge),
        active: true,
        split_gen: 0,
      })
      return
    }
    let p1 = e1.origin
    let p2 = e2.origin
    let o1 = orient2d(va.x, va.y, vb.x, vb.y, p1.x, p1.y)
    let o2 = orient2d(va.x, va.y, vb.x, vb.y, p2.x, p2.y)
    if o1 < -1.0e-11 && o2 > 1.0e-11 {
      start_e = Some(e1)
      break
    }
    match e2.twin {
      Some(t) => cur_edge = t
      None => break
    }
  }

  // Fallback scan if fan walk hit hull
  let mut walk_e = match start_e {
    Some(se) => se
    None => {
      let mut found : HalfEdge? = None
      for i = 0; i < self.edges.length(); i = i + 1 {
        let e = self.edges[i]
        if !he_face(e).alive {
          continue
        }
        let u = e.origin
        let w = he_next(e).origin
        if seg_properly_crosses(va.x, va.y, vb.x, vb.y, u.x, u.y, w.x, w.y) {
          found = Some(e)
          break
        }
      }
      match found {
        Some(fe) => fe
        None => return
      }
    }
  }

  // March across triangles to vb collecting crossing edges
  let mut march_guard = 0
  while march_guard < self.faces.length() + 16 {
    march_guard += 1
    crossing.push_back(walk_e)
    let t = match walk_e.twin {
      Some(tw) => tw
      None => break
    }
    let t1 = he_next(t)
    let t2 = he_next(t1)
    let opp = t2.origin
    if opp.id == vb.id {
      break
    }
    let o_opp = orient2d(va.x, va.y, vb.x, vb.y, opp.x, opp.y)
    if o_opp > 1.0e-11 {
      walk_e = t1
    } else {
      walk_e = t2
    }
  }

  // Flip crossing edges whose quads are strictly convex
  let new_edges : Array[HalfEdge] = []
  let mut flip_guard = 0
  while !crossing.is_empty() && flip_guard < 4096 {
    flip_guard += 1
    let e = match crossing.pop_front() {
      Some(x) => x
      None => break
    }
    let et = match e.twin {
      Some(t) => t
      None => continue
    }
    let a = e.origin
    let b = he_next(e).origin
    let c = he_prev(e).origin
    let d = he_prev(et).origin
    // Check strict convexity of quad (a, d, b, c)
    let s1 = orient2d(c.x, c.y, d.x, d.y, a.x, a.y)
    let s2 = orient2d(c.x, c.y, d.x, d.y, b.x, b.y)
    let s3 = orient2d(a.x, a.y, b.x, b.y, c.x, c.y)
    let s4 = orient2d(a.x, a.y, b.x, b.y, d.x, d.y)
    let convex = ((s1 > 1.0e-11 && s2 < -1.0e-11) || (s1 < -1.0e-11 && s2 > 1.0e-11)) &&
      ((s3 > 1.0e-11 && s4 < -1.0e-11) || (s3 < -1.0e-11 && s4 > 1.0e-11))
    if !convex || e.constrained {
      crossing.push_back(e)
      continue
    }
    flip_edge(e)
    let nc = e.origin
    let nd = he_next(e).origin
    if (nc.id == va.id && nd.id == vb.id) || (nc.id == vb.id && nd.id == va.id) {
      let sid = self.next_s_id
      self.next_s_id += 1
      e.constrained = true
      e.seg_id = sid
      et.constrained = true
      et.seg_id = sid
      let (sa, sb, sab) = if nc.id == va.id {
        (va, vb, e)
      } else {
        (va, vb, et)
      }
      self.segments.push({
        id: sid,
        a: sa,
        b: sb,
        edge_ab: Some(sab),
        active: true,
        split_gen: 0,
      })
    } else if seg_properly_crosses(
        va.x,
        va.y,
        vb.x,
        vb.y,
        nc.x,
        nc.y,
        nd.x,
        nd.y,
      ) {
      crossing.push_back(e)
    } else {
      new_edges.push(e)
    }
  }

  // Re-legalize newly created non-constrained edges (CDT restoration)
  let touched : Array[Face] = []
  self.legalize_stack(new_edges, touched)

  // Ensure exact segment edge marked if created at end
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    if !he_face(e).alive {
      continue
    }
    let dst = he_next(e).origin
    if e.origin.id == va.id && dst.id == vb.id && !e.constrained {
      let sid = self.next_s_id
      self.next_s_id += 1
      e.constrained = true
      e.seg_id = sid
      match e.twin {
        Some(t) => {
          t.constrained = true
          t.seg_id = sid
        }
        None => ()
      }
      self.segments.push({
        id: sid,
        a: va,
        b: vb,
        edge_ab: Some(e),
        active: true,
        split_gen: 0,
      })
      break
    }
  }
}

/// Remove supertriangle faces and flood-fill exterior / holes from seeds.
pub fn Mesh::classify_exterior_and_holes(
  self : Mesh,
  hole_seeds : Array[(Double, Double)],
) -> Unit {
  // Mark faces touching super vertices as dead & remove exterior twin links
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if !f.alive {
      continue
    }
    let (v0, v1, v2) = face_verts(f)
    if v0.is_super || v1.is_super || v2.is_super {
      f.alive = false
      f.is_exterior = true
      let e0 = face_edge(f)
      let e1 = he_next(e0)
      let e2 = he_next(e1)
      match e0.twin {
        Some(t) => {
          t.twin = None
          e0.twin = None
        }
        None => ()
      }
      match e1.twin {
        Some(t) => {
          t.twin = None
          e1.twin = None
        }
        None => ()
      }
      match e2.twin {
        Some(t) => {
          t.twin = None
          e2.twin = None
        }
        None => ()
      }
    }
  }

  // BFS from convex hull boundary non-constrained edges -> mark exterior
  let q : @deque.Deque[Face] = @deque.from_array([])
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if !f.alive {
      continue
    }
    let e0 = face_edge(f)
    let e1 = he_next(e0)
    let e2 = he_next(e1)
    let b0 = match e0.twin {
      None => !e0.constrained
      Some(_) => false
    }
    let b1 = match e1.twin {
      None => !e1.constrained
      Some(_) => false
    }
    let b2 = match e2.twin {
      None => !e2.constrained
      Some(_) => false
    }
    if b0 || b1 || b2 {
      f.is_exterior = true
      q.push_back(f)
    }
  }

  for k = 0; k < hole_seeds.length(); k = k + 1 {
    let (hx, hy) = hole_seeds[k]
    let (hf, _) = self.find_face_for_point(hx, hy)
    if hf.alive && !hf.is_exterior {
      hf.is_exterior = true
      q.push_back(hf)
    }
  }

  while !q.is_empty() {
    let f = match q.pop_front() {
      Some(x) => x
      None => break
    }
    let e0 = face_edge(f)
    let es = [e0, he_next(e0), he_next(he_next(e0))]
    for j = 0; j < 3; j = j + 1 {
      let e = es[j]
      if e.constrained {
        continue
      }
      match e.twin {
        Some(t) => {
          let nf = he_face(t)
          if nf.alive && !nf.is_exterior {
            nf.is_exterior = true
            q.push_back(nf)
          }
        }
        None => ()
      }
    }
  }

  // Re-evaluate hint_face to an alive interior face
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    if f.alive && !f.is_exterior {
      self.hint_face = Some(f)
      break
    }
  }
}
